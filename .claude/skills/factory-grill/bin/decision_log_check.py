"""Checks a grill decision log against the format in ../references/decision-log.md.

Run through the sh wrapper next to it: sh decision-log-check <log>...

Exit 0 when every log passes, 1 when a log has a problem (one line per problem, naming the gap), 2 when a log cannot
be read, does not follow the format's grammar, or the arguments are wrong. Reads only the files it is given; writes
nothing.

Every line of a log is read under the grammar decision-log.md states (› What the check reads); a line it does not
allow is refused with exit 2, so nothing in a log is skipped unread:
- before the first section: the title line, then the header paragraph, whose ` · `-separated fields are Depth, Read,
  Status and Reopened, each at most once;
- `## Map`: numbered items (indented for children) and `gap:` lines;
- `## Open (frontier)`, `## Decisions`, `## Assumptions to test`, `## Parked`: one whole table, every line of it
  starting with `|`: its header row, right under it a separator row as wide as the header, then its rows (or none);
- `## Questions for <person>`: numbered items; `## Proposed follow-ups`: `- ` bullets;
- in every section: blank lines, an indented line that continues the item or line above it (not in tables), and
  `None.` alone in a section that has nothing else. A section with no content at all, not even `None.`, is refused.
  No other heading, and no code fence.

What it then checks, on every log:
- the title line and the header fields Depth, Read and Status, with a known depth and status;
- the sections, in their order: Map, Open (frontier), Decisions, Assumptions to test, Parked, any Questions for
  <person>, Proposed follow-ups;
- each table's columns, and a value in every cell of every row; a known risk, and a By the format lists;
- D, A and P ids run 1, 2, 3 ... with no gap and no duplicate; Q and C ids are not repeated;
- a `replaces D<n>` names an earlier decision, and a `Term:` decision says what the term means.
And on a log marked done: a date in its status, no `?` or contested mark left in the map, and no Open row that is not
also in Parked (a Parked row asks the same question, or one of the two rows names the other's id).
"""
import re
import sys

NAME = "decision-log-check"
DEPTHS = ("quick", "standard", "deep")
SECTIONS = ("Map", "Open (frontier)", "Decisions", "Assumptions to test", "Parked", "Proposed follow-ups")
TABLES = {
    "Open (frontier)": (("ID", "Question", "Risk", "Who can answer"), ("Q", "C")),
    "Decisions": (("ID", "Decision", "Why", "By"), ("D",)),
    "Assumptions to test": (("ID", "Assumption", "How to test", "Owner"), ("A",)),
    "Parked": (("ID", "Question", "Owner", "Blocks"), ("P",)),
}
HEADER_FIELDS = ("Depth", "Read", "Status", "Reopened")
CONSECUTIVE = ("D", "A", "P")
RISKS = ("high", "medium", "low", "?")
FENCE = re.compile(r"^\s*(```|~~~)")
ID = re.compile(r"^([A-Z])(\d+)$")
NUMBERED = re.compile(r"^\s*\d+\.\s+\S")
BULLET = re.compile(r"^-\s+\S")
GAP = re.compile(r"^\s*gap:\s*\S")
CONTINUED = re.compile(r"^\s+\S")
SEPARATOR = re.compile(r"^\|?\s*:?-+:?\s*(\|\s*:?-+:?\s*)*\|?$")
NONE = "None."
BY_SOURCES = ("user", "agent's call", "carried over from <source>")


class Refusal(Exception):
    """A line the grammar does not allow."""


def cells(line):
    """The cells of a table row, split on pipes that are not escaped."""
    body = line.strip()
    if body.startswith("|"):
        body = body[1:]
    if body.endswith("|") and not body.endswith("\\|"):
        body = body[:-1]
    return [c.strip() for c in re.split(r"(?<!\\)\|", body)]


def sections_of(lines):
    """[(heading, heading line number, [(line number, line)])], the first entry holding the lines before any `## `."""
    out = [("", 0, [])]
    for number, line in enumerate(lines, 1):
        if line.startswith("## "):
            out.append((line[3:].strip(), number, []))
            continue
        out[-1][2].append((number, line))
    return out


def runs(numbers):
    """[3, 4, 5, 9] -> [(3, 5), (9, 9)], for a sorted list."""
    out = []
    for n in numbers:
        if out and out[-1][1] == n - 1:
            out[-1] = (out[-1][0], n)
        else:
            out.append((n, n))
    return out


def refuse(refusals, name, number, why, line):
    refusals.append("line %d (%s): %s: %s" % (number, name or "header", why, line.strip()))


