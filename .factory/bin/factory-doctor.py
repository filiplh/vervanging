#!/usr/bin/env python3
"""factory-doctor's local checks: factory.yaml, commands.verify, hooks and settings, the machine file.

    python3 -I factory-doctor.py checks --target DIR --defaults FILE --machine FILE [--labels FILE]
    python3 -I factory-doctor.py yaml FILE      # parse one file with the reader below; print it as JSON
    python3 -I factory-doctor.py render RECORDS "<check> ..." TARGET EXIT [--json]   # the doctor's output
    python3 -I factory-doctor.py simulator-preflight --devices-from AGENTS.md --build-from AGENTS.md --worktree DIR
    python3 -I factory-doctor.py simulator-devices   # the validator's simulator surface (see "the validator's
                                                     # simulator surface" below)

`checks` prints one record per line, fields separated by a tab:
    R <check> <ok|warn|fail|n/a> <message> <fix>    the result of a check
    D <check> <text>                                 a detail line under that result
    F <name> <value>                                 a fact for the shell script (repo, version, min_free_gb, and
                                                     min_free_gb_why when no minimum could be read)
    L <label>                                        a label the project should have

Standard library only; runs on Python 3.8 and later. It reads files and never changes one, and never runs a project
command.

Credentials: the shapes are listed once (SHAPES). An input value that holds one makes its file fail, named by key
path. A diagnostic shows an input value only through shown(), which gives "<redacted: looks like a credential>" for
any value that holds a shape or a fragment of one, and every record and every field of the final output (text and
JSON alike, from `render`) passes redact() as well, so text from other tools (gh, the broker) is covered too.

The YAML reader accepts a strict, documented subset and refuses everything else, with the line number:
    - block mappings with plain keys (letters, digits, _ . -) or quoted keys; block sequences, also of mappings;
    - flow sequences and mappings, also across lines, with comments between entries;
    - single-quoted and double-quoted scalars on one line; literal and folded block scalars (| > with - or +);
    - plain scalars on one line, or, as a block mapping value or a block sequence entry, continued on the lines below
      that are indented more than the line the value starts on: the lines are joined by single spaces (YAML line
      folding), each stripped of its indentation;
    - comments; one leading `---`.
    Refused: anchors, aliases, tags, directives, `?` keys, explicit block indentation, tabs in indentation, duplicate
    keys, quoted scalars across lines, plain scalars across lines inside [ ] or { }, and plain values whose type
    differs between YAML 1.1 and 1.2 (yes, no, on, off, octal-looking numbers, dates): quote those. A line that
    continues a plain value is refused when it holds `: ` or ends with `:`, holds ` #`, starts with an indicator
    (- ? : # [ ] { } , & * ! | > ' " % @ `), or follows a blank line (a paragraph break folds to a line break, which
    this subset does not read); a value with a comment on its first line, or on a comment line, ends there.
"""

import importlib.util
import json
import os
import plistlib
import re
import shlex
import shutil
import subprocess
import sys
import warnings

warnings.simplefilter("ignore")   # a warning would print a source line and a path; nothing is printed unasked
HERE = os.path.dirname(os.path.abspath(__file__))


# --- credentials: detected in one place, never shown ----------------------------------------------------------------

REDACTED = "<redacted: looks like a credential>"
WORD_START = r"(?<![A-Za-z0-9_])"
# (kind, full shape, fragment). A full shape in an input value makes that value a credential: factory.yaml and the
# machine file fail on it. A fragment (a shape's prefix with enough characters after it) is enough to blank text in a
# diagnostic, so a value cut short or quoted is still blanked.
SHAPES = (
    ("GitHub token", r"gh[pousr]_[A-Za-z0-9]{20,}", r"gh[pousr]_[A-Za-z0-9]{6,}"),
    ("GitHub fine-grained token", r"github_pat_[A-Za-z0-9_]{20,}", r"github_pat_[A-Za-z0-9_]{6,}"),
    ("GitLab token", r"glpat-[A-Za-z0-9_\-]{20,}", r"glpat-[A-Za-z0-9_\-]{6,}"),
    ("secret API key", r"sk-[A-Za-z0-9_\-]{20,}", r"sk-[A-Za-z0-9_\-]{10,}"),
    ("payment API key", r"[rs]k_(?:live|test)_[A-Za-z0-9]{16,}", r"[rs]k_(?:live|test)_[A-Za-z0-9]{6,}"),
    ("Slack token", r"xox[abposr]-[A-Za-z0-9\-]{10,}", r"xox[abposr]-[A-Za-z0-9\-]{6,}"),
    ("AWS access key", r"(?:AKIA|ASIA)[0-9A-Z]{16}", r"(?:AKIA|ASIA)[0-9A-Z]{8,}"),
    ("Google API key", r"AIza[0-9A-Za-z_\-]{35}", r"AIza[0-9A-Za-z_\-]{8,}"),
    ("npm token", r"npm_[A-Za-z0-9]{36}", r"npm_[A-Za-z0-9]{12,}"),
    ("JSON web token", r"eyJ[A-Za-z0-9_\-]{8,}\.eyJ[A-Za-z0-9_\-]{8,}\.[A-Za-z0-9_\-]{8,}", r"eyJ[A-Za-z0-9_\-]{12,}"),
    ("private key", r"-----BEGIN [A-Z ]*PRIVATE KEY", r"-----BEGIN [A-Z ]*PRIVATE KEY.*"),
    ("URL with a password", r"[A-Za-z][A-Za-z0-9+.\-]*://[^/\s:@]+:[^/\s@]+@", r"[A-Za-z][A-Za-z0-9+.\-]*://[^/\s:@]+:[^/\s@]+@\S*"),
)
# Detection in an input value (is_secret, which fails factory.yaml) keeps a word boundary on the left, so ordinary
# words such as "risk-..." are not called credentials. Redaction of output has no left boundary: a shape glued to a
# prefix ("proj_ghp_...", an escaped "\\n" before it) is still blanked. Blanking a little too much is the safe side.
SECRET = re.compile("|".join(WORD_START + "(?:" + full + ")" for _, full, _ in SHAPES))
FRAGMENT = re.compile("|".join(WORD_START + "(?:" + frag + ")" for _, _, frag in SHAPES))
# One exception: the bare "sk-" shape is common inside ordinary words ("risk-", "task-"), so it keeps a boundary
# against letters and digits, but not against "_" or punctuation.
LOOSE = {"secret API key": r"(?<![A-Za-z0-9])"}
ANY_SECRET = re.compile("|".join(LOOSE.get(kind, "") + "(?:" + full + ")" for kind, full, _ in SHAPES))
ANY_FRAGMENT = re.compile("|".join(LOOSE.get(kind, "") + "(?:" + frag + ")" for kind, _, frag in SHAPES))


def is_secret(value):
    """True when an input value holds a full credential shape."""
    return isinstance(value, str) and SECRET.search(value) is not None


def redact(text):
    """Text with every credential shape and fragment blanked: the one redaction every output passes through."""
    return ANY_FRAGMENT.sub(REDACTED, ANY_SECRET.sub(REDACTED, str(text)))


def shown(value, quote=True, limit=60):
    """An input value as a diagnostic may show it: the placeholder when it holds a credential shape or fragment,
    else its repr (or the plain text with quote=False), shortened. Detection runs on the whole value, before any
    shortening, so a cut can never turn a credential into something that passes."""
    text = value if isinstance(value, str) else repr(value)
    if ANY_SECRET.search(text) or ANY_FRAGMENT.search(text):
        return REDACTED
    out = repr(value) if quote else text
    return out if len(out) <= limit else out[:limit - 3] + "..."


def key(k):
    """A key as part of a key path in a diagnostic."""
    return shown(str(k), quote=False)


# --- the YAML subset reader -----------------------------------------------------------------------------------------

class Refused(Exception):
    pass


PLAIN_KEY = re.compile(r"[A-Za-z0-9_][A-Za-z0-9_.\-]*")
KEY_LINE = re.compile(r"([A-Za-z0-9_][A-Za-z0-9_.\-]*):(?= |$)")
ESCAPES = {"\\": "\\", '"': '"', "/": "/", "n": "\n", "t": "\t", "r": "\r", "0": "\0", "a": "\a", "b": "\b",
           "e": "\x1b", "f": "\f", "v": "\v", " ": " ", "\t": "\t", "N": "\x85", "_": "\xa0", "L": "\u2028",
           "P": "\u2029"}


def resolve_plain(v, where):
    """The value of a plain scalar, refusing spellings that YAML 1.1 and 1.2 readers disagree on."""
    if v in ("true", "True", "TRUE"):
        return True
    if v in ("false", "False", "FALSE"):
        return False
    if v in ("null", "Null", "NULL", "~", ""):
        return None
    if v.lower() in ("yes", "no", "on", "off", "y", "n"):
        raise Refused("%s: %s is true or false to some YAML readers and a string to others; quote it" % (where, shown(v)))
    if re.fullmatch(r"[-+]?0[0-9]+", v) or re.fullmatch(r"[-+]?0[xob][0-9A-Fa-f_]+", v):
        raise Refused("%s: %s is a number in another base to some YAML readers; quote it" % (where, shown(v)))
    if re.fullmatch(r"[-+]?[0-9]+", v):
        return int(v)
    if re.fullmatch(r"[-+]?(\.[0-9]+|[0-9]+\.[0-9]*)([eE][-+]?[0-9]+)?", v) or re.fullmatch(r"[-+]?[0-9]+[eE][-+]?[0-9]+", v):
        return float(v)
    if v.lower() in (".inf", "+.inf", "-.inf", ".nan") or re.fullmatch(r"[0-9_]+(:[0-9_]+)+(\.[0-9]*)?", v) \
            or re.fullmatch(r"[0-9]{4}-[0-9]{1,2}-[0-9]{1,2}([Tt ].*)?", v) or re.fullmatch(r"[-+]?[0-9][0-9_]*_[0-9_]*", v):
        raise Refused("%s: %s has a special meaning to some YAML readers; quote it" % (where, shown(v)))
    return v


def quoted(s, p, where):
    """A single- or double-quoted scalar starting at s[p], ending on the same line. Returns (value, end)."""
    q = s[p]
    p += 1
    out = []
    while True:
        if p >= len(s) or s[p] == "\n":
            raise Refused("%s: a quoted value that does not end on its line" % where)
        c = s[p]
        if q == "'":
            if c == "'":
                if p + 1 < len(s) and s[p + 1] == "'":
                    out.append("'")
                    p += 2
                    continue
                return "".join(out), p + 1
            out.append(c)
            p += 1
            continue
        if c == '"':
            return "".join(out), p + 1
        if c == "\\":
            e = s[p + 1] if p + 1 < len(s) else ""
            if e in ESCAPES:
                out.append(ESCAPES[e])
                p += 2
                continue
            n = {"x": 2, "u": 4, "U": 8}.get(e)
            h = s[p + 2:p + 2 + n] if n else ""
            if n and re.fullmatch("[0-9A-Fa-f]{%d}" % n, h) and int(h, 16) <= 0x10FFFF:
                out.append(chr(int(h, 16)))
                p += 2 + n
                continue
            raise Refused("%s: an escape this reader does not know (\\%s)" % (where, e))
        out.append(c)
        p += 1


def fold(lines):
    """Folded block scalar content (the indentation already removed), without its final line break."""
    out, prev, empties = "", None, 0
    for line in lines:
        if line == "":
            empties += 1
            continue
        more = line[0] in " \t"
        if prev is None:
            out += "\n" * empties
        else:
            kept = more or prev[0] in " \t"
            out += ("\n" if kept else " ") if empties == 0 else "\n" * (empties + (1 if kept else 0))
        out += line
        prev, empties = line, 0
    return out


class Reader:
    def __init__(self, text):
        if text.startswith("﻿"):
            text = text[1:]
        self.lines = []
        for n, line in enumerate(text.split("\n"), 1):
            if line.endswith("\r"):
                line = line[:-1]
            if "\r" in line:
                raise Refused("line %d: a carriage return inside a line" % n)
            self.lines.append(line)
        self.n = len(self.lines)

    def refuse(self, msg, i):
        raise Refused("line %d: %s" % (i + 1, msg))

    def meaningful(self, i):
        s = self.lines[i].strip(" \t")
        return s != "" and not s.startswith("#")

    def next_meaningful(self, i):
        while i < self.n and not self.meaningful(i):
            i += 1
        return i

    def indent(self, i):
        line = self.lines[i]
        s = len(line) - len(line.lstrip(" "))
        if line[s:s + 1] == "\t" and self.meaningful(i):
            self.refuse("a tab in the indentation", i)
        return s

    def parse(self):
        i = self.next_meaningful(0)
        if i < self.n and self.lines[i].lstrip().startswith("%"):
            self.refuse("a directive (not supported)", i)
        if i < self.n and re.fullmatch(r"---(\s+#.*)?\s*", self.lines[i]):
            i = self.next_meaningful(i + 1)
        if i >= self.n:
            return None
        if self.indent(i) != 0:
            self.refuse("the document does not start at the left margin", i)
        value, i = self.block(i, 0)
        i = self.next_meaningful(i)
        if i < self.n:
            self.refuse("unexpected content (a second document, or a line out of place)", i)
        return value

    def is_item(self, i, ind):
        c = self.lines[i][ind:]
        if c.startswith("-\t"):
            self.refuse("a tab after a dash", i)
        return c == "-" or c.startswith("- ")

    def block(self, i, ind):
        if self.is_item(i, ind):
            return self.sequence(i, ind)
        return self.mapping(i, ind)

    def key_at(self, content, i):
        """(key, rest) when content starts with `key:` followed by a space or the end, else None."""
        if content[:1] in ("'", '"'):
            k, p = quoted(content, 0, "line %d" % (i + 1))
            if content[p:p + 1] == ":" and content[p + 1:p + 2] in ("", " "):
                return k, content[p + 1:]
            return None
        m = KEY_LINE.match(content)
        return (m.group(1), content[m.end():]) if m else None

    def mapping(self, i, ind):
        out = {}
        while True:
            i = self.next_meaningful(i)
            if i >= self.n or self.indent(i) < ind:
                return out, i
            if self.indent(i) > ind:
                self.refuse("unexpected indentation (a value across lines is not supported; quote it or use | or >)", i)
            if self.is_item(i, ind):
                self.refuse("a list item where a key was expected", i)
            content = self.lines[i][ind:]
            kv = self.key_at(content, i)
            if kv is None:
                self.refuse("not a `key: value` line (keys are letters, digits, _ . - or quoted)", i)
            k, rest = kv
            if k in out:
                self.refuse("the key %s appears twice" % shown(k), i)
            out[k], i = self.value(rest, i, ind)

    def value(self, rest, i, ind):
        """The value after `key:` (or after a dash) on line i, in a block at indentation ind."""
        r = rest.strip(" ")
        if r == "" or r.startswith("#"):
            j = self.next_meaningful(i + 1)
            if j < self.n:
                lj = self.indent(j)
                if lj > ind:
                    return self.block(j, lj)
                if lj == ind and self.is_item(j, ind):
                    return self.sequence(j, ind)
            return None, i + 1
        if r[0] in "|>":
            return self.block_scalar(r, i, ind)
        return self.inline(r, i, ind)

    def tail_ok(self, tail, i):
        if tail.strip(" \t") and not re.match(r"[ \t]+#", tail):
            self.refuse("unexpected text after a value: %s" % shown(tail.strip()), i)

    def inline(self, r, i, ind):
        where = "line %d" % (i + 1)
        if r[0] in "[{":
            text = r + "\n" + "\n".join(self.lines[i + 1:])
            flow = Flow(text, i)
            v, p = flow.node(0)
            end = i + text.count("\n", 0, p)
            eol = text.find("\n", p)
            self.tail_ok(text[p:eol if eol >= 0 else len(text)], end)
            for k in range(i + 1, end + 1):
                if self.meaningful(k) and self.indent(k) <= ind:
                    self.refuse("a flow collection continues on a line that is not indented more than its key", k)
            return v, end + 1
        if r[0] in "'\"":
            v, p = quoted(r, 0, where)
            self.tail_ok(r[p:], i)
            return v, i + 1
        if r[0] in "&*!%@`?,[]{}" or r == "-" or r.startswith("- "):
            self.refuse("anchors, aliases, tags and values starting with %r are not supported; quote the value" % r[0], i)
        m = re.search(r"[ \t]#", r)
        v = (r[:m.start()] if m else r).rstrip(" \t")
        if re.search(r":([ \t]|$)", v):   # a tab separates as a space does (review of #145)
            self.refuse("a `: ` inside a plain value; quote it", i)
        if m:   # a comment ends the value; a more-indented line after it is refused by the caller
            return resolve_plain(v, where), i + 1
        parts, j = self.continuation(i, ind)
        return resolve_plain(" ".join([v] + parts), where), j

    def continuation(self, i, ind):
        """The lines that continue a plain value started on line i (YAML line folding: joined by single spaces).

        A continuation line is indented more than ind and is refused when real YAML could read it differently: a
        `: ` or a trailing `:`, a ` #`, a first character that is an indicator, or a blank line before it (a
        paragraph break, which folds to a line break). A comment line ends the value. Returns (parts, next line)."""
        parts, j = [], i + 1
        while j < self.n:
            line = self.lines[j]
            s = line.strip(" \t")
            if s == "":
                k = j
                while k < self.n and self.lines[k].strip(" \t") == "":
                    k += 1
                if k < self.n and not self.lines[k].strip(" \t").startswith("#") and self.indent(k) > ind:
                    self.refuse("a plain value continues after a blank line (a line break in the value is not "
                                "supported; use | or >)", k)
                break
            if s.startswith("#") or self.indent(j) <= ind:
                break
            if s[0] in "-?:#[]{},&*!|>'\"%@`":
                self.refuse("a line that continues a plain value starts with %r; quote the value or use >" % s[0], j)
            if re.search(r":([ \t]|$)", s):
                self.refuse("a `: ` in a line that continues a plain value; quote the value or use >", j)
            if re.search(r"[ \t]#", s):
                self.refuse("a ` #` in a line that continues a plain value; quote the value or use >", j)
            parts.append(s)
            j += 1
        return parts, j

    def sequence(self, i, ind):
        out = []
        while True:
            i = self.next_meaningful(i)
            if i >= self.n or self.indent(i) < ind:
                return out, i
            if self.indent(i) > ind:
                self.refuse("unexpected indentation (a value across lines is not supported; quote it or use | or >)", i)
            if not self.is_item(i, ind):
                return out, i
            content = self.lines[i][ind + 1:]
            stripped = content.lstrip(" ")
            off = ind + 1 + len(content) - len(stripped)
            if stripped == "" or stripped.startswith("#"):
                v, i = self.value("", i, ind)
            elif stripped == "-" or stripped.startswith("- ") or self.key_at(stripped, i) is not None:
                self.lines[i] = " " * off + stripped   # the item's content as a block at its own column
                v, i = self.block(i, off)
            elif stripped[0] in "|>":
                v, i = self.block_scalar(stripped, i, ind)
            else:
                v, i = self.inline(stripped, i, ind)
            out.append(v)

    def block_scalar(self, header, i, ind):
        m = re.fullmatch(r"([|>])([-+]?)([ \t]+#.*)?[ \t]*", header)
        if not m:
            self.refuse("a block scalar header this reader does not support (explicit indentation?)", i)
        style, chomp = m.group(1), m.group(2)
        k = i + 1
        while k < self.n and self.lines[k].strip(" \t") == "":
            k += 1
        if k >= self.n or self.indent(k) <= ind:
            return ("\n" if chomp == "+" else ""), k
        ci = self.indent(k)
        body, j = [], i + 1
        while j < self.n:
            line = self.lines[j]
            if line.strip(" \t") == "":
                body.append("")
            elif len(line) - len(line.lstrip(" ")) < ci:
                break
            else:
                body.append(line[ci:])
            j += 1
        trailing = 0
        while body and body[-1] == "":
            body.pop()
            trailing += 1
        text = "\n".join(body) if style == "|" else fold(body)
        if chomp == "-":
            return text, j
        return text + "\n" + ("\n" * trailing if chomp == "+" else ""), j


class Flow:
    """Flow collections over a text that may span lines; `line0` is the line the text starts on."""

    def __init__(self, text, line0):
        self.t, self.line0 = text, line0

    def where(self, p):
        return "line %d" % (self.line0 + 1 + self.t.count("\n", 0, p))

    def refuse(self, msg, p):
        raise Refused("%s: %s" % (self.where(p), msg))

    def ws(self, p):
        t = self.t
        while p < len(t):
            if t[p] in " \t\n":
                p += 1
            elif t[p] == "#" and (p == 0 or t[p - 1] in " \t\n"):
                eol = t.find("\n", p)
                p = len(t) if eol < 0 else eol
            else:
                break
        return p

    def at(self, p):
        return self.t[p] if p < len(self.t) else ""

    def node(self, p):
        p = self.ws(p)
        c = self.at(p)
        if c == "[":
            return self.seq(p + 1)
        if c == "{":
            return self.map(p + 1)
        if c in ("'", '"'):
            return quoted(self.t, p, self.where(p))
        return self.plain(p)

    def seq(self, p):
        out = []
        while True:
            p = self.ws(p)
            if p >= len(self.t):
                self.refuse("a [ that is never closed", p)
            if self.at(p) == "]":
                return out, p + 1
            v, p = self.node(p)
            p = self.ws(p)
            if self.at(p) == ":":
                self.refuse("a `key: value` pair inside [ ] is not supported", p)
            out.append(v)
            if self.at(p) == ",":
                p += 1
            elif self.at(p) == "]":
                return out, p + 1
            else:
                self.refuse("expected , or ]", p)

    def map(self, p):
        out = {}
        while True:
            p = self.ws(p)
            if p >= len(self.t):
                self.refuse("a { that is never closed", p)
            if self.at(p) == "}":
                return out, p + 1
            if self.at(p) in ("'", '"'):
                k, p = quoted(self.t, p, self.where(p))
            else:
                m = PLAIN_KEY.match(self.t, p)
                if not m:
                    self.refuse("a key that is not letters, digits, _ . - or quoted", p)
                k, p = m.group(0), m.end()
            if self.at(p) != ":" or self.at(p + 1) not in (" ", "\t", "\n", ",", "}"):
                self.refuse("expected `: ` after the key %s" % shown(k), p)
            if k in out:
                self.refuse("the key %s appears twice" % shown(k), p)
            p = self.ws(p + 1)
            if self.at(p) in (",", "}"):
                v = None
            else:
                v, p = self.node(p)
            out[k] = v
            p = self.ws(p)
            if self.at(p) == ",":
                p += 1
            elif self.at(p) == "}":
                return out, p + 1
            else:
                self.refuse("expected , or }", p)

    def plain(self, p):
        t = self.t
        c = self.at(p)
        if c == "" or c in ",]}&*!%@`?|>" or (c == "-" and self.at(p + 1) in ("", " ", "\t", "\n", ",", "]", "}")):
            self.refuse("an empty value, or one starting with %r; quote it" % c, p)
        q = p
        while q < len(t):
            ch = t[q]
            if ch in ",]}\n" or (ch == ":" and self.at(q + 1) in ("", " ", "\t", "\n", ",", "]", "}")):
                break
            if ch in "[{":
                self.refuse("a [ or { inside a plain value; quote it", q)
            if ch == "#" and t[q - 1] in " \t":
                break
            q += 1
        v = t[p:q].rstrip(" \t")
        r = self.ws(q)
        if r > q and self.at(r) not in ("", ",", "]", "}", ":"):
            self.refuse("a plain value across lines; quote it", r)
        return resolve_plain(v, self.where(p)), q


def load_yaml(path):
    with open(path, encoding="utf-8") as f:
        return Reader(f.read()).parse()


# --- the checks -----------------------------------------------------------------------------------------------------

OUT = []


def clean(s):
    return re.sub(r"[\x00-\x1f\x7f]", " ", str(s))


def result(check, status, message, fix=""):
    OUT.append("R\t%s\t%s\t%s\t%s" % (check, status, redact(clean(message)), redact(clean(fix))))


def detail(check, text):
    OUT.append("D\t%s\t%s" % (check, redact(clean(text))))


def fact(name, value):
    OUT.append("F\t%s\t%s" % (name, redact(clean(value))))


def is_int(v):
    return isinstance(v, int) and not isinstance(v, bool)


def is_str(v, empty=False):
    return isinstance(v, str) and (empty or v.strip() != "")


def str_list(v, empty=True):
    return isinstance(v, list) and all(is_str(x) for x in v) and (empty or len(v) > 0)


TOP_KEYS = {"factory", "project", "mode", "commands", "work_kinds", "roles", "models", "ci", "licences", "human_gates",
            "deploy", "packs", "demo", "screens"}
TIERS = ("deep", "standard", "light")
TOP_EFFORTS = {"xhigh", "max", "ultra", "ultrathink"}
TOP_MODELS = {"claude-fable-5-2"}
CROSS_PROVIDER_TIERS = ("deep", "standard")   # a first review of this work runs on another provider than the builder
REVIEW_LISTS = ("re_review", "docs_only", "design", "audit_validation")   # models.reviews keys holding a list of specs
MODEL_LISTS = ("re_review", "docs_only", "design")   # the lists that review a builder's, fixer's or the lead's work
AUDITOR_ROLES = ("auditor", "auditor_deep", "auditor_light")   # discoverers whose candidates audit_validation checks
EFFORT_RANK = {"minimal": 0, "low": 1, "medium": 2, "high": 3, "xhigh": 4, "max": 5, "ultra": 6, "ultrathink": 6}
SPEC = re.compile(r"([a-z0-9][a-z0-9-]*)/([A-Za-z0-9][A-Za-z0-9._-]*)(?:/([a-z]+))?")
SLUG = re.compile(r"[a-z0-9][a-z0-9-]*")
# A model id whose line can be read: claude-<line>-<version>, the line in lower-case letters, the version numbers
# joined by "-" (claude-opus-5-6: line opus). model-policy.md › Reviews says how the line is read.
MODEL_LINE = re.compile(r"claude-([a-z]+)-([0-9]+(?:-[0-9]+)*)")
CHECK_NAME = re.compile(r"[a-z][a-z0-9_]*")
RUNNER_LABEL = re.compile(r"[A-Za-z0-9][A-Za-z0-9._-]*")
SEMVER = re.compile(r"[0-9]+\.[0-9]+\.[0-9]+([-+][0-9A-Za-z.-]+)?")
REPO = re.compile(r"[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+")
LANG = re.compile(r"[A-Za-z]{2,3}(-[A-Za-z0-9]{1,8})*")


# --- ci.services: test containers for the verify job and the nightly ------------------------------------------------
# One validator for two readers: factory doctor checks factory.yaml's ci.services with it, and factory-install loads
# this file and refuses its SERVICES answer (ci.services as one line of JSON) with it, before anything is written.
SERVICE_NAME = re.compile(r"[a-z][a-z0-9_-]{0,31}")
SERVICE_KEYS = {"image", "env", "ports", "health", "job_env"}
# <registry host[:port]/>name[/name...][:tag][@sha256:<64 hex>], lower case as registries require.
IMAGE = re.compile(r"(?:(?P<host>[a-z0-9](?:[a-z0-9.-]*[a-z0-9])?(?::[0-9]{1,5})?)/)?"
                   r"(?P<path>[a-z0-9]+(?:(?:[._]|__|-+)[a-z0-9]+)*(?:/[a-z0-9]+(?:(?:[._]|__|-+)[a-z0-9]+)*)*)"
                   r"(?::(?P<tag>[A-Za-z0-9_][A-Za-z0-9_.-]{0,127}))?(?P<digest>@sha256:[0-9a-f]{64})?")
ENV_NAME = re.compile(r"[A-Za-z_][A-Za-z0-9_]{0,63}")
PORT = re.compile(r"([0-9]{1,5})(?::([0-9]{1,5}))?(?:/(?:tcp|udp))?")
# A variable named for a credential (a `_`-separated part of its name) holds only a flag that switches a password
# off, never a password, even a throwaway one: a service that needs one runs in its trust or empty-password mode.
SECRET_NAME_PARTS = {"PASSWORD", "PASSWD", "PASS", "PWD", "SECRET", "SECRETS", "TOKEN", "KEY", "APIKEY",
                     "CREDENTIAL", "CREDENTIALS", "AUTH"}
NO_SECRET_VALUES = {"", "trust", "yes", "no", "true", "false", "1", "0"}
# Names the factory workflows set or read themselves: a job env of the same name would change what they do.
WORKFLOW_ENV = {"FACTORY_TEST_WORKERS", "SETUP", "CI_PR_VERIFY", "VERIFY", "CHECKS", "RUNNERS", "PRIVATE", "FORK",
                "EVENT", "RUN", "CHECK_SETUP", "GH_TOKEN", "REPO", "BRANCH", "SHA", "CI", "HOME", "PATH",
                "DEVELOPER_DIR"}
WORKFLOW_ENV_PREFIXES = ("GITHUB_", "RUNNER_", "ACTIONS_", "INPUT_", "FACTORY_")
HEALTH_BAD = set("\"'`\\")
# What a value may not hold, because the workflow could not carry it unchanged: every control character (C0 with tab,
# CR and LF, DEL, C1 with NEL), the line and paragraph separators YAML 1.1 reads as line breaks, a byte order mark,
# the non-characters U+FFFE and U+FFFF, and lone surrogates (JSON can decode one; it has no UTF-8 form). A shell drops
# a NUL silently, so `$<NUL>{{` would become `${{` after the check; refused here, nothing of it reaches the render.
UNCARRIED = re.compile("[\x00-\x1f\x7f-\x9f\u2028\u2029\ufeff\ufffe\uffff\ud800-\udfff]")
MAX_SERVICES = 8


def services_errors(services, path="ci.services"):
    """Every reason ci.services (or the SERVICES answer, the same shape) cannot be rendered, as diagnostics; empty
    when it can. The shape: {<name>: {image, env, ports, health, job_env}}; image is required and pinned (a tag other
    than latest, or a sha256 digest); env (the container's) and job_env (the verify job's and the nightly's) map
    variable names to one-line values; ports are `<port>` or `<runner port>:<container port>`; health is the command
    the runner waits on before the job's steps start. No value holds a line break, `${{` (GitHub would evaluate it)
    or a credential, and a variable named for a credential holds only a flag (NO_SECRET_VALUES)."""
    errs = []
    if not isinstance(services, dict):
        return ["%s: a map of service name to its image, env, ports, health and job_env" % path]
    if len(services) > MAX_SERVICES:
        errs.append("%s: at most %d services" % (path, MAX_SERVICES))
    job_names = {}

    def one_line(v, p, what):
        if isinstance(v, bool):
            v = "true" if v else "false"
        elif isinstance(v, int):
            v = str(v)
        if not isinstance(v, str):
            errs.append("%s: %s" % (p, what))
            return None
        if UNCARRIED.search(v):
            errs.append("%s: one line of printable text: no line break, tab, NUL or other control character, which "
                        "the workflow cannot carry unchanged" % p)
            return None
        if "${{" in v:
            errs.append("%s: holds ${{, which GitHub would evaluate" % p)
            return None
        if is_secret(v) or ANY_SECRET.search(v):
            errs.append("%s: looks like a credential (value not shown); no secrets in a CI service" % p)
            return None
        if len(v) > 256:
            errs.append("%s: at most 256 characters" % p)
            return None
        return v

    def env_map(m, p, job):
        if not isinstance(m, dict):
            errs.append("%s: a map of variable name to value" % p)
            return
        for name, v in m.items():
            pv = "%s.%s" % (p, key(name))
            if not isinstance(name, str) or not ENV_NAME.fullmatch(name):
                errs.append("%s: a variable name (letters, digits and _, not starting with a digit)" % pv)
                continue
            val = one_line(v, pv, "a value: text, a number or true/false")
            if val is not None and set(name.upper().split("_")) & SECRET_NAME_PARTS and val.lower() not in NO_SECRET_VALUES:
                errs.append("%s: named for a credential, so it may only switch one off (%s); use the service's trust or "
                            "empty-password mode, never a password" % (pv, ", ".join(sorted(x or "''" for x in NO_SECRET_VALUES))))
            if job:
                if name.upper() in WORKFLOW_ENV or name.upper().startswith(WORKFLOW_ENV_PREFIXES):
                    errs.append("%s: the factory workflows use this name themselves" % pv)
                elif name in job_names:
                    errs.append("%s: also set by %s; each job variable comes from one service" % (pv, job_names[name]))
                else:
                    job_names[name] = p

    for name, svc in services.items():
        ps = "%s.%s" % (path, key(name))
        if not isinstance(name, str) or not SERVICE_NAME.fullmatch(name):
            errs.append("%s: a service name (lower case letters, digits, - and _, starting with a letter, at most 32)" % ps)
            continue
        if not isinstance(svc, dict):
            errs.append("%s: a map with image, and optionally env, ports, health and job_env" % ps)
            continue
        for k in svc:
            if k not in SERVICE_KEYS:
                errs.append("%s: unknown key %s" % (ps, shown(k)))
        image = svc.get("image")
        m = IMAGE.fullmatch(image) if isinstance(image, str) else None
        if not isinstance(image, str):
            errs.append("%s.image: required, a container image" % ps)
        elif one_line(image, ps + ".image", "a container image") is None:
            pass
        elif not m:
            errs.append("%s.image: not a container image reference (<name>:<tag> or <name>@sha256:<digest>, lower case)"
                        % ps)
        elif not m.group("digest") and (not m.group("tag") or m.group("tag") == "latest"):
            errs.append("%s.image: not pinned; give a version tag (not latest) or a sha256 digest" % ps)
        if "env" in svc:
            env_map(svc["env"], ps + ".env", False)
        if "job_env" in svc:
            env_map(svc["job_env"], ps + ".job_env", True)
        if "ports" in svc:
            ports = svc["ports"]
            if not isinstance(ports, list) or not ports:
                errs.append("%s.ports: a non-empty list of ports" % ps)
            else:
                for i, port in enumerate(ports):
                    pp = "%s.ports[%d]" % (ps, i)
                    text = str(port) if isinstance(port, int) and not isinstance(port, bool) else port
                    pm = PORT.fullmatch(text) if isinstance(text, str) else None
                    if not pm or not all(1 <= int(n) <= 65535 for n in pm.groups() if n is not None):
                        errs.append("%s: a port (1 to 65535) or <runner port>:<container port>" % pp)
        if "health" in svc:
            h = one_line(svc["health"], ps + ".health", "a command")
            if h is not None and (not h.strip() or HEALTH_BAD & set(h)):
                errs.append("%s.health: a non-empty command without quotes, backquotes or backslashes" % ps)
    return errs