def refuse_empty(refusals, name, at):
    refuse(refusals, name, at, "the section is empty: write `None.` under its heading, or its content", "## " + name)


def read_items(name, at, content, item, refusals):
    """Reads a section made of list items (Map, Questions for, Proposed follow-ups); at is its heading's line.

    item(line) gives the kind of an item line, or None. Returns [(kind, line)] for every line read, a continuation
    line taking the kind of the item it continues."""
    out, prev, empty = [], None, False
    for number, line in content:
        if not line.strip():
            prev = None
            continue
        if FENCE.match(line):
            refuse(refusals, name, number, "a code fence is not part of the log format", line)
            prev = None
            continue
        if line.strip() == NONE:
            if out or empty:
                refuse(refusals, name, number, "`None.` stands alone in an empty section", line)
            empty, prev = True, None
            continue
        kind = item(line)
        if kind is None and prev is not None and CONTINUED.match(line):
            kind = prev
        if kind is None:
            refuse(refusals, name, number, "not a line this section holds (%s)" % describe(name), line)
            prev = None
            continue
        if empty:
            refuse(refusals, name, number, "the section says `None.` but has content", line)
        out.append((kind, line))
        prev = kind
    if not out and not empty:
        refuse_empty(refusals, name, at)
    return out


def describe(name):
    if name == "Map":
        return "numbered items and gap: lines"
    if name == "Proposed follow-ups":
        return "`- ` bullets"
    return "numbered items"


def read_table(name, at, content, refusals):
    """Reads a table section, at being its heading's line: [(line number, line)] of the table, header first,
    separator excluded. The table is whole: its header row, then a separator row as wide as the header, then rows."""
    table, state, empty, separated = [], "before", False, False   # before -> header -> rows -> after
    for number, line in content:
        stripped = line.strip()
        if not stripped:
            if state in ("header", "rows"):
                state = "after"
            continue
        if FENCE.match(line):
            refuse(refusals, name, number, "a code fence is not part of the log format", line)
            continue
        if stripped == NONE:
            if table or empty:
                refuse(refusals, name, number, "`None.` stands alone in an empty section", line)
            empty = True
            continue
        if not stripped.startswith("|"):
            refuse(refusals, name, number, "every line of the table starts with `|`, and nothing else is in the "
                   "section", line)
            continue
        if empty:
            refuse(refusals, name, number, "the section says `None.` but has a table", line)
            continue
        if state == "after":
            refuse(refusals, name, number, "a section holds one table; this line follows a blank line under it", line)
            continue
        if state == "before":
            table.append((number, line))
            state = "header"
        elif state == "header":
            width = len(cells(table[0][1]))
            if not SEPARATOR.match(stripped):
                refuse(refusals, name, number, "the table's second line is its separator row (| --- | --- |)", line)
            elif len(cells(stripped)) != width:
                refuse(refusals, name, number, "the separator row has %d cells, and the header %d"
                       % (len(cells(stripped)), width), line)
            separated = True
            state = "rows"
        else:
            table.append((number, line))
    if table and not separated:
        number, line = table[0]
        refuse(refusals, name, number, "the table has no separator row right under its header", line)
    if not table and not empty:
        refuse_empty(refusals, name, at)
    return table


def by_problem(value):
    """None when a By value is one the format lists, or a combination of them; otherwise why not."""
    parts, depth, current = [], 0, ""
    for ch in value:
        depth += {"(": 1, ")": -1}.get(ch, 0)
        if ch == "," and depth == 0:
            parts.append(current.strip())
            current = ""
        else:
            current += ch
    parts.append(current.strip())
    after_agent = False
    for i, part in enumerate(parts):
        if part.startswith("carried over from ") and part[len("carried over from "):].strip():
            return None   # the source runs to the end, commas included
        if re.match(r"^user(\s+\([^()]*\))?$", part):
            after_agent = False
        elif re.match(r"^agent['’]s call(\s+\([^()]*\))?$", part):
            after_agent = True
        elif part in ("reversible", "accepted") and after_agent:
            pass
        else:
            return part
    return None


def norm(question):
    """A question as the done check compares it: case and spacing ignored, and one final ? or . dropped."""
    q = re.sub(r"\s+", " ", question).strip().casefold()
    if q[-1:] in ("?", "."):
        q = q[:-1].rstrip()
    return q