def walk_secrets(node, path, found):
    if isinstance(node, dict):
        for k, v in node.items():
            p = "%s.%s" % (path, key(k)) if path else key(k)
            if is_secret(str(k)):
                found.append(path or "(top level)")
            walk_secrets(v, p, found)
    elif isinstance(node, list):
        for n, v in enumerate(node):
            walk_secrets(v, "%s[%d]" % (path, n), found)
    elif is_secret(node):
        found.append(path)


def merge(base, over):
    """Maps merge per key; lists and scalars replace."""
    if isinstance(base, dict) and isinstance(over, dict):
        out = dict(base)
        for k, v in over.items():
            out[k] = merge(base.get(k), v) if k in base else v
        return out
    return over


def unknown(node, allowed, path, errs):
    for k in node:
        if k not in allowed:
            errs.append("%s: unknown key %s" % (path, shown(k)))


def model_line(provider, model):
    """The model of a spec as the review rules compare it: two versions of one model line are the same model. A
    claude spec whose id is claude-<line>-<version> (MODEL_LINE) gives (provider, line, True); any other id, such as a
    Codex one or a Claude id whose line cannot be told, gives (provider, id, False) and is compared by its exact id."""
    mm = MODEL_LINE.fullmatch(model) if provider == "claude" else None
    return (provider, mm.group(1), True) if mm else (provider, model, False)


def check_models(project_models, defaults, errs, warns):
    core = (defaults or {}).get("models") or {}
    if project_models is not None and not isinstance(project_models, dict):
        errs.append("models: must be a map")
        return
    pm = project_models or {}
    unknown(pm, {"tiers", "agents", "helpers", "reviews", "escalation"}, "models", errs)
    for part in ("tiers", "agents", "helpers", "reviews"):
        if part in pm and not isinstance(pm[part], dict):
            errs.append("models.%s: must be a map" % part)
            return
    for part in ("agents", "helpers", "reviews"):
        if core.get(part):
            unknown(pm.get(part) or {}, set(core[part]), "models." + part, errs)
    unknown(pm.get("tiers") or {}, set(TIERS), "models.tiers", errs)
    for tier, v in (pm.get("tiers") or {}).items():
        if not isinstance(v, dict):
            errs.append("models.tiers.%s: must be a map of build and review" % tier)
            return
        unknown(v, {"build", "review"}, "models.tiers." + tier, errs)
    for k, v in (pm.get("reviews") or {}).items():
        if k in REVIEW_LISTS and not str_list(v, empty=False):
            errs.append("models.reviews.%s: must be a non-empty list of model specs" % key(k))
            return
    if "escalation" in pm and not str_list(pm["escalation"], empty=False):
        errs.append("models.escalation: must be a non-empty list of model specs")
        return
    m = merge(core, pm)

    def origin(path):
        node = pm
        for part in path.split("[")[0].split(".")[1:]:
            if not isinstance(node, dict) or part not in node:
                return "the core defaults"
            node = node[part]
        return "factory.yaml"

    def spec(path, v):
        mm = SPEC.fullmatch(v) if isinstance(v, str) else None
        if not mm:
            errs.append("%s: %s is not <provider>/<model>[/<effort>]" % (path, shown(v)))
        return mm

    defaults_list = []
    for tier in TIERS:
        t = (m.get("tiers") or {}).get(tier)
        if not isinstance(t, dict) or "build" not in t or "review" not in t:
            errs.append("models.tiers.%s: needs build and review" % tier)
            continue
        b, r = spec("models.tiers.%s.build" % tier, t["build"]), spec("models.tiers.%s.review" % tier, t["review"])
        defaults_list += [("models.tiers.%s.build" % tier, b), ("models.tiers.%s.review" % tier, r)]
        if b and r and tier in CROSS_PROVIDER_TIERS and b.group(1) == r.group(1):
            errs.append("models.tiers.%s: build and review use the same provider (%s); a first review of %s work runs"
                        " on another" % (tier, shown(b.group(1), quote=False), tier))
        elif b and r and model_line(b.group(1), b.group(2)) == model_line(r.group(1), r.group(2)):
            same = "%s/%s" % (b.group(1), b.group(2))
            if b.group(2) != r.group(2):
                same += " and %s, versions of one model line" % r.group(2)
            errs.append("models.tiers.%s: build and review use the same model (%s); the reviewer must use another"
                        % (tier, shown(same, quote=False, limit=120)))
    for part in ("agents", "helpers", "reviews"):
        for k, v in (m.get(part) or {}).items():
            p = "models.%s.%s" % (part, key(k))
            if part == "reviews" and k in REVIEW_LISTS:
                if not str_list(v, empty=False):
                    errs.append("%s: must be a non-empty list of model specs" % p)
                    continue
                defaults_list += [("%s[%d]" % (p, n), spec("%s[%d]" % (p, n), x)) for n, x in enumerate(v)]
            else:
                defaults_list.append((p, spec(p, v)))
    # Each review list must hold, for every model whose work it may review (each tier's builder and the lead, who fixes
    # findings itself), a candidate on another model. A different effort, or another version of the same model line,
    # never makes a candidate independent.
    def ident(v):
        mm = SPEC.fullmatch(v) if isinstance(v, str) else None
        return model_line(mm.group(1), mm.group(2)) if mm else None
    def name(v):
        mm = SPEC.fullmatch(v)
        return "%s/%s" % (mm.group(1), mm.group(2))
    authors = []
    for tier in TIERS:
        t = (m.get("tiers") or {}).get(tier)
        if isinstance(t, dict) and ident(t.get("build")):
            authors.append(("models.tiers.%s.build" % tier, ident(t["build"]), name(t["build"])))
    if ident((m.get("agents") or {}).get("lead")):
        authors.append(("models.agents.lead", ident(m["agents"]["lead"]), name(m["agents"]["lead"])))
    for k in MODEL_LISTS:
        v = (m.get("reviews") or {}).get(k)
        cands = [ident(x) for x in v] if str_list(v, empty=False) else []
        if not cands or None in cands:
            continue   # a missing list or a bad spec is reported above
        seen = set()
        for path, who, shown_as in authors:
            if who in seen or any(c != who for c in cands):
                continue
            seen.add(who)
            what = "that model or another version of its line" if who[2] else "that model"
            errs.append("models.reviews.%s: no entry can review work by %s (%s): every candidate is %s; add one"
                        " on another model (set in %s)" % (key(k), shown(shown_as, quote=False), path, what,
                                                           origin("models.reviews." + k)))
    # An audit's validator runs on another provider than the specialist that found the candidate: another model of the
    # same provider never counts, and nothing falls back to the discoverer's provider. So each auditor role needs an
    # entry of audit_validation on another provider.
    v = (m.get("reviews") or {}).get("audit_validation")
    vals = [ident(x) for x in v] if str_list(v, empty=False) else []
    if v is None or (vals and None not in vals):   # a bad list or a bad spec is reported above
        for role in AUDITOR_ROLES:
            who = ident((m.get("agents") or {}).get(role))
            if who and not any(c[0] != who[0] for c in vals):
                errs.append("models.agents.%s: no entry of models.reviews.audit_validation can validate its findings:"
                            " none is on another provider than %s; add one (set in %s)"
                            % (role, shown(who[0], quote=False),
                               " and ".join(sorted({origin("models.agents." + role),
                                                    origin("models.reviews.audit_validation")}))))
    for path, mm in defaults_list:
        if mm and (mm.group(3) in TOP_EFFORTS or mm.group(2) in TOP_MODELS):
            errs.append("%s: %s is a top setting, for escalation only, never a default (set in %s)"
                        % (path, shown(mm.group(0), quote=False), origin(path)))
    ladder = m.get("escalation") or []
    specs = [spec("models.escalation[%d]" % n, v) for n, v in enumerate(ladder)]
    order = []
    for v in (core.get("escalation") or []):
        mm = SPEC.fullmatch(v) if isinstance(v, str) else None
        if mm and (mm.group(1), mm.group(2)) not in order:
            order.append((mm.group(1), mm.group(2)))
    where = origin("models.escalation")
    for n in range(1, len(specs)):
        a, b = specs[n - 1], specs[n]
        if not a or not b:
            continue
        ma, mb = (a.group(1), a.group(2)), (b.group(1), b.group(2))
        ea, eb = EFFORT_RANK.get(a.group(3) or ""), EFFORT_RANK.get(b.group(3) or "")
        step = "models.escalation: %s -> %s" % (shown(a.group(0), quote=False), shown(b.group(0), quote=False))
        if ma == mb:
            if ea is None or eb is None:
                warns.append("%s: cannot tell whether this steps up (an effort is missing or unknown)" % step)
            elif eb <= ea:
                errs.append("%s steps down or stays level; the ladder only steps up (set in %s)" % (step, where))
        elif ma in order and mb in order:
            if order.index(mb) < order.index(ma):
                errs.append("%s steps down to a weaker model; the ladder only steps up (set in %s)" % (step, where))
        else:
            warns.append("%s: cannot tell whether this steps up (a model the core ladder does not rank)" % step)


def workflow_files(target):
    """The workflow files of .github/workflows (top level, regular .yml and .yaml files), as (name, path), sorted; []
    when there are none or the folder cannot be read. Every part below the repo root must be a real folder or file: a
    link could lead outside the repo."""
    github = os.path.join(target, ".github")
    folder = os.path.join(github, "workflows")
    try:
        if os.path.islink(github) or os.path.islink(folder) or not os.path.isdir(folder):
            return []
        return [(n, os.path.join(folder, n)) for n in sorted(os.listdir(folder))
                if n.endswith((".yml", ".yaml"))
                and os.path.isfile(os.path.join(folder, n)) and not os.path.islink(os.path.join(folder, n))]
    except OSError:
        return []


def read_workflow(path):
    """A workflow file read with the reader above, as a map; None when it cannot be read or is not a map."""
    try:
        doc = load_yaml(path)
    except (Refused, OSError, UnicodeDecodeError, RecursionError):
        return None
    return doc if isinstance(doc, dict) else None


def workflow_events(doc):
    """The events in a workflow's `on:` (a name, a list of names or a map), as a set; None when it cannot be told."""
    on = doc.get("on")
    if is_str(on):
        return {on}
    if isinstance(on, list) and on and all(is_str(x) for x in on):
        return set(on)
    if isinstance(on, dict) and on:
        return {str(k) for k in on}
    return None


# Events that start a workflow only when a person or another workflow asks: such a workflow adds no check to a pull
# request by itself.
BY_HAND = {"workflow_dispatch", "workflow_call"}
# Events that start a run on every pull request or push, and so spend a private repo's minutes by themselves.
HOSTED_TRIGGERS = ("pull_request", "pull_request_target", "push")
# GitHub's own runner labels: exactly the GITHUB_HOSTED set of the core's factory-ci.yml template (its select step),
# which says where they come from; factory-doctor.test.sh checks that the two agree. A label counts as GitHub-hosted
# only when it is one of these, alone: never by its prefix, and a list or a runner group is always a runner of your
# own (decision 22 of the factory's plan).
GITHUB_HOSTED = {
    "ubuntu-latest", "ubuntu-26.04", "ubuntu-24.04", "ubuntu-22.04", "ubuntu-slim",
    "ubuntu-26.04-arm", "ubuntu-24.04-arm", "ubuntu-22.04-arm",
    "windows-latest", "windows-2025", "windows-2025-vs2026", "windows-2022",
    "windows-11-arm", "windows-11-vs2026-arm",
    "macos-latest", "macos-26", "macos-15", "macos-26-intel", "macos-15-intel",
    "macos-latest-xlarge", "macos-26-xlarge", "macos-15-xlarge",
    "macos-latest-large", "macos-26-large", "macos-15-large",
    "xcode-27", "xcode-27-xlarge",
}


def hosted_runs(doc):
    """Why a workflow may spend hosted minutes by itself: "<events> on <how>", or "" when it starts on none of
    HOSTED_TRIGGERS or none of its jobs can land on a GitHub-hosted runner. `runs-on` as one label of GITHUB_HOSTED is
    GitHub-hosted; an expression, or a job that calls a reusable workflow, cannot be told and counts as may be."""
    events = workflow_events(doc)
    if events is None:
        return ""
    hit = [e for e in HOSTED_TRIGGERS if e in events]
    if not hit:
        return ""
    jobs = doc.get("jobs") if isinstance(doc.get("jobs"), dict) else {}
    labels, maybe = [], False
    for job in jobs.values():
        if not isinstance(job, dict):
            continue
        ro = job.get("runs-on")
        if is_str(ro) and "${{" in ro:
            maybe = True
        elif is_str(ro) and ro in GITHUB_HOSTED:
            if ro not in labels:
                labels.append(ro)
        elif ro is None and "uses" in job:
            maybe = True
    if not labels and not maybe:
        return ""
    how = ", ".join(labels) if labels else ""
    if maybe:
        how += (" and " if how else "") + "a runner it chooses as it runs (it may be GitHub-hosted)"
    return "%s on %s" % (", ".join(hit), how)


def own_workflows(target, limit=5, by_hand=None):
    """The project's own workflow files (.github/workflows, top level, not factory-*) that a pull request can start, as
    a shown, comma-joined list capped at `limit` names; "" when there are none or the folder cannot be read. A
    workflow whose `on:` holds only BY_HAND events adds no check to a pull request: it is left out, and its shown name
    goes to `by_hand` (a list) when given. One that cannot be read counts."""
    names = []
    for n, path in workflow_files(target):
        if n.startswith("factory-"):
            continue
        doc = read_workflow(path)
        events = workflow_events(doc) if doc is not None else None
        if events and events <= BY_HAND:
            if by_hand is not None:
                by_hand.append(shown(n, quote=False))
            continue
        names.append(n)
    more = len(names) - limit
    out = ", ".join(shown(n, quote=False) for n in names[:limit])
    return out + (" and %d more" % more if more > 0 else "")


def hosted_ci_facts(target):
    """The facts the shell's hosted-ci check reads: one `hosted_wf` per workflow that may spend hosted minutes by
    itself ("<file> (<why>)"), and one `hosted_wf_unread` per workflow file the reader cannot read."""
    for n, path in workflow_files(target):
        doc = read_workflow(path)
        if doc is None:
            fact("hosted_wf_unread", shown(n, quote=False))
            continue
        why = hosted_runs(doc)
        if why:
            fact("hosted_wf", "%s (%s)" % (shown(n, quote=False), why))


# --- deploy targets: the plain environments and a store recipe's (reference/deploy-contract.md, rule 1 and S1) ----------
PLAIN_ENVS = ("preview", "staging", "production")
STORE_ENVS = ("testflight", "app-store")
DEPLOY_CONTRACT = 3     # the version of reference/deploy-contract.md this core judges recipes against
RECIPE_NAME = re.compile(r"[a-z0-9][a-z0-9-]*")


def recipe_manifest(target, recipe):
    """A target's installed recipe manifest, .factory/recipes/<recipe>/recipe.yaml under `target`, as a map, or a
    string that says why it cannot be read. The installed copy is the one factory-install wrote and core.lock records,
    so a manifest edited in a checkout is a core.lock finding. Every part below `target` must be a real folder or file,
    never a link. The gate gives `target` as a folder holding factory.yaml and these manifests from the commit it
    judges, links kept as links (factory.py's gate_config)."""
    if not is_str(recipe) or not RECIPE_NAME.fullmatch(recipe):
        return "its recipe is not a recipe folder name"
    parts = [".factory", "recipes", recipe, "recipe.yaml"]
    try:
        for i in range(1, len(parts) + 1):
            if os.path.islink(os.path.join(target, *parts[:i])):
                return "its manifest .factory/recipes/%s/recipe.yaml is reached through a link" % recipe
        path = os.path.join(target, *parts)
        if not os.path.isfile(path):
            return "its manifest .factory/recipes/%s/recipe.yaml is not installed" % recipe
        manifest = load_yaml(path)
    except (Refused, OSError, UnicodeDecodeError):
        return "its manifest .factory/recipes/%s/recipe.yaml cannot be read" % recipe
    if not isinstance(manifest, dict):
        return "its manifest .factory/recipes/%s/recipe.yaml is not a map" % recipe
    return manifest


def manifest_store(manifest):
    """True or False from a manifest's `store` (leaving it out means False), or a string that says why not."""
    if not isinstance(manifest, dict):
        return manifest
    store = manifest.get("store", False)
    if store is not True and store is not False:
        return "its manifest's store is not true or false"
    return store


def recipe_store(target, recipe):
    """Whether a target's recipe is a store recipe: True, False, or a string that says why it cannot tell."""
    return manifest_store(recipe_manifest(target, recipe))


def manifest_env_errors(manifest, env_name, e, w, pe, store):
    """An environment against its recipe's manifest (deploy contract rule 1; S1 keeps its limits for a store
    environment): its trigger is one the manifest lists for that environment, `manual` only for a recipe that
    runs_on: machine, and it has a `url` when the manifest lists it in `needs_url`."""
    rules, nolist = ("rule 1 and S1", "S1") if store else ("rule 1", "rule 1")
    errs = []
    runs_on = manifest.get("runs_on")
    if runs_on == "machine":
        if w != "manual":
            errs.append("%s.when: manual only, since its recipe runs_on: machine (deploy contract %s)" % (pe, rules))
    elif runs_on != "ci":
        errs.append("%s.when: cannot be judged: its recipe's runs_on is not ci or machine" % pe)
    envs = manifest.get("environments")
    listed = envs.get(env_name) if isinstance(envs, dict) else None
    kind = "pr-label" if w.startswith("pr-label:") else w
    if not str_list(listed):
        errs.append("%s: its recipe's manifest lists no triggers for %s (deploy contract %s)" % (pe, env_name, nolist))
    elif kind not in listed:
        errs.append("%s.when: %s is not a trigger its recipe lists for %s (it lists %s; deploy contract %s)"
                    % (pe, shown(kind, quote=False), env_name, ", ".join(shown(x, quote=False) for x in listed)
                       or "none", rules))
    needs = manifest.get("needs_url", [])
    if not str_list(needs):
        errs.append("%s.url: cannot be judged: its recipe's needs_url is not a list of environments" % pe)
    elif env_name in needs and "url" not in e:
        errs.append("%s.url: required, since its recipe lists %s in needs_url: its smoke check reads the url (deploy "
                    "contract rule 1)" % (pe, env_name))
    return errs


# The `with` schema subset a recipe manifest uses (deploy contract, "How a recipe declares itself"): each type and
# what a value of it is. A string with a line break never matches a pattern: Python's `$` would accept one before a
# final line break, which JSON Schema's does not.
WITH_TYPES = {"string": ("a string", lambda v: isinstance(v, str)), "integer": ("an integer", is_int),
              "boolean": ("true or false", lambda v: isinstance(v, bool)), "array": ("a list", lambda v: isinstance(v, list)),
              "object": ("a map", lambda v: isinstance(v, dict))}


def with_value_errors(spec, v, pv):
    """One `with` value against its schema entry in the recipe's manifest: type, pattern (strings) and items (lists)."""
    t = spec.get("type") if isinstance(spec, dict) else None
    if not isinstance(t, str) or t not in WITH_TYPES:     # a list or map type is unhashable: never looked up
        return ["%s: cannot be judged: its recipe's manifest gives it no type of string, integer, boolean, array or "
                "object" % pv]
    what, ok = WITH_TYPES[spec["type"]]
    if not ok(v):
        return ["%s: %s, as its recipe's manifest says" % (pv, what)]
    errs = []
    if spec["type"] == "string" and "pattern" in spec:
        pat = spec["pattern"]
        try:
            rx = re.compile(pat) if is_str(pat) else None
        except re.error:
            rx = None
        if rx is None:
            errs.append("%s: cannot be judged: its recipe's pattern is not a regular expression" % pv)
        elif "\n" in v or "\r" in v or not rx.search(v):
            errs.append("%s: %s does not match its recipe's pattern %s" % (pv, shown(v), shown(pat, quote=False)))
    if spec["type"] == "array" and "items" in spec:
        for i, x in enumerate(v):
            errs.extend(with_value_errors(spec["items"], x, "%s[%d]" % (pv, i)))
    return errs


def with_errors(manifest, w, p):
    """A target's `with` against its recipe's manifest `with`: every required key set, no key the recipe does not
    list, and each value of the type and pattern the manifest gives (deploy contract, "What each reader does")."""
    schema = manifest.get("with", {})
    if not isinstance(schema, dict):
        return ["%s.with: cannot be judged: its recipe's manifest has no with map" % p]
    errs = []
    for k, v in w.items():
        pk = "%s.with.%s" % (p, key(k))
        if k not in schema:
            errs.append("%s: not a setting its recipe knows (its manifest's with lists %s)"
                        % (pk, ", ".join(key(x) for x in schema) or "none"))
        else:
            errs.extend(with_value_errors(schema[k], v, pk))
    for k, spec in schema.items():
        if k not in w and isinstance(spec, dict) and spec.get("required") is True:
            errs.append("%s.with.%s: required by its recipe" % (p, key(k)))
    return errs


def pack_shipped(target, pack):
    """True when the pack is installed: its files are under .factory/packs/<pack>/. Limit: a pack made only of a
    skills/ folder would install nothing there and count as not installed; no such pack exists today."""
    return SLUG.fullmatch(pack) is not None and os.path.isdir(os.path.join(target, ".factory", "packs", pack))


def pack_hunter_areas(target, doc):
    """The hunter areas the listed packs add, as the installer does (factory-install labels): a listed pack that ships
    .factory/packs/<pack>/hunt-area.md adds an area named after the pack."""
    packs = (doc or {}).get("packs")
    if not str_list(packs):
        return []
    return [p for p in packs
            if SLUG.fullmatch(p) and os.path.isfile(os.path.join(target, ".factory", "packs", p, "hunt-area.md"))]


def check_factory_yaml(target, defaults):
    """Returns the parsed document (or None) after reporting the factory.yaml result."""
    path = os.path.join(target, "factory.yaml")
    name = "factory.yaml"
    if not os.path.isfile(path):
        result(name, "fail", "no factory.yaml at the repo root", "install the factory with /factory-init, which writes it")
        return None
    try:
        doc = load_yaml(path)
    except Refused as e:
        result(name, "fail", "cannot be read: %s" % e, "fix that line; quote values the reader names and keep to the "
               "subset in the factory-doctor skill")
        return None
    except (OSError, UnicodeDecodeError) as e:
        result(name, "fail", "cannot be read: %s" % e.__class__.__name__, "make factory.yaml a readable UTF-8 file")
        return None
    if not isinstance(doc, dict):
        result(name, "fail", "is not a map of keys", "start from the core template (factory-init writes it)")
        return None
    errs, warns, notes = [], [], []
    found = []
    walk_secrets(doc, "", found)
    for p in found:
        errs.append("%s: looks like a credential (value not shown); no secrets in factory.yaml, ever" % p)
    unknown(doc, TOP_KEYS, "(top level)", errs)

    if not is_str(doc.get("factory")) or not SEMVER.fullmatch(doc["factory"]):
        errs.append("factory: required, the core version as a semver string such as 0.1.0")
    project = doc.get("project")
    if not isinstance(project, dict):
        errs.append("project: required, a map with repo and languages")
        project = {}
    unknown(project, {"repo", "name", "languages"}, "project", errs)
    if not is_str(project.get("repo")) or not REPO.fullmatch(project["repo"]):
        errs.append("project.repo: required, owner/name")
    if "name" in project and not is_str(project["name"]):
        errs.append("project.name: must be a string")
    langs = project.get("languages")
    if not str_list(langs, empty=False) or not all(LANG.fullmatch(x) for x in langs):
        errs.append("project.languages: required, a non-empty list of BCP 47 language tags")
    mode = doc.get("mode", "solo")
    if mode not in ("solo", "team"):
        errs.append("mode: solo or team")

    commands = doc.get("commands")
    checks = {}
    if not isinstance(commands, dict):
        errs.append("commands: required, a map with at least verify")
        commands = {}
    unknown(commands, {"setup", "verify", "serve", "checks"}, "commands", errs)
    if "setup" in commands and not is_str(commands["setup"]):
        errs.append("commands.setup: must be a command")
    if not is_str(commands.get("verify")):
        errs.append("commands.verify: required, the one command every change must pass")
    serve = commands.get("serve")
    if serve is None:
        warns.append("commands.serve: not set, so hunters and the validator can only run tests")
    elif not isinstance(serve, dict) or not is_str(serve.get("run")):
        errs.append("commands.serve: a map with run (required) and ready")
    else:
        unknown(serve, {"run", "ready"}, "commands.serve", errs)
        if "ready" in serve and not (is_str(serve["ready"]) and serve["ready"].startswith("/")):
            errs.append("commands.serve.ready: a URL path starting with /")
    if "checks" in commands:
        checks = commands["checks"]
        if not isinstance(checks, dict):
            errs.append("commands.checks: a map of name to check")
            checks = {}
        for cn, c in checks.items():
            p = "commands.checks.%s" % key(cn)
            if not CHECK_NAME.fullmatch(str(cn)) or cn == "verify":
                errs.append("%s: names are lower case with _, and verify is reserved" % p)
            if not isinstance(c, dict) or not is_str(c.get("run")):
                errs.append("%s: a map with run (required), setup, when, heavy, gate" % p)
                continue
            unknown(c, {"run", "setup", "when", "heavy", "gate"}, p, errs)
            if "setup" in c and not is_str(c["setup"]):
                errs.append("%s.setup: must be a command, like run" % p)
            if "when" in c and not str_list(c["when"], empty=False):
                errs.append("%s.when: a non-empty glob list" % p)
            for b in ("heavy", "gate"):
                if b in c and not isinstance(c[b], bool):
                    errs.append("%s.%s: true or false" % (p, b))

    wk = doc.get("work_kinds", {})
    if not isinstance(wk, dict):
        errs.append("work_kinds: a map of kind to tier")
    else:
        for k, v in wk.items():
            if not SLUG.fullmatch(str(k)):
                errs.append("work_kinds.%s: kinds are lower case with -" % key(k))
            if v not in TIERS:
                errs.append("work_kinds.%s: %s is not a tier (deep, standard, light)" % (key(k), shown(v)))

    roles = doc.get("roles", {})
    if not isinstance(roles, dict):
        errs.append("roles: a map of name to role")
        roles = {}
    for rn, r in roles.items():
        p = "roles.%s" % key(rn)
        if not SLUG.fullmatch(str(rn)):
            errs.append("%s: role names are lower case with -" % p)
        if not isinstance(r, dict) or not str_list(r.get("owns"), empty=False):
            errs.append("%s.owns: required, a non-empty glob list" % p)
            continue
        unknown(r, {"owns", "skills"}, p, errs)
        if "skills" in r and not str_list(r["skills"]):
            errs.append("%s.skills: a list of skill names" % p)
    if mode == "team" and not roles:
        errs.append("roles: team mode needs at least one role")

    check_models(doc.get("models"), defaults, errs, warns)

    ci = doc.get("ci", {})
    nightly = []
    if not isinstance(ci, dict):
        errs.append("ci: a map with pr, nightly, skip_paths, runners, external, hosted, services")
    else:
        unknown(ci, {"pr", "nightly", "skip_paths", "runners", "external", "hosted", "services"}, "ci", errs)
        if "services" in ci:
            errs += services_errors(ci["services"])
        if "hosted" in ci and ci["hosted"] not in ("pr", "manual"):
            errs.append("ci.hosted: pr (Factory CI runs on pull requests) or manual (it starts only by hand)")
        lists = {}
        for lk in ("pr", "nightly"):
            v = ci.get(lk, [] if lk == "nightly" else ["verify"])
            if not str_list(v):
                errs.append("ci.%s: a list of check names" % lk)
                continue
            lists[lk] = v
            for cn in v:
                if cn != "verify" and cn not in checks:
                    errs.append("ci.%s: %s is neither verify nor a key of commands.checks" % (lk, shown(cn)))
            if lk == "nightly":
                nightly = v
        runners = ci.get("runners", {})
        if not isinstance(runners, dict):
            errs.append("ci.runners: a map of check name to a runner label or a list of labels")
        else:
            for cn, r in runners.items():
                pr_ = "ci.runners.%s" % key(cn)
                if cn == "verify":
                    errs.append("%s: verify always runs on ubuntu-latest; put what needs another runner in a check" % pr_)
                elif cn not in lists.get("pr", []):
                    errs.append("%s: only a check listed in ci.pr can have a runner" % pr_)
                if cn in lists.get("nightly", []):
                    errs.append("%s: the nightly runs its checks in one Linux job, so a check with a runner cannot be "
                                "in ci.nightly; run it nightly in a workflow of your own, listed in ci.external" % pr_)
                labels = [r] if isinstance(r, str) else r
                if not (isinstance(labels, list) and labels
                        and all(is_str(x) and RUNNER_LABEL.fullmatch(x) for x in labels)):
                    errs.append("%s: a runner label (letters, digits, . _ -) or a non-empty list of labels" % pr_)
        if "skip_paths" in ci and not str_list(ci["skip_paths"]):
            errs.append("ci.skip_paths: a glob list")
        ext = ci.get("external", [])
        if not isinstance(ext, list):
            errs.append("ci.external: a list of entries, each with workflow and jobs")
        else:
            for i, e in enumerate(ext):
                pe = "ci.external[%d]" % i
                if not isinstance(e, dict):
                    errs.append("%s: a map with workflow and jobs" % pe)
                    continue
                unknown(e, {"workflow", "jobs", "covered_by"}, pe, errs)
                if not is_str(e.get("workflow")):
                    errs.append("%s.workflow: a workflow name" % pe)
                if not str_list(e.get("jobs"), empty=False):
                    errs.append("%s.jobs: a non-empty list of job names" % pe)
                cover = e.get("covered_by", [])
                if "covered_by" in e and not str_list(cover, empty=False):
                    errs.append("%s.covered_by: a non-empty list of check names" % pe)
                    cover = []
                for cn in cover:
                    if cn != "verify" and cn not in checks:
                        errs.append("%s.covered_by: %s is neither verify nor a key of commands.checks" % (pe, shown(cn)))
            if not ext:
                by_hand = []
                own = own_workflows(target, by_hand=by_hand)
                for n in by_hand:
                    notes.append("%s starts only by hand (workflow_dispatch or workflow_call): it adds no check to a "
                                 "pull request, so it needs no ci.external entry" % n)
                if own:
                    warns.append(
                        "ci.external is empty, but this repo has its own workflows (%s): their checks are not "
                        "factory.yaml checks, so the merge gate may refuse PRs; list their jobs in ci.external "
                        "(docs/factory-yaml.md > ci.external)" % own)

    lic = doc.get("licences", {})
    if not isinstance(lic, dict):
        errs.append("licences: a map with allow and dev_only")
    else:
        unknown(lic, {"allow", "dev_only"}, "licences", errs)
        for lk in ("allow", "dev_only"):
            if lk in lic and not str_list(lic[lk]):
                errs.append("licences.%s: a list of SPDX ids" % lk)
    if "human_gates" in doc and not str_list(doc["human_gates"]):
        errs.append("human_gates: a list of sentences")
    if "screens" in doc and not str_list(doc["screens"]):
        errs.append("screens: a glob list")
    if "packs" in doc and not (str_list(doc["packs"]) and all(SLUG.fullmatch(x) for x in doc["packs"])):
        errs.append("packs: a list of pack names")
    else:
        # A listed pack is installed under .factory/packs/<pack>/ (factory-install emit_pack). The project holds no
        # list of the packs its core ships, so a missing folder is either a pack not installed yet or a name no core
        # ships (which the installer refuses: "pack <name> is not in this core version"); the message names both.
        for pk in doc.get("packs") or []:
            if not pack_shipped(target, pk):
                errs.append("packs: '%s' is not installed (no .factory/packs/%s/): a pack the core ships is installed "
                            "by /factory-init or the next factory update, and a name the core does not ship is refused "
                            "there (see docs/factory-yaml.md > packs for the packs that exist)" % (pk, pk))

    demo = doc.get("demo", {})
    if not isinstance(demo, dict):
        errs.append("demo: a map with flows")
    else:
        unknown(demo, {"flows"}, "demo", errs)
        flows = demo.get("flows", [])
        if not isinstance(flows, list):
            errs.append("demo.flows: a list of flows, each with name, surface and steps")
        else:
            names = set()
            for i, f in enumerate(flows):
                pf = "demo.flows[%d]" % i
                if not isinstance(f, dict):
                    errs.append("%s: a map with name, surface and steps" % pf)
                    continue
                unknown(f, {"name", "surface", "steps"}, pf, errs)
                if not is_str(f.get("name")):
                    errs.append("%s.name: a flow name" % pf)
                elif f["name"] in names:
                    errs.append("%s.name: %s is used by an earlier flow" % (pf, shown(f["name"])))
                else:
                    names.add(f["name"])
                if f.get("surface") not in ("ui", "http", "command"):
                    errs.append("%s.surface: ui, http or command" % pf)
                if not str_list(f.get("steps"), empty=False):
                    errs.append("%s.steps: a non-empty list of steps" % pf)

    deploy = doc.get("deploy", {})
    if not isinstance(deploy, dict):
        errs.append("deploy: a map of target to target settings")
        deploy = {}
    for tn, t in deploy.items():
        p = "deploy.%s" % key(tn)
        if not isinstance(t, dict) or not is_str(t.get("recipe")):
            errs.append("%s.recipe: required" % p)
            continue
        unknown(t, {"recipe", "with", "environments"}, p, errs)
        if "with" in t and not isinstance(t["with"], dict):
            errs.append("%s.with: a map" % p)
        envs = t.get("environments")
        if not isinstance(envs, dict) or not envs:
            errs.append("%s.environments: required, at least one of preview, staging, production (testflight and "
                        "app-store for a store recipe)" % p)
            continue
        # The manifest decides which environments the target may have: a store recipe's (store: true) are testflight
        # and app-store only; every other recipe's are the plain three. A manifest that cannot be read leaves the
        # plain three as they were before store targets existed, and refuses the store ones.
        manifest = recipe_manifest(target, t["recipe"])
        store = manifest_store(manifest)
        # Judged against the manifest only when it can be read: a recipe that is not installed leaves `with` and the
        # plain environments as they were before these checks (the store ones are refused above all the same).
        judged = isinstance(manifest, dict) and store in (True, False)
        if judged:
            if manifest.get("recipe") != t["recipe"]:
                errs.append("%s.recipe: its manifest's recipe is %s, not its folder name (deploy contract, \"How a "
                            "recipe declares itself\")" % (p, shown(manifest.get("recipe"))))
            if not is_int(manifest.get("contract")) or manifest["contract"] != DEPLOY_CONTRACT:
                errs.append("%s.recipe: its manifest meets deploy contract %s, and this core judges contract %d"
                            % (p, shown(manifest.get("contract")), DEPLOY_CONTRACT))
            if isinstance(t.get("with", {}), dict):
                errs.extend(with_errors(manifest, t.get("with", {}), p))
        for env_name, e in envs.items():
            pe = "%s.environments.%s" % (p, key(env_name))
            if env_name in STORE_ENVS:
                if store is not True:
                    errs.append("%s: testflight and app-store are a store recipe's environments (deploy contract S1), "
                                "and recipe %s %s" % (pe, shown(t["recipe"]), "has no store: true in its manifest"
                                                      if store is False else "cannot be judged: %s" % store))
            elif env_name in PLAIN_ENVS:
                if store is True:
                    errs.append("%s: a store target's environments are testflight and app-store, never preview, "
                                "staging or production (deploy contract S1)" % pe)
            else:
                errs.append("%s: environments are preview, staging or production, or testflight and app-store for a "
                            "store recipe" % pe)
            e = {} if e is None else e
            if not isinstance(e, dict):
                errs.append("%s: a map with when, approve, url" % pe)
                continue
            unknown(e, {"when", "approve", "url"}, pe, errs)
            w = e.get("when", "manual")
            if not (w in ("manual", "merge", "nightly") or (is_str(w) and re.fullmatch(r"pr-label:[A-Za-z0-9][A-Za-z0-9:_.-]*", w))):
                errs.append("%s.when: manual, merge, nightly or pr-label:<label>" % pe)
            if w == "nightly" and not nightly:
                errs.append("%s.when: nightly needs a non-empty ci.nightly" % pe)
            if env_name == "testflight" and is_str(w) and w.startswith("pr-label:"):
                errs.append("%s.when: testflight takes manual, merge or nightly, never a pull request's label (deploy "
                            "contract S1)" % pe)
            if env_name == "app-store" and w != "manual":
                errs.append("%s.when: manual only for app-store (deploy contract S1)" % pe)
            if judged and is_str(w) and env_name in (STORE_ENVS if store else PLAIN_ENVS):
                errs.extend(manifest_env_errors(manifest, env_name, e, w, pe, store))
            if env_name == "app-store" and e.get("approve", "first") != "always":
                errs.append("%s.approve: always for app-store, so every submission waits for a person (deploy "
                            "contract S1 and S7); first and every other value are refused" % pe)
            elif e.get("approve", "first") not in ("first", "always"):
                errs.append("%s.approve: first or always" % pe)
            if env_name in STORE_ENVS and "url" in e:
                errs.append("%s.url: a store environment has no url (deploy contract S1)" % pe)
            elif "url" in e and not (is_str(e["url"]) and re.match(r"https?://", e["url"])):
                errs.append("%s.url: an http(s) URL" % pe)
        if store is True and "app-store" in envs and "testflight" not in envs:
            errs.append("%s.environments: a target with app-store also has testflight, where its builds are uploaded "
                        "(deploy contract S1)" % p)

    if errs:
        result(name, "fail", "%d problem(s): %s" % (len(errs), errs[0]),
               "fix each line below in a PR (changing factory.yaml is a human gate); every key is in the factory "
               "repo's docs/factory-yaml.md")
        for e in errs:
            detail(name, e)
        for w in warns:
            detail(name, "warning: " + w)
    elif warns:
        result(name, "warn", warns[0] if len(warns) == 1 else "%d warnings: %s" % (len(warns), warns[0]),
               "every key is in the factory repo's docs/factory-yaml.md")
        for w in (warns if len(warns) > 1 else []):
            detail(name, w)
    else:
        result(name, "ok", "valid: core %s, %s mode, %d role(s), %d check(s)" % (doc["factory"], mode, len(roles), len(checks)))
    for n in notes:
        detail(name, n)
    return doc