def check(text):
    problems, refusals = [], []
    lines = text.splitlines()
    parts = sections_of(lines)
    head = parts[0][2]

    # Title and header: the first non-blank line, then the paragraph after it; nothing else before the first section.
    nonblank = [(n, l) for n, l in head if l.strip()]
    title = nonblank[0][1] if nonblank else ""
    if not re.match(r"^# Grill: .+\(.+\)\s*$", title):
        problems.append("the first line is not the title `# Grill: <target> (<date>)`")
    block, ended = [], False
    after_title = [(n, l) for n, l in head if n > nonblank[0][0]] if nonblank else []
    for number, line in after_title:
        if not line.strip():
            ended = ended or bool(block)
            continue
        if ended or FENCE.match(line):
            refuse(refusals, "", number, "only the title and the header paragraph come before `## Map`", line)
            continue
        block.append(line.strip())
    fields = {}
    if block:
        for seg in " ".join(block).split("·"):
            if not seg.strip():
                continue
            key, sep, value = seg.partition(":")
            key = key.strip()
            if not sep or key not in HEADER_FIELDS:
                refusals.append("header: %r is not a field; the header holds %s, separated by ` · `"
                                % (seg.strip(), ", ".join("%s: …" % f for f in HEADER_FIELDS)))
                continue
            if key in fields:
                refusals.append("header: the field %s appears twice" % key)
                continue
            fields[key] = value.strip()
    for key in ("Depth", "Read", "Status"):
        if not fields.get(key):
            problems.append("the header has no %s field (Depth: … · Read: … · Status: …)" % key)
    depth = fields.get("Depth", "")
    if depth and depth not in DEPTHS:
        problems.append("the header's Depth is %r, not one of %s" % (depth, ", ".join(DEPTHS)))
    status = fields.get("Status", "")
    done = status.startswith("done")
    if status and not (done or status in ("in progress", "paused")):
        problems.append("the header's Status is %r, not in progress, paused or done (<date>)" % status)
    if done and not re.match(r"^done \(\s*\S.*\)$", status):
        problems.append("the log is done but its Status has no date: write done (<date>)")

    # Sections: known, once each, in order. Every line of each is read under its grammar.
    names = [name for name, _, _ in parts[1:]]
    body = {}
    for name, number, content in parts[1:]:
        known = name in SECTIONS or (name.startswith("Questions for ") and name[len("Questions for "):].strip())
        if not known:
            refuse(refusals, name, number, "this heading is not part of the log format", "## " + name)
            continue
        if name in body:
            refuse(refusals, name, number, "the section appears a second time", "## " + name)
            continue
        if name in TABLES:
            body[name] = read_table(name, number, content, refusals)
        elif name == "Map":
            body[name] = read_items(name, number, content,
                                    lambda l: "item" if NUMBERED.match(l) else "gap" if GAP.match(l) else None,
                                    refusals)
        elif name == "Proposed follow-ups":
            body[name] = read_items(name, number, content, lambda l: "item" if BULLET.match(l) else None, refusals)
        else:
            body[name] = read_items(name, number, content, lambda l: "item" if NUMBERED.match(l) else None,
                                    refusals)
    if refusals:
        return refusals, [], ""

    missing = [s for s in SECTIONS if s not in names]
    for name in missing:
        problems.append("the section `## %s` is missing" % name)
    rank = [SECTIONS.index(n) if n in SECTIONS else len(SECTIONS) - 1.5 for n in names]
    if not missing and rank != sorted(rank):
        problems.append("the sections are out of order: expected %s, with any Questions for <person> before the last"
                        % ", ".join(SECTIONS))

    # Tables.
    rows_of = {}
    for name, (columns, prefixes) in TABLES.items():
        rows = []
        rows_of[name] = rows
        table = body.get(name, [])
        if not table:
            continue
        header = cells(table[0][1])
        if tuple(header) != columns:
            problems.append("%s: the columns are %s, expected %s" % (name, " | ".join(header), " | ".join(columns)))
            continue
        for _, line in table[1:]:
            row = cells(line)
            rid = row[0] if row else ""
            m = ID.match(rid)
            if not m or m.group(1) not in prefixes:
                problems.append("%s: the row %r has no id of the form %s<n>" % (name, line.strip(), "<n> or ".join(prefixes)))
                continue
            if len(row) != len(columns):
                problems.append("%s: %s has %d cells, expected %d" % (name, rid, len(row), len(columns)))
                continue
            for col, value in zip(columns[1:], row[1:]):
                if not value:
                    problems.append("%s: %s has no %s" % (name, rid, col))
            if name == "Open (frontier)" and row[2] and row[2] not in RISKS:
                problems.append("%s: %s has the risk %r, not one of %s" % (name, rid, row[2], ", ".join(RISKS)))
            if name == "Decisions" and row[3]:
                bad = by_problem(row[3])
                if bad is not None:
                    problems.append("%s: %s has the By %r: %r is none of %s, nor a combination of them as the "
                                    "format's By rule lists" % (name, rid, row[3], bad, ", ".join(BY_SOURCES)))
            rows.append((m.group(1), int(m.group(2)), row))

    # Ids: no duplicates; D, A and P run from 1 with no gap.
    for name, rows in rows_of.items():
        for prefix in TABLES[name][1]:
            nums = [n for p, n, _ in rows if p == prefix]
            dups = sorted(set(n for n in nums if nums.count(n) > 1))
            for n in dups:
                problems.append("%s: %s%d appears %d times" % (name, prefix, n, nums.count(n)))
            if prefix not in CONSECUTIVE or not nums:
                continue
            have = set(nums)
            gap = [n for n in range(1, max(nums) + 1) if n not in have]
            for first, last in runs(gap):
                label = "%s%d" % (prefix, first) if first == last else "%s%d to %s%d" % (prefix, first, prefix, last)
                if first > 1:
                    where = "%s%d is followed by %s%d" % (prefix, first - 1, prefix, last + 1)
                else:
                    where = "the ids start at %s%d" % (prefix, last + 1)
                problems.append("%s: %s missing (%s)" % (name, label, where))

    # Decisions: replaces and Term rows.
    decisions = rows_of["Decisions"]
    for _, n, row in decisions:
        for ref in re.findall(r"\breplaces (D\d+)", row[1] + " " + row[2]):
            m = int(ref[1:])
            if m >= n or not any(x == m for _, x, _ in decisions):
                problems.append("Decisions: D%d replaces %s, which is no earlier decision" % (n, ref))
        if row[1].startswith("Term:") and not re.match(r"^Term:\s*\S.*\bmeans\b\s*\S", row[1]):
            problems.append("Decisions: D%d is a Term: decision with no `means`: write Term: <word> means …" % n)

    # A done log.
    if done:
        for kind, line in body.get("Map", []):
            if kind == "gap":
                continue
            if re.search(r"(^|\s)\?(\s|$)", line):
                problems.append("Map: the log is done but this node is still open (?): %s" % line.strip())
            if "⚡" in line:
                problems.append("Map: the log is done but this node is still contested (⚡): %s" % line.strip())
        parked = rows_of["Parked"]
        parked_ids = set("P%d" % n for _, n, _ in parked)
        parked_questions = set(norm(row[1]) for _, _, row in parked)
        parked_text = " ".join(" ".join(row) for _, _, row in parked)
        for prefix, n, row in rows_of["Open (frontier)"]:
            rid = "%s%d" % (prefix, n)
            same = norm(row[1]) in parked_questions
            points = [p for p in re.findall(r"\bP\d+\b", " ".join(row[1:])) if p in parked_ids]
            if not same and not points and not re.search(r"\b%s\b" % rid, parked_text):
                problems.append("Open (frontier): the log is done but %s is still open and is not also in Parked "
                                "(park it: a Parked row with the same question; or resolve it and take it out of "
                                "Open)" % rid)

    counts = []
    for name in ("Decisions", "Assumptions to test", "Parked"):
        nums = sorted(n for _, n, _ in rows_of[name])
        if nums:
            prefix = TABLES[name][1][0]
            counts.append("%s1 to %s%d" % (prefix, prefix, nums[-1]) if len(nums) > 1 else "%s1" % prefix)
    summary = "%s; status %s" % (", ".join(counts) or "no rows yet", status or "unknown")
    return [], problems, summary


def main(argv):
    if not argv or argv[0] in ("-h", "--help"):
        print("usage: %s <decision log>..." % NAME, file=sys.stderr)
        return 2
    worst = 0
    for path in argv:
        try:
            with open(path, encoding="utf-8") as f:
                text = f.read()
        except (OSError, UnicodeDecodeError) as e:
            print("%s: %s: cannot read it (%s)" % (NAME, path, e.__class__.__name__), file=sys.stderr)
            worst = 2
            continue
        refusals, problems, summary = check(text)
        for r in refusals:
            print("%s: %s: cannot read it: %s" % (NAME, path, r))
        if refusals:
            print("%s: %s: not checked further; write those lines as references/decision-log.md › What the check "
                  "reads says" % (NAME, path))
            worst = 2
            continue
        for p in problems:
            print("%s: %s: %s" % (NAME, path, p))
        if problems:
            worst = max(worst, 1)
        else:
            print("%s: %s: ok (%s)" % (NAME, path, summary))
    return worst


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