# --- xcode: the pinned Xcode and the simulator runtimes the project names ----------------------------------------------
# The project pins its Xcode in `.xcode-version` at the repo root (one version, such as 16.4: the file the CI's macOS
# checks read too) and names its simulator devices in AGENTS.md > Stack, on the ui pack's line
# `- Simulator devices for ui: <device type> (<runtime>); ...`, such as a phone model with "(iOS 18.3)". Neither: n/a.
# The pin grammar, the same in the CI step "Select the pinned Xcode": one to three numeric components, only spaces,
# tabs and line ends around it (a value over two lines is refused).
XCODE_VERSION = re.compile(r"[0-9]+(\.[0-9]+){0,2}")
SIM_LINE = re.compile(r"-[ \t]+Simulator devices for ui:[ \t]*(.*)")
XCODE_APPS = "/Applications"    # FACTORY_XCODE_APPS overrides it, for Xcodes kept elsewhere (and for the tests)


def run_tool(argv, timeout=60):
    """stdout of a developer tool, or None when it is missing, fails or hangs. Its stderr is never shown."""
    try:
        p = subprocess.run(argv, stdin=subprocess.DEVNULL, stdout=subprocess.PIPE, stderr=subprocess.DEVNULL,
                           timeout=timeout, check=False)
    except (OSError, subprocess.SubprocessError):
        return None
    return p.stdout.decode("utf-8", "replace") if p.returncode == 0 else None


def version_matches(pinned, found):
    """16.4 matches 16.4 and 16.4.1, never 16.40; 16 matches every 16.x."""
    return found == pinned or found.startswith(pinned + ".")


def installed_xcodes():
    """(version, app path) for every Xcode*.app in the Xcode folder, read from its version.plist."""
    root = os.environ.get("FACTORY_XCODE_APPS") or XCODE_APPS
    out = []
    try:
        names = sorted(os.listdir(root))
    except OSError:
        return out
    for n in names:
        if not (n.startswith("Xcode") and n.endswith(".app")):
            continue
        try:
            with open(os.path.join(root, n, "Contents", "version.plist"), "rb") as f:
                v = plistlib.load(f).get("CFBundleShortVersionString")
        except (OSError, plistlib.InvalidFileException, ValueError, AttributeError):
            continue
        if isinstance(v, str):
            out.append((v, os.path.join(root, n)))
    return out


def agents_lines(path):
    """The lines of an AGENTS.md, [] when it is missing or unreadable."""
    try:
        with open(path, encoding="utf-8") as f:
            return f.read().splitlines()
    except (OSError, UnicodeDecodeError):
        return []


def simulator_entry(entry):
    """The (device type, runtime) of one `<device type> (<runtime>)` entry, or None when it cannot be read. The rule is
    the same as split_entry's in the ui pack's simulator-session.sh, and the factory-doctor tests run one list of
    entries through both. The runtime is the last parenthesised group, which ends the entry; the rest is the device
    type, brackets in its name included. Spaces and tabs around either are dropped. Refused: no group at the end, an
    empty device type or runtime, a bracket inside the runtime, and a device type whose brackets do not pair up."""
    head, opened, last = entry.strip(" \t").rpartition("(")
    if not opened or not last.endswith(")"):
        return None
    dev, rt = head.strip(" \t"), last[:-1].strip(" \t")
    if not dev or not rt or ")" in rt:
        return None
    depth = 0
    for c in dev:
        depth += (c == "(") - (c == ")")
        if depth < 0:
            return None
    return (dev, rt) if depth == 0 else None


def simulator_devices_in(path):
    """The (device type, runtime) pairs of the AGENTS.md line, [] without it, or None when the line cannot be read."""
    found = []
    for line in agents_lines(path):
        m = SIM_LINE.fullmatch(line.strip())
        if not m:
            continue
        for item in m.group(1).split(";"):
            pair = simulator_entry(item)
            if pair is None:
                return None
            found.append(pair)
    return found


def simulator_devices(target):
    return simulator_devices_in(os.path.join(target, "AGENTS.md"))


def simulator_builds_in(path):
    """The value of every `- Simulator build for ui:` line, one pair of backticks around the whole value removed."""
    out = []
    for line in agents_lines(path):
        m = SIM_BUILD_LINE.fullmatch(line.strip())
        if m:
            v = m.group(1).strip()
            if len(v) >= 2 and v[0] == "`" and v[-1] == "`" and v.count("`") == 2:
                v = v[1:-1].strip()
            out.append(v)
    return out


# --- the simulator build line, as the validator may run it -----------------------------------------------------------
# The validator runs the project's `Simulator build for ui:` line only when it can tell, from the line alone, that
# xcodebuild keeps what it writes inside the worktree: it never reads the project's code. So the line is not read as
# shell at all. It is accepted only in one of two exact forms, and everything else is refused:
#
#     xcodebuild <argument>...
#     xcodebuild <argument>... && echo <path of the built .app>
#
# The second form exists because the ui pack's helper takes the .app path from the build's last line of output. The
# echo takes exactly one word: a relative path ending in .app that resolves inside the -derivedDataPath folder.
# No other command, no cd, no leading NAME=value assignment, and no other operator (| || ; & ( ) < > and the rest).
# None of $ ` \ # { } ! ~ * ? [ and no line break anywhere; quotes close, and hold none of ; & | < > ( ).
#
# The xcodebuild arguments, each from the tables below and nothing else:
#   actions      build, clean
#   flags        XCB_FLAGS: output and package-resolution switches that write nowhere new
#   options      XCB_OPTIONS: option -> what its value must be ("inside": a path that resolves, symlinks followed,
#                strictly inside the worktree; "name": a scheme, target or configuration name with no / ; "word": a
#                plain identifier; "number"; "destination": a destination spec, no absolute path and no ..)
#   settings     XCB_SETTINGS: NAME=value build settings, each with the values it may take. A path-valued setting
#                (XCB_PATH_SETTINGS: CONFIGURATION_BUILD_DIR, SYMROOT, OBJROOT, DSTROOT and the rest) is refused,
#                since Xcode resolves it against the project folder; -derivedDataPath already keeps the outputs in.
# -derivedDataPath is required, once. -xcconfig is refused: a file the reader does not see could set any setting.
# What xcodebuild then runs from the project itself (a build phase script, the project's own settings) is code of the
# head, like its serve command; this reader only keeps what the line itself asks for inside the worktree.
SIM_BUILD_LINE = re.compile(r"-[ \t]+Simulator build for ui:[ \t]*(.*)")
SIM_BUILD_REFUSED = "$`\\#{}!~*?[\n\r"
SIM_BUILD_PUNCT = "();<>|&"
YES_NO = re.compile(r"YES|NO")
XCB_FLAGS = {
    "-quiet": "prints less",
    "-hideShellScriptEnvironment": "prints less",
    "-showBuildTimingSummary": "prints timings",
    "-parallelizeTargets": "builds targets in parallel",
    "-alltargets": "builds every target",
    "-skipPackageUpdates": "uses the packages already resolved",
    "-disableAutomaticPackageResolution": "uses the packages already resolved",
    "-onlyUsePackageVersionsFromResolvedFile": "uses the versions in Package.resolved",
    "-skipPackagePluginValidation": "runs the project's package plugins without a prompt (head code)",
    "-skipMacroValidation": "runs the project's macros without a prompt (head code)",
}
XCB_OPTIONS = {
    "-project": "inside", "-workspace": "inside",
    "-scheme": "name", "-target": "name", "-configuration": "name",
    "-sdk": "word", "-arch": "word",
    "-destination": "destination",
    "-jobs": "number", "-destination-timeout": "number",
    "-derivedDataPath": "inside", "-clonedSourcePackagesDirPath": "inside", "-packageCachePath": "inside",
    "-resultBundlePath": "inside",
}
XCB_SETTINGS = {
    "CODE_SIGNING_ALLOWED": YES_NO, "CODE_SIGNING_REQUIRED": YES_NO, "CODE_SIGN_IDENTITY": re.compile(r"-?"),
    "ONLY_ACTIVE_ARCH": YES_NO, "ENABLE_TESTABILITY": YES_NO, "COMPILER_INDEX_STORE_ENABLE": YES_NO,
    "SWIFT_TREAT_WARNINGS_AS_ERRORS": YES_NO, "GCC_TREAT_WARNINGS_AS_ERRORS": YES_NO,
    "DEBUG_INFORMATION_FORMAT": re.compile(r"dwarf|dwarf-with-dsym"),
    "ARCHS": re.compile(r"[A-Za-z0-9_]+( [A-Za-z0-9_]+)*"),
}
XCB_PATH_SETTINGS = ("CONFIGURATION_BUILD_DIR", "SYMROOT", "OBJROOT", "DSTROOT", "SHARED_PRECOMPS_DIR",
                     "MODULE_CACHE_DIR", "PROJECT_TEMP_DIR", "TARGET_TEMP_DIR", "TEMP_DIR", "BUILD_DIR", "BUILD_ROOT",
                     "CACHE_ROOT", "INSTALL_PATH", "DERIVED_DATA_DIR", "DERIVED_FILE_DIR", "CONFIGURATION_TEMP_DIR",
                     "PRODUCT_TEMP_DIR", "LOCROOT", "SRCROOT", "PROJECT_DIR", "HOME", "TMPDIR")
SIM_NAME = re.compile(r"[^/]+")
SIM_WORD = re.compile(r"[A-Za-z0-9_.]+")
SIM_NUMBER = re.compile(r"[1-9][0-9]{0,5}")
SIM_SETTING = re.compile(r"([A-Za-z_][A-Za-z0-9_]*)=(.*)", re.S)


def inside(path, root, strictly):
    try:
        common = os.path.commonpath([path, root])
    except ValueError:
        return False
    return common == root and (path != root or not strictly)


def path_refusal(word):
    for part in re.split(r"[=,:]", word):
        if part.startswith("/"):
            return "%s names an absolute path" % shown(word)
        if ".." in part.split("/"):
            return "%s climbs out with .." % shown(word)
    return None


def xcodebuild_refusal(args, root):
    """(None, the -derivedDataPath folder resolved) when the arguments are all in the tables above, else (why, None)."""
    derived, i = [], 0
    while i < len(args):
        a = args[i]
        if a in XCB_OPTIONS:
            if i + 1 >= len(args):
                return "xcodebuild %s has no value" % a, None
            v, kind = args[i + 1], XCB_OPTIONS[a]
            if kind in ("name", "word", "destination") and v.startswith("-"):
                return ("xcodebuild %s %s starts with -, which xcodebuild could read as another option"
                        % (a, shown(v))), None
            why = path_refusal(v)
            if why:
                return why, None
            if kind == "inside":
                p = os.path.realpath(os.path.join(root, v))
                if not v or not inside(p, root, True):
                    return "xcodebuild %s %s is not a path inside the worktree" % (a, shown(v)), None
                if a == "-derivedDataPath":
                    derived.append(p)
            elif kind == "name" and not SIM_NAME.fullmatch(v):
                return "xcodebuild %s %s is not a plain name" % (a, shown(v)), None
            elif kind == "word" and not SIM_WORD.fullmatch(v):
                return "xcodebuild %s %s is not a plain word" % (a, shown(v)), None
            elif kind == "number" and not SIM_NUMBER.fullmatch(v):
                return "xcodebuild %s %s is not a number" % (a, shown(v)), None
            i += 2
            continue
        m = SIM_SETTING.fullmatch(a)
        if m:
            name, value = m.group(1), m.group(2)
            if name in XCB_PATH_SETTINGS:
                return ("the build setting %s names a folder; the validator refuses path settings (-derivedDataPath "
                        "keeps the outputs inside the worktree)" % name), None
            if name not in XCB_SETTINGS:
                return "the build setting %s is not one the validator knows" % name, None
            if not XCB_SETTINGS[name].fullmatch(value):
                return "the build setting %s=%s takes another value" % (name, shown(value, quote=False)), None
        elif a not in XCB_FLAGS and a not in ("build", "clean"):
            return ("xcodebuild %s is outside what the validator reads (the actions build and clean, and the options "
                    "and build settings in the doctor's tables)" % shown(a)), None
        i += 1
    if len(derived) != 1:
        return ("an xcodebuild needs exactly one -derivedDataPath <a folder inside the worktree>; without it, it writes "
                "to the shared derived-data folder"), None
    return None, derived[0]


def simulator_build_refusal(line, worktree):
    """None when the build line has one of the two forms above (the worktree as where it runs), else why not."""
    if not line.strip():
        return "it is empty"
    bad = sorted({c for c in line if c in SIM_BUILD_REFUSED})
    if bad:
        return "it holds %s, which the validator does not read" % " ".join(repr(c) for c in bad)
    quote = None
    for c in line:
        if quote:
            if c == quote:
                quote = None
            elif c in SIM_BUILD_PUNCT:
                return "it quotes %r, which the validator does not read" % c
        elif c in "'\"":
            quote = c
    if quote:
        return "a quote does not close"
    try:
        lex = shlex.shlex(line, posix=True, punctuation_chars=SIM_BUILD_PUNCT)
        lex.whitespace_split = True
        lex.commenters = ""
        tokens = list(lex)
    except ValueError:
        return "it cannot be read as shell words"
    ops = [i for i, t in enumerate(tokens) if t and all(c in SIM_BUILD_PUNCT for c in t)]
    for i in ops:
        if tokens[i] != "&&":
            return ("it uses %r; the line is one xcodebuild, optionally followed by && echo <the .app path>"
                    % tokens[i])
    if len(ops) > 1:
        return "it chains more than two commands; the line is one xcodebuild, optionally followed by && echo <the .app path>"
    build, tail = (tokens, None) if not ops else (tokens[:ops[0]], tokens[ops[0] + 1:])
    if not build or build[0] != "xcodebuild":
        first = build[0] if build else "nothing"
        if SIM_SETTING.fullmatch(first):
            return "it starts with the assignment %s; the line starts with xcodebuild" % shown(first)
        return "it runs %s first; the line starts with xcodebuild" % shown(first)
    root = os.path.realpath(worktree)
    why, derived = xcodebuild_refusal(build[1:], root)
    if why:
        return why
    if tail is not None:
        if len(tail) != 2 or tail[0] != "echo":
            return "after && the line only runs echo <the .app path>, one word"
        app = tail[1]
        if path_refusal(app) or not app.endswith(".app") \
                or not inside(os.path.realpath(os.path.join(root, app)), derived, True):
            return "echo %s is not a .app path inside the -derivedDataPath folder" % shown(app)
    return None


def xcode_pin_state(pinned):
    """(problems, notes, developer folder of the pinned Xcode when it is installed but not selected, else None)."""
    problems, notes, developer = [], [], None
    selected = run_tool(["xcodebuild", "-version"])
    sel = re.match(r"Xcode ([0-9][0-9.]*)", selected or "")
    if sel and version_matches(pinned, sel.group(1)):
        notes.append("Xcode %s selected" % sel.group(1))
        return problems, notes, developer
    apps = installed_xcodes()
    match = [p for v, p in apps if version_matches(pinned, v)]
    if match:
        notes.append("Xcode %s installed at %s but not selected (selected: %s)"
                     % (pinned, match[0], sel.group(1) if sel else "none"))
        developer = os.path.join(match[0], "Contents", "Developer")
    else:
        problems.append("the pinned Xcode %s is not installed (selected: %s; found: %s)"
                        % (pinned, sel.group(1) if sel else "none",
                           ", ".join(v for v, _ in apps) or "no other Xcode"))
    return problems, notes, developer


def device_types(listed):
    """The (identifier, name) pairs of a `simctl list devicetypes --json` answer, or None when it cannot be read: not
    JSON, no "devicetypes" list, or an entry without a string identifier and name."""
    try:
        types = json.loads(listed)["devicetypes"] if listed is not None else None
    except (ValueError, KeyError, TypeError):
        return None
    if not isinstance(types, list) or not types:
        return None
    out = []
    for t in types:
        if not (isinstance(t, dict) and isinstance(t.get("identifier"), str) and isinstance(t.get("name"), str)):
            return None
        out.append((t["identifier"], t["name"]))
    return out


def pick_runtime(runtimes, rt, dev, load_types):
    """The runtime for one '<device type> (<runtime>)' entry, by the same rule as the ui pack's simulator-session.sh
    (its runtime_id; the factory-doctor tests run one fixture matrix through both and compare). Apple ships
    device-specific runtimes under the same name as the general one ("iOS 27.2" twice), so a name alone is not enough:
    among the available runtimes named rt (or "<platform> <version>"), the first whose supportedDeviceTypes holds the
    device type, matched by identifier (dev is the identifier, or a name mapped to it through load_types(), the
    (identifier, name) pairs of `simctl list devicetypes`, None when unreadable). When none does, a runtime of that
    name whose support cannot be read (no supportedDeviceTypes, or not a list of entries with an identifier) is named,
    never guessed. Only when no runtime of that name has supportedDeviceTypes at all (an older simctl) is the first one
    taken, with the device type as written. Returns ("ok", runtime id, device type for simctl create), ("legacy",
    runtime id, dev) or ("no", why)."""
    hits = [r for r in runtimes if isinstance(r, dict) and r.get("isAvailable") is True
            and rt in (r.get("name"), "%s %s" % (r.get("platform", ""), r.get("version", "")))]
    if not hits:
        return "no", "the simulator runtime %s is not installed (needed for %s)" % (rt, dev)
    if not any("supportedDeviceTypes" in r for r in hits):
        rid = hits[0].get("identifier")
        if not isinstance(rid, str) or not rid:
            return "no", "the simulator runtime %s has no identifier" % rt
        return "legacy", rid, dev
    dtypes = load_types()
    if not dtypes:
        return "no", "cannot read the simulator device types (xcrun simctl list devicetypes), needed for %s" % dev
    ids = sorted({i for i, n in dtypes if dev in (i, n)})
    if not ids:
        return "no", "the device type %s is not on this machine (xcrun simctl list devicetypes)" % dev
    if len(ids) > 1:
        return "no", "the device type %s names more than one device type: %s" % (dev, ", ".join(ids))
    unread = []
    for r in hits:
        supported, rid = r.get("supportedDeviceTypes"), r.get("identifier")
        if not (isinstance(rid, str) and rid and isinstance(supported, list)
                and all(isinstance(t, dict) and isinstance(t.get("identifier"), str) for t in supported)):
            unread.append(rid if isinstance(rid, str) and rid else "no identifier")
            continue
        if ids[0] in {t["identifier"] for t in supported}:
            return "ok", rid, ids[0]
    if unread:
        return "no", ("cannot read which device types the simulator runtime %s (%s) supports, and no other runtime of "
                      "that name supports %s" % (rt, ", ".join(unread), dev))
    return "no", "no installed %s supports %s" % (rt, dev)


def runtime_state(devices):
    """(problems, notes) for the simulator runtimes and device types the devices need."""
    problems, notes = [], []
    listed = run_tool(["xcrun", "simctl", "list", "runtimes", "--json"])
    try:
        runtimes = json.loads(listed)["runtimes"] if listed is not None else None
    except (ValueError, KeyError, TypeError):
        runtimes = None
    if not isinstance(runtimes, list):
        problems.append("cannot list the simulator runtimes (xcrun simctl), so none of %s was checked"
                        % ", ".join(sorted({r for _, r in devices})))
        return problems, notes
    loaded = []

    def load_types():  # the device type list, asked of simctl once, and only when an entry needs it
        if not loaded:
            loaded.append(device_types(run_tool(["xcrun", "simctl", "list", "devicetypes", "--json"])))
        return loaded[0]

    for dev, rt in devices:
        picked = pick_runtime(runtimes, rt, dev, load_types)
        if picked[0] == "no":
            problems.append(picked[1])
        elif picked[0] == "legacy":
            # An older simctl cannot say which device types a runtime supports: the doctor's earlier answer.
            problems.append("the simulator runtime %s has no device type %s" % (rt, dev))
    if not problems:
        notes.append("simulator runtimes there: %s" % ", ".join(sorted({r for _, r in devices})))
    return problems, notes


def read_pin(worktree):
    """The .xcode-version value: None without the file, "" when it holds no one version."""
    pin_path = os.path.join(worktree, ".xcode-version")
    if not os.path.isfile(pin_path):
        return None
    try:
        with open(pin_path, encoding="utf-8") as f:
            pinned = f.read().strip(" \t\r\n")
    except (OSError, UnicodeDecodeError):
        return ""
    return pinned if XCODE_VERSION.fullmatch(pinned) else ""


def build_line_state(path, worktree):
    """(the build line or None, why the validator would not run it or None)."""
    builds = simulator_builds_in(path)
    if not builds:
        return None, None
    if len(builds) > 1:
        return None, "there is more than one Simulator build for ui line"
    return builds[0], simulator_build_refusal(builds[0], worktree)


def check_xcode(target):
    name = "xcode"
    pinned = read_pin(target)
    if pinned == "":
        result(name, "fail", ".xcode-version does not hold one Xcode version (such as 16.4)",
               "write the one Xcode version the project builds with into .xcode-version (a PR)")
        return
    devices = simulator_devices(target)
    if devices is None:
        result(name, "fail", "the AGENTS.md line \"Simulator devices for ui\" cannot be read",
               "write it as \"- Simulator devices for ui: <device type> (<runtime>); <device type> (<runtime>)\"")
        return
    if pinned is None and not devices:
        result(name, "n/a", "the project pins no Xcode (.xcode-version) and names no simulator devices")
        return

    problems, notes = [], []
    if pinned is not None:
        p, n, _ = xcode_pin_state(pinned)
        problems += p
        notes += n
    validator = None
    if devices:
        p, n = runtime_state(devices)
        problems += p
        notes += n
        build, refusal = build_line_state(os.path.join(target, "AGENTS.md"), target)
        if build is None and refusal is None:
            notes.append("no \"Simulator build for ui\" line, so the reviewer and the validator leave simulator "
                         "screens unchecked")
        elif refusal:
            validator = "the validator leaves simulator assertions unchecked: the Simulator build for ui line: %s" % refusal
    if problems:
        result(name, "fail", problems[0] if len(problems) == 1 else "%d problem(s): %s" % (len(problems), problems[0]),
               "a person installs the missing Xcode or simulator runtime once for the machine (Xcode > Settings > "
               "Components); agents never install it")
        for p in problems[1:] + notes + ([validator] if validator else []):
            detail(name, p)
    elif any("not selected" in n for n in notes):
        unselected = [n for n in notes if "not selected" in n]
        result(name, "warn", unselected[0],
               "run the project's Apple builds with DEVELOPER_DIR=<that app>/Contents/Developer, as CI does, or "
               "select it with xcode-select (a person, once)")
        for n in notes + ([validator] if validator else []):
            if n not in unselected:
                detail(name, n)
    elif validator:
        result(name, "warn", validator,
               "keep the line to what the validator reads (the core's validator file, Simulator assertions): "
               "one xcodebuild with -derivedDataPath <a folder inside the repo> and only the options and settings it "
               "knows, optionally followed by && echo <the .app path>")
        for n in notes:
            detail(name, n)
    else:
        result(name, "ok", "; ".join(n for n in notes if not n.startswith("no \"Simulator build")))
        for n in notes:
            if n.startswith("no \"Simulator build"):
                detail(name, n)


# --- the validator's simulator surface: what it asks the doctor before and after a session ---------------------------
# `simulator-preflight` says whether this machine and the project's lines let the validator run a simulator session:
# the devices from one AGENTS.md (the base branch's), the build line from another (the head's), the Xcode pin from the
# worktree. Exit 0: ready; it prints "device<TAB><entry>" per device, "build<TAB><line>", and
# "developer_dir<TAB><folder>" when the pinned Xcode is installed but not selected. Exit 3: the machine lacks
# something (an Xcode, a runtime, a device type), "reason<TAB><text>" per problem, for the lead. Exit 4: the project's
# lines do not allow a session (no devices or build line, a line that cannot be read, a build line outside the subset),
# "reason<TAB><text>". It only reads files and runs xcodebuild -version and xcrun simctl list.
# `simulator-devices` prints one canonical record per device in the machine's default device set (the person's own):
# its udid, runtime, name, state, device type and availability, sorted (exit 0). It exits 3 when simctl cannot list
# them or its answer has any other shape than the expected one (device_records). The validator compares the output
# before and after its sessions, so a new, removed, renamed or started device shows as a difference.


def emit(lines):
    """One line per entry; the fields of a line, separated by a tab, each cleaned of control characters."""
    sys.stdout.write("".join("\t".join(redact(clean(f)) for f in x.split("\t", 1)) + "\n" for x in lines))


def simulator_preflight(devices_from, build_from, worktree):
    devices = simulator_devices_in(devices_from)
    if devices is None:
        emit(["reason\tthe AGENTS.md line \"Simulator devices for ui\" cannot be read"])
        return 4
    if not devices:
        emit(["reason\tthe project names no simulator devices (no \"Simulator devices for ui\" line)"])
        return 4
    build, refusal = build_line_state(build_from, worktree)
    if build is None and refusal is None:
        emit(["reason\tthe project has no \"Simulator build for ui\" line"])
        return 4
    if refusal:
        emit(["reason\tunsafe to run: the Simulator build for ui line: %s" % refusal])
        return 4
    pinned = read_pin(worktree)
    if pinned == "":
        emit(["reason\t.xcode-version does not hold one Xcode version"])
        return 4
    developer = None
    if pinned is not None:
        problems, _, developer = xcode_pin_state(pinned)
    elif re.match(r"Xcode [0-9]", run_tool(["xcodebuild", "-version"]) or ""):
        problems = []
    else:
        problems = ["no Xcode is selected on this machine (xcodebuild -version gave no version)"]
    p, _ = runtime_state(devices)
    problems += p
    if problems:
        emit(["reason\t%s" % x for x in problems])
        return 3
    emit(["device\t%s (%s)" % d for d in devices] + ["build\t%s" % build]
         + (["developer_dir\t%s" % developer] if developer else []))
    return 0


SIM_UDID = re.compile(r"[0-9A-Fa-f]{8}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{12}")
SIM_DEVICE_FIELDS = (("name", str), ("state", str), ("deviceTypeIdentifier", str), ("isAvailable", bool))
# Optional: absent is allowed (a device never booted has none), another type is refused. The last boot time is in the
# record so that a device booted and shut down again between the two lists still shows as a difference.
SIM_DEVICE_OPTIONAL = (("lastBootedAt", str),)


class DuplicateKey(Exception):
    pass


def no_duplicate_keys(pairs):
    """An object_pairs_hook for json.loads: json keeps the last of two equal keys, which would hide what the first
    held, so a key seen twice in one object is refused."""
    doc = {}
    for k, v in pairs:
        if k in doc:
            raise DuplicateKey(k)
        doc[k] = v
    return doc


def device_records(answer):
    """The canonical records of a `simctl list devices --json` answer, sorted, or (None, why) when its shape is not
    exactly the expected one: an object whose only key is "devices", an object of runtime id -> list, each entry an
    object with a UUID "udid", the fields of SIM_DEVICE_FIELDS with their types, and those of SIM_DEVICE_OPTIONAL
    with their types or absent (null in the record). Other fields of an entry are left out (simctl adds fields across
    versions, and some, such as the data folder, are not the device's identity or state). A UDID seen twice, or a key
    seen twice in one object, is refused."""
    try:
        doc = json.loads(answer, object_pairs_hook=no_duplicate_keys)
    except DuplicateKey as e:
        return None, "the key %s appears twice in one object" % shown(str(e))
    except ValueError:
        return None, "not JSON"
    if not isinstance(doc, dict) or list(doc) != ["devices"] or not isinstance(doc["devices"], dict):
        return None, "not an object whose only key is devices"
    records, seen = [], set()
    for runtime, group in doc["devices"].items():
        if not isinstance(group, list):
            return None, "the devices of %s are not a list" % shown(runtime)
        for d in group:
            if not isinstance(d, dict):
                return None, "an entry of %s is not an object" % shown(runtime)
            udid = d.get("udid")
            if not isinstance(udid, str) or not SIM_UDID.fullmatch(udid):
                return None, "an entry of %s has no valid udid" % shown(runtime)
            if udid.upper() in seen:
                return None, "the udid %s appears twice" % udid
            seen.add(udid.upper())
            rec = [udid.upper(), runtime]
            for field, kind in SIM_DEVICE_FIELDS:
                if not isinstance(d.get(field), kind):
                    return None, "the device %s has no %s" % (udid, field)
                rec.append(d[field])
            for field, kind in SIM_DEVICE_OPTIONAL:
                if field in d and not isinstance(d[field], kind):
                    return None, "the device %s has a %s of the wrong type" % (udid, field)
                rec.append(d.get(field))
            records.append(rec)
    return sorted(records), None


def simulator_default_devices():
    listed = run_tool(["xcrun", "simctl", "list", "devices", "--json"])
    if listed is None:
        emit(["reason\tcannot list the machine's simulator devices (xcrun simctl list devices)"])
        return 3
    records, why = device_records(listed)
    if records is None:
        emit(["reason\tsimctl's list of the machine's simulator devices has an unexpected shape: %s" % why])
        return 3
    # One JSON array per device: udid, runtime, name, state, device type, available, last boot. ASCII only, so no control
    # character or tab reaches the output, and two different devices never print the same line.
    emit([json.dumps(r, ensure_ascii=True) for r in records])
    return 0


SHELL_WORDS = {"(", ")", "{", "}", "!", "if", "for", "while", "until", "case", "cd", "export", ".", "source", "exec",
               "eval", "set", "command", "env", "time", "nice", "nohup", "test", "[", "true", "false", "builtin"}
SHELLS = {"sh", "bash", "dash", "zsh", "ksh"}


def check_verify(target, doc):
    name = "verify"
    if doc is None:
        result(name, "warn", "not checked: factory.yaml could not be read", "fix factory.yaml first")
        return
    commands = doc.get("commands") if isinstance(doc.get("commands"), dict) else {}
    cmd = commands.get("verify")
    if not is_str(cmd):
        result(name, "fail", "commands.verify is not set", "set commands.verify in factory.yaml: the one command every "
               "change must pass")
        return
    try:
        words = shlex.split(cmd, comments=True, posix=True)
    except ValueError as e:
        result(name, "fail", "commands.verify is not a valid shell line (%s)" % e, "fix the quoting in commands.verify")
        return
    while words and re.fullmatch(r"[A-Za-z_][A-Za-z0-9_]*=.*", words[0]):
        words.pop(0)
    if not words:
        result(name, "fail", "commands.verify runs no program", "make commands.verify run the project's checks")
        return
    exe = words[0]
    if exe in SHELL_WORDS or re.search(r"[$`*?(){};&|<>]", exe):
        result(name, "warn", "cannot tell which program commands.verify runs (it starts with %s)" % shown(exe),
               "start commands.verify with the program it runs, or a script that runs the rest")
        return
    setup = is_str(commands.get("setup"))

    def missing(what):
        if setup:
            result(name, "warn", "%s is not there yet" % shown(what, quote=False),
                   "run commands.setup first (it should create it); if it does not, fix commands.verify")
        else:
            result(name, "fail", "%s does not exist" % shown(what, quote=False), "fix commands.verify, or add a commands.setup that creates it")

    if "/" in exe:
        path = exe if os.path.isabs(exe) else os.path.join(target, exe)
        if not os.path.isfile(path):
            missing(exe)
            return
        if not os.access(path, os.X_OK):
            result(name, "fail", "%s is not executable" % shown(exe, quote=False), "chmod +x it, or run it through its interpreter")
            return
        found = exe
    else:
        found = shutil.which(exe)
        if not found:
            result(name, "fail", "%s is not on PATH" % shown(exe, quote=False), "install %s, or fix commands.verify" % shown(exe, quote=False))
            return
    if os.path.basename(exe) in SHELLS and len(words) > 1 and not words[1].startswith("-") and "/" in words[1]:
        script = words[1] if os.path.isabs(words[1]) else os.path.join(target, words[1])
        if not os.path.isfile(script):
            missing(words[1])
            return
    runs = " ".join(words[:2]) if os.path.basename(exe) in SHELLS and len(words) > 1 else exe
    result(name, "ok", "defined; starts %s (not run by the doctor)" % shown(runs, quote=False))


def lock_entries(target):
    path = os.path.join(target, ".factory", "core.lock")
    out = []
    try:
        with open(path, encoding="utf-8") as f:
            for line in f:
                m = re.fullmatch(r"[0-9a-f]{64}  (\S+)\n?", line)
                if m:
                    out.append(m.group(1))
    except (OSError, UnicodeDecodeError):
        return None
    return out


def no_dupes(pairs):
    out = {}
    for k, v in pairs:
        if k in out:
            raise ValueError("the key %s appears twice" % shown(k))
        out[k] = v
    return out


# The hook events of Claude Code settings. An entry under another name runs nothing, so it never counts as wired.
HOOK_EVENTS = {"PreToolUse", "PostToolUse", "PostToolUseFailure", "PermissionRequest", "Notification",
               "UserPromptSubmit", "Stop", "SubagentStart", "SubagentStop", "PreCompact", "SessionStart", "SessionEnd"}


def hook_forms(rel):
    """The exact commands that run a core hook: the forms the core's hook settings write. Nothing else counts, not
    an echo, a comment, a wrapper or extra words, because none of those is known to run the guard."""
    return {'sh "$CLAUDE_PROJECT_DIR"/%s' % rel, '"$CLAUDE_PROJECT_DIR"/%s' % rel}


# The events the core's settings template (core/templates/claude-settings.json) wires each core hook for, and for each
# event the tools its matcher lists (None: the event has no tool matcher, so none is checked). A project is checked
# against this table because the template itself is not installed into a project; the doctor's tests compare the
# table with the template, as sets, so the two cannot drift apart. A hook that is not in the table counts as wired
# under any known event, for any tool.
CORE_HOOK_EVENTS = {".factory/hooks/factory-hook": {
    "PreToolUse": ("Bash", "Edit", "Write", "MultiEdit", "NotebookEdit", "Read", "Grep"),
    "PostToolUse": ("Bash",),
    "Stop": None,
    "SubagentStop": None}}

TOOL_LIST = re.compile(r"[A-Za-z0-9_]+(\|[A-Za-z0-9_]+)*")


def matcher_tools(matcher):
    """What a matcher string selects, read strictly: "all" (absent, empty, `*` or `.*`), the set of tool names of a
    plain `|`-list of names, or None when it is any other regular expression and the doctor cannot tell."""
    if matcher in ("", "*", ".*"):
        return "all"
    if TOOL_LIST.fullmatch(matcher):
        return set(matcher.split("|"))
    return None


def uncovered_tools(matchers, wanted):
    """(missing tools, matchers it cannot read) for the matchers of the groups that run a hook, against the tools the
    template's matcher lists. Several groups together may cover the tools. A matcher that is not a plain list of
    names and not a match-all form never counts as covering anything: when tools are left over, they are missing
    only if every matcher was read; otherwise the doctor cannot tell."""
    covered, unread = set(), []
    for matcher in matchers:
        got = matcher_tools(matcher)
        if got == "all":
            return [], []
        if got is None:
            unread.append(matcher)
        else:
            covered |= got
    left = [t for t in wanted if t not in covered]
    return ([], unread) if left and unread else (left, [])


def wired_commands(settings, notes):
    """The hook entries in parsed settings that Claude Code runs, by event, as (matcher, command) pairs: entries of a
    known event, in the documented shape (a group of matcher and hooks; a hook of type, command and timeout). An
    entry with any other shape or key (such as a "disabled" flag) is not counted, and a note says so."""
    out = {}
    hk = settings.get("hooks")
    if hk is None:
        return out
    if not isinstance(hk, dict):
        notes.append("hooks in .claude/settings.json is not an object; nothing in it counts")
        return out
    for event, groups in hk.items():
        if event not in HOOK_EVENTS:
            notes.append("hooks event %s is not a Claude Code event; its entries do not count" % shown(event))
            continue
        if not isinstance(groups, list):
            notes.append("hooks.%s is not a list; nothing in it counts" % event)
            continue
        for g in groups:
            if not isinstance(g, dict) or set(g) - {"matcher", "hooks"} or not isinstance(g.get("hooks"), list) \
                    or not isinstance(g.get("matcher", ""), str):
                notes.append("hooks.%s has a group that is not {matcher, hooks}; it does not count" % event)
                continue
            for h in g["hooks"]:
                ok = (isinstance(h, dict) and not set(h) - {"type", "command", "timeout"} and h.get("type") == "command"
                      and isinstance(h.get("command"), str)
                      and (is_int(h.get("timeout", 1)) and h.get("timeout", 1) > 0))
                if ok:
                    out.setdefault(event, []).append((g.get("matcher", ""), h["command"]))
                else:
                    notes.append("hooks.%s has an entry that is not {type: command, command, timeout}; it does not "
                                 "count" % event)
    return out

def check_hooks(target):
    name = "hooks"
    entries = lock_entries(target)
    if entries is not None:
        hooks = [p for p in entries if p.startswith(".factory/hooks/") and not p.endswith(".md")]
    else:
        hooks = []
        base = os.path.join(target, ".factory", "hooks")
        for root, _dirs, files in os.walk(base):
            for fn in files:
                rel = os.path.relpath(os.path.join(root, fn), target).replace(os.sep, "/")
                if not rel.endswith(".md"):
                    hooks.append(rel)
    problems, notes, settings = [], [], {}
    for rel in (".claude/settings.json", ".claude/settings.local.json"):
        p = os.path.join(target, rel)
        if not os.path.exists(p):
            continue
        try:
            with open(p, encoding="utf-8") as f:
                data = json.load(f, object_pairs_hook=no_dupes)
        except (OSError, ValueError) as e:
            problems.append("%s is not valid JSON (%s)" % (rel, str(e).split(":")[0]))
            continue
        if not isinstance(data, dict):
            problems.append("%s is not a JSON object" % rel)
            continue
        settings[rel] = data
        if data.get("disableAllHooks") is True:
            problems.append("%s sets disableAllHooks: every hook is off" % rel)
    toml = os.path.join(target, ".codex", "config.toml")
    if os.path.exists(toml):
        try:
            import tomllib  # Python 3.11+
        except ImportError:
            notes.append(".codex/config.toml not parsed: this Python has no tomllib (3.11+)")
        else:
            try:
                with open(toml, "rb") as f:
                    tomllib.load(f)
            except (OSError, ValueError) as e:
                problems.append(".codex/config.toml is not valid TOML (%s)" % str(e).split("(")[0].strip())
    if not hooks:
        if problems:
            result(name, "fail", problems[0], "fix the file so it parses; factory-init merges these files")
        else:
            result(name, "n/a", "not applicable: this core version installs no hooks yet; the settings files that exist parse")
        for p in problems:
            detail(name, p)
        for n in notes:
            detail(name, n)
        return
    main = settings.get(".claude/settings.json")
    if main is None and not any(p.startswith(".claude/settings.json") for p in problems):
        problems.append(".claude/settings.json is missing; the core's hooks are wired there")
    by_event = wired_commands(main or {}, notes)
    commands = {c for pairs in by_event.values() for _m, c in pairs}
    unwired = []   # (hook, event) the template wires and the project does not
    short = []     # (hook, event, tools) wired under a matcher that leaves out tools the template's matcher lists
    unsure = []    # a matcher the doctor cannot read, where tools are left over
    for rel in hooks:
        if not os.path.isfile(os.path.join(target, rel)):
            problems.append("%s is missing" % rel)
        if not hook_forms(rel) & commands:
            problems.append("%s is not wired in .claude/settings.json (no entry runs it in an accepted form)" % rel)
            continue
        base = os.path.basename(rel)
        for event, tools in CORE_HOOK_EVENTS.get(rel, {}).items():
            matchers = [m for m, c in by_event.get(event, []) if c in hook_forms(rel)]
            if not matchers:
                problems.append("%s is not wired for %s in .claude/settings.json" % (base, event))
                unwired.append((base, event))
                continue
            if tools is None:
                continue
            missing, unread = uncovered_tools(matchers, tools)
            if missing:
                problems.append("%s is wired for %s, but its matcher %s leaves out %s, which the core's settings "
                                "template matches" % (base, event, " and ".join(shown(m) for m in matchers),
                                                      ", ".join(missing)))
                short.append((base, event, missing))
            elif unread:
                unsure.append("cannot tell whether the %s matcher %s of %s covers %s: only a plain list of tool names "
                              "(or a match-all form) is read" % (event, " and ".join(shown(m) for m in unread), base,
                                                                 ", ".join(tools)))
    if problems:
        fix = ("apply the settings merge that factory-update left as a proposal in its PR (factory-update never writes "
               ".claude/settings.json), or re-run /factory-init from a source at the repo's core version to merge the "
               "core's hook settings")
        if short:
            fix = "widen the matcher in .claude/settings.json to cover %s; then %s" % (
                ", ".join("%s for %s" % (", ".join(t), e) for _h, e, t in short), fix)
        if unwired:
            fix = "wire %s in .claude/settings.json (the core's settings template does); then %s" % (
                ", ".join("%s for %s" % u for u in unwired), fix)
        result(name, "fail", "%d problem(s): %s" % (len(problems), problems[0]), fix)
    elif unsure:
        result(name, "warn", unsure[0], "write the matcher as the core's settings template does (a plain list of tool "
               "names joined with |), or leave the matcher out")
    else:
        result(name, "ok", "%d core hook(s) present and wired in .claude/settings.json" % len(hooks))
    for p in problems + unsure:
        detail(name, p)
    for n in notes:
        detail(name, n)


MACHINE_LIMITS = {"builders": (1, 6), "reviewers": (1, 4), "heavy": (1, 2), "test_workers": (1, 8)}
# The usage section (allowance pacing): every map is keyed by provider, except weights.effort (by effort) and
# weights.model (by model id). factory-usage validates the merged machine settings with the same function.
USAGE_KEYS = {"reserve_pct", "week_units", "week_reset", "weights"}
RESERVE_PCT = (0, 90)
WEEK_RESET = re.compile(r"(mon|tue|wed|thu|fri|sat|sun) ([01][0-9]|2[0-3]):[0-5][0-9]")
MODEL_ID = re.compile(r"[A-Za-z0-9][A-Za-z0-9._-]*")


def is_positive_number(v):
    return isinstance(v, (int, float)) and not isinstance(v, bool) and v > 0 and v == v and v != float("inf")


def usage_errors(usage, errs, where="usage"):
    """Problems of the machine settings' usage section (a map, or None when absent) appended to errs."""
    if usage is None:
        return
    if not isinstance(usage, dict):
        errs.append("%s: must be a map" % where)
        return
    unknown(usage, USAGE_KEYS, where, errs)

    def entries(k, key_re, what):
        v = usage.get(k)
        if v is None:
            return {}
        if not isinstance(v, dict):
            errs.append("%s.%s: must be a map of %s" % (where, k, what))
            return {}
        out = {}
        for name, x in v.items():
            if not isinstance(name, str) or not key_re.fullmatch(name):
                errs.append("%s.%s: %s is not a %s name" % (where, k, shown(name), what[:-1]))
            else:
                out[name] = x
        return out

    for name, x in entries("reserve_pct", SLUG, "providers").items():
        lo, hi = RESERVE_PCT
        if not is_int(x) or x < lo or x > hi:
            errs.append("%s.reserve_pct.%s: an integer from %d to %d" % (where, name, lo, hi))
    for name, x in entries("week_units", SLUG, "providers").items():
        if not is_positive_number(x):
            errs.append("%s.week_units.%s: a number above 0" % (where, name))
    for name, x in entries("week_reset", SLUG, "providers").items():
        if x is not None and not (isinstance(x, str) and WEEK_RESET.fullmatch(x)):
            errs.append("%s.week_reset.%s: \"<mon|tue|...|sun> HH:MM\" in UTC, or null" % (where, name))
    w = usage.get("weights")
    if w is None:
        return
    if not isinstance(w, dict):
        errs.append("%s.weights: must be a map" % where)
        return
    unknown(w, {"effort", "model"}, where + ".weights", errs)
    for part, key_re, what in (("effort", re.compile("|".join(EFFORT_RANK)), "efforts"), ("model", MODEL_ID, "models")):
        v = w.get(part)
        if v is None:
            continue
        if not isinstance(v, dict):
            errs.append("%s.weights.%s: must be a map of %s" % (where, part, what))
            continue
        for name, x in v.items():
            if not isinstance(name, str) or not key_re.fullmatch(name):
                errs.append("%s.weights.%s: %s is not a known %s name" % (where, part, shown(name), what[:-1]))
            elif not is_positive_number(x):
                errs.append("%s.weights.%s.%s: a number above 0" % (where, part, name))


# The shifts section: time windows in the machine's local time, each "HH:MM-HH:MM" (24-hour; the end may be earlier
# than the start, which crosses midnight). No two windows may share a minute; one that ends where another starts is fine.
SHIFT_KEYS = ("night", "quiet", "busy")
SHIFT_WINDOW = re.compile(r"(([01][0-9]|2[0-3]):([0-5][0-9]))-(([01][0-9]|2[0-3]):([0-5][0-9]))")


def shift_minutes(window):
    """(start, end) of a valid window as minutes after midnight."""
    m = SHIFT_WINDOW.fullmatch(window)
    return int(m.group(2)) * 60 + int(m.group(3)), int(m.group(5)) * 60 + int(m.group(6))


def shift_spans(start, end):
    """The minutes of the day a window covers, as half-open spans; one that crosses midnight is two."""
    return [(start, end)] if start < end else [(start, 1440), (0, end)]


def shifts_errors(shifts, errs, where="shifts"):
    """Problems of the machine settings' shifts section (a map, or None when absent) appended to errs."""
    if shifts is None:
        return
    if not isinstance(shifts, dict):
        errs.append("%s: must be a map of windows (%s)" % (where, ", ".join(SHIFT_KEYS)))
        return
    unknown(shifts, set(SHIFT_KEYS), where, errs)
    good = {}
    for k in SHIFT_KEYS:
        if k not in shifts:
            continue
        v = shifts[k]
        if not (isinstance(v, str) and SHIFT_WINDOW.fullmatch(v)):
            errs.append("%s.%s: \"HH:MM-HH:MM\" in 24-hour local time (00:00 to 23:59; the end may be earlier than the "
                        "start to cross midnight)" % (where, k))
            continue
        start, end = shift_minutes(v)
        if start == end:
            errs.append("%s.%s: an empty window (the start and the end are the same time)" % (where, k))
        else:
            good[k] = shift_spans(start, end)
    names = list(good)
    for i, a in enumerate(names):
        for b in names[i + 1:]:
            if any(s1 < e2 and s2 < e1 for s1, e1 in good[a] for s2, e2 in good[b]):
                errs.append("%s.%s and %s.%s: the windows overlap" % (where, a, where, b))


def machine_doc_errors(doc):
    """The problems of a parsed machine file (a map); factory-usage validates the text it read safely with it."""
    errs = []
    found = []
    walk_secrets(doc, "", found)
    errs += ["%s: looks like a credential (value not shown); no secrets in this file" % p for p in found]
    unknown(doc, {"limits", "ci", "doctor", "usage", "shifts"}, "(top level)", errs)
    usage_errors(doc.get("usage"), errs)
    shifts_errors(doc.get("shifts"), errs)
    sections = {"limits": set(MACHINE_LIMITS), "ci": {"minutes_per_month"}, "doctor": {"min_free_gb"}}
    for sec, keys in sections.items():
        v = doc.get(sec, {})
        if v is None:
            v = {}
        if not isinstance(v, dict):
            errs.append("%s: must be a map" % sec)
            continue
        unknown(v, keys, sec, errs)
        for k in keys & set(v):
            lo, hi = MACHINE_LIMITS.get(k, (0, None)) if sec == "limits" else ((1, None) if sec == "doctor" else (0, None))
            x = v[k]
            if not is_int(x) or x < lo or (hi is not None and x > hi):
                errs.append("%s.%s: an integer %s" % (sec, k, "from %d to %d" % (lo, hi) if hi else "of at least %d" % lo))
    return errs


def read_machine_fd(fd):
    """The whole text of an open file, from its start (UTF-8), with CRLF and lone CR line ends turned into LF, as
    load_yaml's text-mode read does, so both readers see the same text."""
    chunks, size = [], 0
    while True:
        b = os.pread(fd, 1 << 20, size)
        if not b:
            return b"".join(chunks).decode("utf-8").replace("\r\n", "\n").replace("\r", "\n")
        chunks.append(b)
        size += len(b)


MACHINE_OTHER_FILE = "the machine check reads only ~/.factory/machine.yaml, and was given another file"
MACHINE_UNSAFE_FIX = ("make ~/.factory a real folder and machine.yaml a regular file of yours, neither a link, that only "
                      "you can write (chmod 700 ~/.factory; chmod 600 ~/.factory/machine.yaml); factory verify and "
                      "factory lock refuse it until then")


def open_machine(path):
    """The machine file named by path (the shell passes $HOME/.factory/machine.yaml), opened as factory verify and
    factory lock open it: factory-safe-paths.py's open_machine_file(), next to this file, opens HOME, which it trusts
    as your home, then ~/.factory and the file by descriptor below it, never following a link there, and refuses
    either when it is not yours alone. Returns (fd, None), which
    the caller closes; (None, None) when there is no file; (None, reason) when it is refused, the reason being the
    same text factory verify stops with. A path other than that file is refused: the rule starts at HOME."""
    home = os.environ.get("HOME") or ""
    if not os.path.isabs(home) or not os.path.isdir(home):
        return None, None   # as factory verify: without a home there is no machine file, and the defaults apply
    if os.path.normpath(path) != os.path.normpath(os.path.join(home, ".factory", "machine.yaml")):
        return None, MACHINE_OTHER_FILE
    sys.dont_write_bytecode = True   # loading the helper must not leave a bytecode cache next to it
    try:
        spec = importlib.util.spec_from_file_location("factory_safe_paths", os.path.join(HERE, "factory-safe-paths.py"))
        paths = importlib.util.module_from_spec(spec)
        spec.loader.exec_module(paths)
    except BaseException:  # noqa: B036 (one fixed refusal)
        return None, "factory-safe-paths.py is missing or broken next to factory-doctor.py; restore the core files " \
                     "with factory update"
    try:
        return paths.open_machine_file(), None
    except paths.Unsafe as e:
        return None, str(e)


def check_machine(path, fd=None):
    """The machine file's check; returns the parsed file when it passes. With fd, the file is read from that open
    descriptor (the caller opened and checked it) and path only names it. Without one, it is opened by open_machine(),
    so the doctor holds the file to the rule factory verify does, and a refusal is this check's fail with its reason."""
    name = "machine"
    own = fd is None
    if own:
        fd, why = open_machine(path)
        if why:
            result(name, "fail", why, "run it through the factory-doctor script, which names that file"
                   if why == MACHINE_OTHER_FILE else MACHINE_UNSAFE_FIX)
            return None
        if fd is None:
            result(name, "n/a", "no ~/.factory/machine.yaml; the core defaults apply until a factory command writes it")
            return None
    try:
        return machine_from_fd(name, fd)
    finally:
        if own:
            os.close(fd)


def machine_from_fd(name, fd):
    """The machine check on the text of an open, already checked file; the parsed file when it passes."""
    try:
        doc = Reader(read_machine_fd(fd)).parse()
    except Refused as e:
        result(name, "fail", "~/.factory/machine.yaml cannot be read: %s" % e, "fix that line; you edit this file by hand")
        return None
    except (OSError, UnicodeDecodeError) as e:
        result(name, "fail", "~/.factory/machine.yaml cannot be read: %s" % e.__class__.__name__, "make it a readable UTF-8 file")
        return None
    errs = []
    if doc is None:
        doc = {}
    if not isinstance(doc, dict):
        result(name, "fail", "~/.factory/machine.yaml is not a map", "start from the example in the factory repo's docs")
        return None
    errs += machine_doc_errors(doc)
    if errs:
        result(name, "fail", "%d problem(s): %s" % (len(errs), errs[0]),
               "edit ~/.factory/machine.yaml by hand; keys and ranges are under Machine settings in docs/factory-yaml.md")
        for e in errs:
            detail(name, e)
        return None
    lim = doc.get("limits") or {}
    result(name, "ok", "caps valid: " + ", ".join("%s %s" % (k, lim[k]) for k in MACHINE_LIMITS if k in lim)
           if lim else "valid; no caps set, so the core defaults apply")
    return doc


def wanted_labels(labels_path, doc, target):
    """Emits L records; returns a reason string when the list cannot be made."""
    if not labels_path or not os.path.isfile(labels_path):
        return "the core's label template (labels.yaml) is not in this checkout"
    try:
        spec = load_yaml(labels_path)
    except (Refused, OSError, UnicodeDecodeError) as e:
        return "the label template cannot be read (%s)" % (e if isinstance(e, Refused) else e.__class__.__name__)
    roles = sorted((doc or {}).get("roles") or {}) if isinstance((doc or {}).get("roles"), dict) else []
    hunters = os.path.join(target, ".factory", "hunters.md")
    if os.path.isfile(hunters):
        areas = []
        try:
            with open(hunters, encoding="utf-8", errors="replace") as f:
                hunter_lines = f.readlines()
        except OSError:
            hunter_lines = []
            detail("labels", ".factory/hunters.md cannot be read, so its areas were not used")
        for line in hunter_lines:
            m = re.fullmatch(r"## +(\S+)\s*", line)
            if m and m.group(1).lower() != "priorities":
                if SLUG.fullmatch(m.group(1)):
                    areas.append(m.group(1))
                else:
                    detail("labels", "skipped a heading in .factory/hunters.md that is not an area slug")
    else:
        areas = roles
    areas = areas + [p for p in pack_hunter_areas(target, doc) if p not in areas]
    previews = []
    for t in ((doc or {}).get("deploy") or {}).values() if isinstance((doc or {}).get("deploy"), dict) else []:
        envs = t.get("environments") if isinstance(t, dict) else None
        for e in (envs or {}).values() if isinstance(envs, dict) else []:
            w = e.get("when") if isinstance(e, dict) else None
            if is_str(w) and w.startswith("pr-label:") and w[9:] != "preview":
                previews.append(w[9:])
    plan = (("labels", None, [None]), ("per_role", "__FACTORY_ROLE__", roles),
            ("per_hunter_area", "__FACTORY_HUNTER_AREA__", [a for a in areas if a != "process"]),
            ("per_preview_label", "__FACTORY_PREVIEW_LABEL__", previews))
    seen = set()
    for section, ph, items in plan:
        for entry in (spec or {}).get(section) or []:
            n = entry.get("name") if isinstance(entry, dict) else None
            if not is_str(n):
                return "the label template has an entry without a name in %s" % section
            for it in items:
                label = n if ph is None else n.replace(ph, it)
                if label.lower() not in seen:
                    seen.add(label.lower())
                    OUT.append("L\t%s" % redact(clean(label)))
    return None


CHECK_NAMES = ("factory.yaml", "core.lock", "labels", "status-issue", "hosted-ci", "hooks", "verify", "xcode", "auth",
               "disk", "machine")
STATUSES = ("ok", "warn", "fail", "n/a")


def deep_redact(v):
    """A parsed value with every string, keys included, passed through redact() before it is serialized."""
    if isinstance(v, str):
        return redact(v)
    if isinstance(v, list):
        return [deep_redact(x) for x in v]
    if isinstance(v, dict):
        return {redact(str(k)): deep_redact(x) for k, x in v.items()}
    return v


def render(records, order, target, rc, as_json):
    """Text or JSON from the shell's records. Every field passes redact() first, the same for both outputs, and is
    shortened only after that."""
    def field(s):
        s = redact(clean(s))
        return s if len(s) <= 400 else s[:397] + "..."

    st, msg, fix, det = {}, {}, {}, {}
    with open(records, encoding="utf-8", errors="replace") as f:
        for line in f:
            parts = line.rstrip("\n").split("\t")
            if len(parts) < 2 or parts[1] not in CHECK_NAMES:
                continue   # only the fixed check names are ever printed
            if parts[0] == "R" and len(parts) >= 5 and parts[1] not in st:
                if parts[2] in STATUSES:
                    st[parts[1]], msg[parts[1]], fix[parts[1]] = parts[2], field(parts[3]), field(parts[4])
                else:
                    st[parts[1]], msg[parts[1]], fix[parts[1]] = "fail", "unexpected status in the records (not shown)", ""
            elif parts[0] == "D" and len(parts) >= 3:
                det.setdefault(parts[1], []).append(field(parts[2]))
    count = {s: sum(1 for c in order if st.get(c) == s) for s in ("ok", "warn", "fail", "n/a")}
    if as_json:
        doc = {"target": field(target), "exit": rc, "summary": count,
               "checks": [{"check": c, "status": st.get(c, ""), "message": msg.get(c, ""), "fix": fix.get(c, ""),
                           "details": det.get(c, [])} for c in order]}
        sys.stdout.write(json.dumps(doc, ensure_ascii=False, indent=1) + "\n")
        return
    lines = ["factory-doctor: %s" % field(target)]
    for c in order:
        lines.append("%-5s %-13s %s" % (st.get(c, ""), c, msg.get(c, "")))
        lines += ["%-19s - %s" % ("", d) for d in det.get(c, [])]
        if st.get(c) in ("warn", "fail"):
            lines.append("%-19s fix: %s" % ("", fix.get(c, "")))
    lines.append("summary: %d ok, %d n/a, %d warn, %d fail" % (count["ok"], count["n/a"], count["warn"], count["fail"]))
    sys.stdout.write("\n".join(lines) + "\n")


def min_free_gb_fact(machine, defaults, dnote):
    """The free-space minimum for the shell script: machine.yaml's doctor.min_free_gb, else the machine default in the
    core's defaults.yaml (the one source of it). When neither gives a whole number of at least 1 (no machine value
    and a missing, unreadable or incomplete defaults file), no value is given and min_free_gb_why says why."""
    for src in (machine, (defaults or {}).get("machine") if isinstance(defaults, dict) else None):
        doc = src.get("doctor") if isinstance(src, dict) else None
        if isinstance(doc, dict) and is_int(doc.get("min_free_gb")) and doc["min_free_gb"] >= 1:
            fact("min_free_gb", doc["min_free_gb"])
            return
    fact("min_free_gb_why", "%s, so the core's default of machine.doctor.min_free_gb could not be read"
         % (dnote or "the core defaults hold no machine.doctor.min_free_gb of at least 1"))


def main(argv):
    if argv[:1] == ["render"] and len(argv) in (5, 6):
        order = argv[2].split()
        if not order or any(c not in CHECK_NAMES for c in order):
            sys.stderr.write("factory-doctor.py: bad check order (not shown)\n")
            return 64
        render(argv[1], order, argv[3], int(argv[4]), argv[5:] == ["--json"])
        return 0
    if len(argv) == 2 and argv[0] == "yaml":
        # The reader on one file, for the tests of its subset. Its output passes redact() like every other output.
        try:
            parsed = load_yaml(argv[1])
        except Refused as e:
            sys.stdout.write(redact("refused: %s" % e) + "\n")
            return 1
        except (OSError, UnicodeDecodeError):
            sys.stderr.write("factory-doctor.py: cannot read the file (details not shown)\n")
            return 1
        sys.stdout.write(redact(json.dumps(deep_redact(parsed), sort_keys=True)) + "\n")
        return 0
    if argv == ["simulator-devices"]:
        return simulator_default_devices()
    if argv[:1] == ["simulator-preflight"]:
        sopts = {"--devices-from": None, "--build-from": None, "--worktree": None}
        rest = argv[1:]
        while len(rest) >= 2 and rest[0] in sopts and sopts[rest[0]] is None:
            sopts[rest[0]] = rest[1]
            rest = rest[2:]
        if rest or None in sopts.values() or not os.path.isdir(sopts["--worktree"]):
            sys.stderr.write("factory-doctor.py: simulator-preflight takes --devices-from, --build-from and an existing "
                             "--worktree\n")
            return 64
        return simulator_preflight(sopts["--devices-from"], sopts["--build-from"], sopts["--worktree"])
    if not argv or argv[0] != "checks":
        sys.stderr.write(__doc__)
        return 64
    opts = {"--target": None, "--defaults": "", "--machine": "", "--labels": ""}
    args = argv[1:]
    while args:
        if args[0] not in opts or len(args) < 2:
            sys.stderr.write("factory-doctor.py: bad argument (not shown)\n")
            return 64
        opts[args[0]] = args[1]
        args = args[2:]
    target = opts["--target"]
    defaults, dnote = None, None
    if opts["--defaults"] and os.path.isfile(opts["--defaults"]):
        try:
            defaults = load_yaml(opts["--defaults"])
        except (Refused, OSError, UnicodeDecodeError) as e:
            dnote = "the core defaults cannot be read (%s)" % (e if isinstance(e, Refused) else e.__class__.__name__)
    else:
        dnote = "no core defaults.yaml found, so the core model tables were not checked"
    doc = check_factory_yaml(target, defaults)
    if dnote:
        detail("factory.yaml", dnote)
    if isinstance(doc, dict):
        project = doc.get("project") if isinstance(doc.get("project"), dict) else {}
        if is_str(project.get("repo")) and REPO.fullmatch(project["repo"]) and not shown(project["repo"]) == REDACTED:
            fact("repo", project["repo"])
        if is_str(doc.get("factory")) and SEMVER.fullmatch(doc["factory"]):
            fact("version", doc["factory"])
    hosted_ci_facts(target)
    check_verify(target, doc)
    check_xcode(target)
    check_hooks(target)
    machine = check_machine(opts["--machine"])
    min_free_gb_fact(machine, defaults, dnote)
    reason = wanted_labels(opts["--labels"], doc, target)
    if reason:
        fact("labels_unknown", reason)
    sys.stdout.write("".join(line + "\n" for line in OUT))
    return 0


def guarded(argv):
    """main() behind one fixed line: an uncaught error never prints a traceback, a path or a value."""
    try:
        code = main(argv)
        sys.stdout.flush()
    except SystemExit as e:
        code = e.code if isinstance(e.code, int) else 70
    except BaseException:  # noqa: B036 (KeyboardInterrupt and BrokenPipeError included, on purpose)
        code = 70
        try:
            sys.stderr.write("factory-doctor.py: internal error (details not shown)\n")
            sys.stderr.flush()
        except BaseException:
            pass
    # os._exit: no interpreter shutdown, so nothing can print after this (an unflushable stdout included).
    os._exit(code if isinstance(code, int) else 70)


if __name__ == "__main__":
    guarded(sys.argv[1:])
