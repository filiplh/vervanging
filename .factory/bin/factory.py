#!/usr/bin/env python3
"""The factory tool's own subcommands, run by `factory <sub>` (core/bin/factory, next to this file).

    python3 -I -B factory.py <subcommand> [arguments]
    python3 -I -B factory.py help        every subcommand with its usage line (the COMMANDS table below)

What each subcommand does is the board's rules, written once in reference/board.md (labels, Unblock, Claim, Pause)
and in the factory-lead skill › Picking work (the order), and the merge gate's, in reference/merge-gate.md (rule 2:
which checks, local evidence, running the checks yourself) and reference/deploy-contract.md (rule 2, link 4: the
evidence record); this file implements them and does not restate them.

Exit codes: 0 done; 1 could not finish (GitHub, factory.yaml, the machine settings, git, the agent-token mode; a rule
gate cannot judge); 2 a command verify ran failed, a rule gate checks failed (nothing posted), or handoff check found
something to repair in a handoff record; 3 refused (paused, or
the emergency stop cannot be read; a claim the rules refuse; an issue that changed under a write; a pull request that
is not open, or that moved or changed before gate's post; a deploy this tool does not run, such as an approval);
64 bad usage; 70 internal error. `deploy` exits 1 when a run it started did not end in success, or cannot be told.
`lock heavy` exits with its command's exit code (128 + the signal when a signal ended it; 126 or 127 when it could
not start), or with one of the codes above when it never ran the command. `lock heavy --wait-only` exits 0 once its
ticket is held for a later run (or was claimed while it waited), 3 when it gave its ticket back because an older ticket
of the same folder holds a slot, 1 when the holder ended before it took the ticket or did not take it within
10 seconds (the reservation is lost; queue again), 128 + the signal when one stopped it while it waited.
`lock heavy --give-back` exits 0 when the ticket was given back, 3 when its claim is refused.

How the pieces fit, for the parts that add subcommands (verify, lock, gate, status):
  - COMMANDS is the one table of subcommands: name -> (function, usage, summary). Add a function `cmd_<name>(args)`
    that takes the arguments after the subcommand and returns an exit code, and one entry in COMMANDS. `factory help`
    lists it and the shell entry point sends it here; nothing else changes.
  - Project() is the checkout: its root, factory.yaml read with factory-doctor's YAML subset reader (load_yaml; a file
    it refuses is never guessed from) and project.repo.
  - GitHub(project) is every GitHub call, one method per step of reference/github-access.md, in both columns: plain
    gh with agent-token mode off, the broker's fixed verbs (factory-github) with it on. A step with no broker verb
    has no method. A new part adds the methods it needs there, in both columns, and calls nothing else.
  - require_not_paused(project, github) is the emergency stop: every subcommand that changes anything calls it first.
    One exception, the owner's: status posts while paused too, and asks is_paused(), which refuses when it cannot tell.
  - review-checkout is the one way a pull request's head gets to run here by an agent's own hand (a review, a
    validation, a fix round, the lead's own runs): its comment says what it confirms first. verify has its own refusals.
  - Board(github) judges blockers (the "Blocked by" line, the native dependencies, and whether each blocker is done:
    its merged pull request on the default branch, or a closing comment that says done), with one read per blocker.
  - guarded_move(github, n, seen, remove, add, require_line) is the guarded label move: it re-reads the issue and its
    native blockers, refuses when anything the decision used changed, judges the blockers again from fresh reads,
    writes, and reads it back.
  - machine_limits() is the machine settings' limits (heavy, test_workers): ~/.factory/machine.yaml, judged by
    factory-doctor's machine check, over the core's defaults.yaml.
  - Slot(pool, limit) is one slot of a machine-wide pool under ~/.factory/locks/<pool>/ (take() waits in line,
    give_back() leaves); its comment says how the queue works and what it cannot do.
  - Stop(message, code) ends a run with one message; say() and note() are the only writers.
  - run_contained(argv, repo, target, environment, action, known) is the output boundary of an action that may hold a
    secret (deploy contract rule 7, step 1): its output goes to a private log, the agent sees one fixed line. Its one
    user is a machine recipe's read-only status verb (machine_status()), whose stdout it re-parses to a fixed schema.

Output: everything printed passes factory-doctor's redact() (credential shapes and fragments blanked) and has its
control characters replaced, through say() and note() only; the tests check that no other line writes. Text from gh
or the broker reaches the output only that way. Python warnings and tracebacks are never printed: an unexpected error
prints one fixed line. This file never reads, asks for or prints a credential: gh and the broker read their own.

Standard library only; runs on Python 3.8 and later, on macOS and Linux. It writes no file in the checkout: a comment
body goes to a private temporary folder (the session temp folder /tmp/claude-<uid> when it exists, where the broker
accepts it), verify's clean tree is a temporary git worktree in such a folder (git keeps its bookkeeping under .git
until the worktree is removed), the machine's slots live under ~/.factory/locks/, and deploy reads the default
branch's settings in a private folder under ~/.factory/deploy/, removed when it ends. The contained output boundary
writes an action's log, mode 0600, under ~/Library/Logs/factory-deploy/<owner>__<repo>/, and runs the action in a
folder there that it removes when the action ends.
"""

import contextlib
import datetime
import errno
import fcntl
import hashlib
import hmac
import html
import importlib.machinery
import importlib.util
import io
import json
import os
import re
import secrets
import select
import shlex
import shutil
import signal
import socket
import stat
import struct
import subprocess
import sys
import tempfile
import time
import unicodedata
import warnings

warnings.simplefilter("ignore")
HERE = os.path.dirname(os.path.abspath(__file__))
sys.dont_write_bytecode = True   # importing factory-doctor.py must not leave a bytecode cache next to it

GH_TIMEOUT = 300
ADVICE_TIMEOUT = 5   # for a read that only adds a line of advice: a slow answer costs the line, never the wait
LIST_LIMIT = 1000       # open issues read at once; a board this size or larger is refused, never read in part
DEPS_PAGE = 100         # native dependencies read at once (mode off); a full page is refused, never read in part
PR_LIMIT = 100          # pull requests one list reads; a full answer is refused, never read in part (a merged
                        # window is read whole instead: StatusGitHub.merged_since)
SEARCH_LIMIT = 1000     # GitHub's search gives at most this many: an answer that size cannot be told whole
GH_PR_FILES = 100       # changed files gh pr view (and the broker's pr-view) gives at most
PR_FILES_PAGES = 30     # pages of 100 a pull request's file list is read in (plain gh here, the broker's pr-files in
                        # mode on); GitHub lists at most 3000 files, so a longer list cannot be read whole and is refused
CHANGED_PATH_BYTES = 4096               # a changed path read from that list holds at most this many bytes (UTF-8),
CHANGED_FILES_BYTES = 2 * 1024 * 1024   # and all of them together at most this many: the broker's pr-files bounds
CONTROL = re.compile(r"[\x00-\x1f\x7f-\x9f]")


class Stop(Exception):
    """End the run with one message and an exit code."""

    def __init__(self, message, code=1):
        Exception.__init__(self, message)
        self.message, self.code = message, code


def _load_doctor():
    spec = importlib.util.spec_from_file_location("factory_doctor", os.path.join(HERE, "factory-doctor.py"))
    mod = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(mod)
    return mod


try:
    _doctor = _load_doctor()
    redact, load_yaml, Refused = _doctor.redact, _doctor.load_yaml, _doctor.Refused
except BaseException:  # noqa: B036 (main() reports it as one fixed line)
    _doctor = None


class _NoProgress:
    """The stand-in when factory-progress.py is missing or broken: progress is a courtesy and never stops a command."""

    on = False

    def step(self, text):
        pass

    def count(self, text, i, n):
        pass


def _load_progress():
    """The progress lines on stderr (factory-progress.py next to this file: on for a terminal, FACTORY_PROGRESS=1/0
    forces them); stdout never changes with them. factory-metrics.py uses this same object."""
    try:
        spec = importlib.util.spec_from_file_location("factory_progress", os.path.join(HERE, "factory-progress.py"))
        mod = importlib.util.module_from_spec(spec)
        spec.loader.exec_module(mod)
        return mod.Progress()
    except BaseException:  # noqa: B036 (silent: see _NoProgress)
        return _NoProgress()


PROGRESS = _load_progress()
COMMENT_LINK = re.compile(r"https://github\.com/[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+/(?:issues|pull)/[0-9]+"
                          r"#issuecomment-[0-9]+")


def issue_link(project, n, pull=False):
    """The full GitHub link of issue #n (or pull request #n) of the project, for the line that says what changed."""
    try:
        return "https://github.com/%s/%s/%d" % (project.repo(), "pull" if pull else "issues", n)
    except Stop:
        return "#%d" % n


def posted_line(what, project, n, answer, pull=False):
    """The last line of a command that posted a comment: what it posted, where, and the full links."""
    link = comment_link(answer)
    return "%s: %s%s" % (what, issue_link(project, n, pull), " (the comment: %s)" % link if link else "")


def comment_link(answer):
    """The comment's own link from gh's (or the broker's) answer to a post, or None when the answer holds none."""
    m = COMMENT_LINK.search(answer or "")
    return m.group(0) if m else None


# --- output: the only two writers -----------------------------------------------------------------------------------

def _clean(text):
    return re.sub(r"[\x00-\x08\x0b-\x1f\x7f]", " ", str(text))


def say(text=""):
    sys.stdout.write(redact(_clean(text)) + "\n")   # out: the report


def note(text):
    sys.stderr.write(redact(_clean(text)) + "\n")   # out: messages


def started(command, what, run=None):
    """The one line a long run prints on stderr when it starts, before any setup: the PID to signal, the run id that
    factory stop takes (a RunRecord, for the runs that keep one) and what the run is. A run is stopped by its run id or
    by the shell tool's own stop, never by a PID read from a process list, by name or by pattern."""
    rid = "" if run is None else "run id %s, " % (run.id or "none")
    note("factory %s: started, pid %d, %s%s" % (command, os.getpid(), rid, what))
    if run is not None and run.id is None:
        note("factory %s: this run has no run id (%s), so factory stop cannot stop it; stop it with your shell tool's "
             "stop" % (command, run.why))
    sys.stderr.flush()      # a redirected stderr may be fully buffered (Python 3.8): the line must be out before setup


def short(text, limit=200):
    """One line of another tool's output, for a message: the last non-empty line, cut to `limit` characters."""
    lines = [ln.strip() for ln in str(text or "").splitlines() if ln.strip()]
    s = lines[-1] if lines else "no message"
    return s if len(s) <= limit else s[:limit] + "..."


# --- the project ----------------------------------------------------------------------------------------------------

class Project:
    """The checkout this runs in: the git top level of the current folder, else the folder."""

    def __init__(self, root=None, env=None):
        self.root = root or self._top(env)
        self._config = None
        self.no_repo = None

    @staticmethod
    def _top(env=None):
        """`env`: git's environment (None: this process's; deploy passes its own, so no caller GIT_* or git
        configuration picks another repository)."""
        try:
            p = subprocess.run(["git", "rev-parse", "--show-toplevel"], env=env, stdin=subprocess.DEVNULL,
                               stdout=subprocess.PIPE, stderr=subprocess.DEVNULL, timeout=30)
            top = p.stdout.decode("utf-8", "replace").strip()
            if p.returncode == 0 and top and os.path.isdir(top):
                return os.path.realpath(top)
        except (OSError, subprocess.SubprocessError):
            pass
        return os.path.realpath(os.getcwd())

    def config(self):
        """factory.yaml, parsed by factory-doctor's reader. A file it refuses stops the run; nothing is guessed."""
        if self._config is None:
            path = os.path.join(self.root, "factory.yaml")
            if not os.path.isfile(path):
                raise Stop("no factory.yaml in %s; run this in a factory project (factory-init sets one up)%s" % (
                    self.root, "" if self.no_repo is None else " (and the repository is not known from origin: %s)" %
                    self.no_repo))
            try:
                doc = load_yaml(path)
            except Refused as e:
                raise Stop("factory.yaml cannot be read (%s); run factory doctor" % e)
            except (OSError, UnicodeDecodeError):
                raise Stop("factory.yaml cannot be read; run factory doctor")
            if not isinstance(doc, dict):
                raise Stop("factory.yaml is not a mapping; run factory doctor")
            self._config = doc
        return self._config

    def repo(self):
        project = self.config().get("project")
        repo = project.get("repo") if isinstance(project, dict) else None
        if not isinstance(repo, str) or not re.fullmatch(r"[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+", repo):
            raise Stop("factory.yaml has no valid project.repo (owner/name); run factory doctor")
        return repo


def find_broker():
    """The broker as factory-pause finds it: factory-github on PATH, else ~/.factory/bin/factory-github; or None."""
    found = shutil.which("factory-github")
    if found:
        return found
    home = os.environ.get("HOME")
    if home:
        p = os.path.join(home, ".factory", "bin", "factory-github")
        if os.path.isfile(p) and os.access(p, os.X_OK):
            return p
    return None


# --- GitHub, in both agent-token modes (reference/github-access.md) -------------------------------------------------

class GitHubError(Exception):
    pass


class NoAnswer(GitHubError):
    """A GitHub step that ran out of time with no answer either way: a write may have reached GitHub or not."""


class Unconfirmed(Exception):
    """A label edit was sent, but no read shows it took: the change may have taken, and is not confirmed."""


def _labels(issue):
    """The label names of an issue as GitHub gives them ([{name: ...}] or [name]); a bad shape is an error."""
    names = []
    for label in issue.get("labels") or []:
        name = label.get("name") if isinstance(label, dict) else label
        if not isinstance(name, str):
            raise GitHubError("an issue's labels have an unexpected shape")
        names.append(name)
    return names


def _int(v):
    return isinstance(v, int) and not isinstance(v, bool)


def _where_id(item):
    """A comment's or review's id, for naming where it sits; "(no id)" when the answer has none."""
    return str(item["id"]) if _int(item.get("id")) else "(no id)"


def _issue(obj, need_body=False, pull=False):
    """An issue from gh or the broker, checked and normalized: number, title, state, reason (gh's stateReason, None
    when the answer has none: the broker does not give it), labels, milestone, body, url, comments (bodies, oldest
    first; None when they were not asked for). With pull, the number may be a pull request's, whose state gh also
    gives as MERGED (the url then names it: Board._done tells the two apart)."""
    if not isinstance(obj, dict) or not _int(obj.get("number")):
        raise GitHubError("an issue without a number in the answer")
    n = obj["number"]
    state = obj.get("state")
    if not isinstance(state, str) or state.upper() not in (("OPEN", "CLOSED", "MERGED") if pull else ("OPEN", "CLOSED")):
        raise GitHubError("issue #%d has no open or closed state in the answer" % n)
    body = obj.get("body")
    if need_body and body is not None and not isinstance(body, str):
        raise GitHubError("issue #%d has a body that is not text" % n)
    comments = None
    if "comments" in obj:
        if not isinstance(obj["comments"], list):
            raise GitHubError("issue #%d has comments of an unexpected shape" % n)
        comments = []
        for c in obj["comments"]:
            cb = c.get("body") if isinstance(c, dict) else None
            if not isinstance(cb, str):
                raise GitHubError("issue #%d has a comment of an unexpected shape" % n)
            comments.append(cb)
    reason = obj.get("stateReason")
    ms = obj.get("milestone")
    return {"number": n, "title": str(obj.get("title") or ""), "state": state.upper(),
            "reason": reason.upper() if isinstance(reason, str) and reason else None,
            "labels": _labels(obj), "milestone": ms if isinstance(ms, dict) else None, "body": body or "",
            "url": obj.get("url") if isinstance(obj.get("url"), str) else None, "comments": comments}


BRANCH = re.compile(r"[A-Za-z0-9._/-]{1,200}")
SHA = re.compile(r"[0-9a-f]{40}")


def changed_path(name):
    """True when `name` is a changed path as the readers of a pull request's file list accept it (the same rule as
    the broker's pr-files): a repository-relative path, a non-empty string of at most CHANGED_PATH_BYTES bytes in
    UTF-8, with no control character (U+0000 to U+001F, U+007F to U+009F), not starting with /, whose segments between
    slashes are none of: empty (no trailing / and no //), . and .. . Any other character is kept: spaces, unicode, a
    leading dash or dot, a backslash. Nothing is normalised; a path of another form is refused by the caller."""
    if not isinstance(name, str) or not name or name.startswith("/") or CONTROL.search(name):
        return False
    try:
        size = len(name.encode("utf-8"))
    except UnicodeEncodeError:     # a lone surrogate, which JSON can carry and no file name holds
        return False
    return size <= CHANGED_PATH_BYTES and all(part not in ("", ".", "..") for part in name.split("/"))


def branch_name(name):
    """A branch name this tool passes to git: the BRANCH characters, not starting with - or /, and no `..`."""
    return isinstance(name, str) and bool(BRANCH.fullmatch(name)) and not name.startswith(("-", "/")) and ".." not in name


class GitHub:
    """Every GitHub step this tool takes. Mode off: plain gh with -R <project.repo>, and git for the fetch. Mode on:
    the broker's verbs, run from the checkout (it reads the repository it registered for the checkout). Mode staged,
    or any other answer: no GitHub at all, as github-access.md › Which column applies says."""

    def __init__(self, project, env=None, broker=None):
        self.project = project
        self.env = env                                  # None: this process's environment (every subcommand but deploy)
        self.broker = broker if env is not None else find_broker()
        self.mode = self._mode()
        self.repo = project.repo() if self.mode == "off" else None
        self._default = self._default_name = None

    def _mode(self):
        if not self.broker:
            return "off"
        try:
            p = subprocess.run([self.broker, "mode"], cwd=self.project.root, env=self.env, stdin=subprocess.DEVNULL,
                               stdout=subprocess.PIPE, stderr=subprocess.PIPE, timeout=60)
        except (OSError, subprocess.SubprocessError):
            raise Stop("factory-github mode could not run, so the agent-token mode is unknown; nothing was read")
        answer = p.stdout.decode("utf-8", "replace").strip()
        if p.returncode == 0 and answer in ("off", "on"):
            return answer
        if p.returncode == 0 and answer == "staged":
            raise Stop("agent-token mode is staged: nothing may reach GitHub until it is on (runtime adapter, "
                       "\"The switch\"); nothing was read")
        raise Stop("factory-github mode gave no usable answer (%s); nothing was read"
                   % short(p.stderr.decode("utf-8", "replace") or answer))

    # The one place a command runs: `off` is the full mode-off command (gh or git), `on` the broker verb and its
    # arguments. Neither's output is printed except through short() in a message, which say()/note() redact.
    # `timeout` is for a read that must not wait GH_TIMEOUT; that one is read at the call, so a test can shorten it.
    def _run(self, off, on, what, timeout=None):
        timeout = GH_TIMEOUT if timeout is None else timeout
        argv = off if self.mode == "off" else [self.broker] + on
        tool = argv[0] if self.mode == "off" else "factory-github"
        try:
            p = subprocess.run(argv, cwd=self.project.root, env=self.env, stdin=subprocess.DEVNULL,
                               stdout=subprocess.PIPE, stderr=subprocess.PIPE, timeout=timeout)
        except FileNotFoundError:
            raise GitHubError("%s: %s is not installed" % (what, tool))
        except subprocess.TimeoutExpired:
            raise NoAnswer("%s: no answer within %d seconds" % (what, timeout))
        except (OSError, subprocess.SubprocessError):
            raise GitHubError("%s: the command did not finish" % what)
        if p.returncode != 0:
            raise GitHubError("%s failed (%s exit %d: %s)" % (what, tool, p.returncode,
                                                             short(p.stderr.decode("utf-8", "replace"))))
        return p.stdout.decode("utf-8", "replace")

    def _json(self, off, on, what):
        text = self._run(off, on, what)
        try:
            return json_total(text)
        except ValueError:
            raise GitHubError("%s: the answer is not JSON" % what)

    def _gh(self, *args):
        return ["gh"] + list(args)

    def open_issues(self):
        """Every open issue: number, title, state, labels, milestone (no body). Refused when the list may be cut."""
        data = self._json(self._gh("issue", "list", "-R", self.repo or "", "--state", "open", "--limit",
                                   str(LIST_LIMIT), "--json", "number,title,state,labels,milestone"),
                          ["issue-list", "--state", "open", "--limit", str(LIST_LIMIT)], "reading the open issues")
        if not isinstance(data, list):
            raise GitHubError("reading the open issues: the answer is not a list")
        if len(data) >= LIST_LIMIT:
            raise GitHubError("there are %d or more open issues; the board cannot be read whole" % LIST_LIMIT)
        return [_issue(i) for i in data]

    def issue(self, n, comments=False, pull=False):
        """One issue, with its body (and its comments when asked). With pull, a pull request's number is read too
        (the issue view of gh and the broker answers for it, with its url and its state: OPEN, CLOSED or MERGED)."""
        fields = "number,title,body,state,stateReason,labels,milestone,url" + (",comments" if comments else "")
        data = self._json(self._gh("issue", "view", str(n), "-R", self.repo or "", "--json", fields),
                          ["issue-view", str(n)] + (["--comments"] if comments else []), "reading issue #%d" % n)
        issue = _issue(data, need_body=True, pull=pull)
        if issue["number"] != n:
            raise GitHubError("reading issue #%d gave issue #%d" % (n, issue["number"]))
        if comments and issue["comments"] is None:
            raise GitHubError("reading issue #%d: the answer has no comments" % n)
        return issue

    def deps(self, n, kind):
        """An issue's native dependencies, kind "blocked-by" or "blocking": [(number, "OPEN"|"CLOSED")], sorted."""
        path = "blocked_by" if kind == "blocked-by" else "blocking"
        what = "reading the native %s of #%d" % ("blockers" if kind == "blocked-by" else "dependents", n)
        data = self._json(self._gh("api", "repos/%s/issues/%d/dependencies/%s?per_page=%d"
                                   % (self.repo, n, path, DEPS_PAGE)),
                          ["issue-deps", str(n), kind], what)
        if not isinstance(data, list):
            raise GitHubError("%s: the answer is not a list" % what)
        if self.mode == "off" and len(data) >= DEPS_PAGE:
            raise GitHubError("%s: %d or more, which cannot be read whole" % (what, DEPS_PAGE))
        out = set()
        for d in data:
            num, state = (d.get("number"), d.get("state")) if isinstance(d, dict) else (None, None)
            if not _int(num) or not isinstance(state, str) or state.upper() not in ("OPEN", "CLOSED"):
                raise GitHubError("%s: an entry has an unexpected shape" % what)
            out.add((num, state.upper()))
        return sorted(out)

    def merged_prs(self, n):
        """The merged pull requests a search for the issue number finds: number, mergeCommit, closingIssuesReferences.
        The search only finds candidates; Board.done() keeps a pull request only when it closes the issue itself."""
        data = self._json(self._gh("pr", "list", "-R", self.repo or "", "--state", "merged", "--search", str(n),
                                   "--limit", str(PR_LIMIT), "--json", "number,state,mergeCommit,closingIssuesReferences"),
                          ["pr-list", "--state", "merged", "--search", str(n), "--limit", str(PR_LIMIT)],
                          "reading the merged pull requests for #%d" % n)
        if not isinstance(data, list) or not all(isinstance(p, dict) for p in data):
            raise GitHubError("reading the merged pull requests for #%d: the answer is not a list" % n)
        if len(data) >= PR_LIMIT:
            raise GitHubError("the search for #%d finds %d or more merged pull requests; they cannot be read whole"
                              % (n, PR_LIMIT))
        return data

    def default_branch(self):
        """The default branch's name (github-access.md › Default branch name), read once per run."""
        if self._default_name is None:
            if self.mode == "off":
                data = self._json(self._gh("repo", "view", self.repo, "--json", "defaultBranchRef"), [],
                                  "reading the default branch")
                ref = data.get("defaultBranchRef") if isinstance(data, dict) else None
                name = ref.get("name") if isinstance(ref, dict) else None
            else:
                name = self._run([], ["default-branch"], "reading the default branch").strip()
            if not branch_name(name):
                raise GitHubError("reading the default branch: the answer is not a branch name")
            self._default_name = name
        return self._default_name

    def branch_head(self, name):
        """The commit that branch `name` is at on GitHub (mode off only)."""
        what = "reading the head of %s" % name
        data = self._json(self._gh("api", "repos/%s/git/ref/heads/%s" % (self.repo, name)), [], what)
        sha = data["object"].get("sha") if isinstance(data, dict) and isinstance(data.get("object"), dict) else None
        if not isinstance(sha, str) or not SHA.fullmatch(sha):
            raise GitHubError("%s: the answer is not a full commit SHA" % what)
        return sha

    def repo_name(self, name):
        """What GitHub calls the repository `name` (owner/name) now; it follows a former name (mode off only)."""
        what = "reading what GitHub calls %s" % name
        data = self._json(self._gh("repo", "view", name, "--json", "nameWithOwner"), [], what)
        now = data.get("nameWithOwner") if isinstance(data, dict) else None
        if not isinstance(now, str) or not re.fullmatch(r"[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+", now):
            raise GitHubError("%s: the answer is not owner/name" % what)
        return now

    def default_ref(self):
        """origin/<default branch>, after one fetch per run (github-access.md › Default branch name, Fetch)."""
        if self._default is None:
            name = self.default_branch()
            self._run(["git", "fetch", "origin"], ["fetch"], "fetching origin")
            self._default = "origin/" + name
        return self._default

    def on_default(self, sha):
        """True when the commit is on origin/<default>, False when it is not; an error when git cannot tell."""
        ref = self.default_ref()
        try:
            p = subprocess.run(["git", "merge-base", "--is-ancestor", sha, ref], cwd=self.project.root,
                               stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL,
                               timeout=60)
        except (OSError, subprocess.SubprocessError):
            raise GitHubError("git cannot tell whether %s is on %s" % (sha[:12], ref))
        if p.returncode in (0, 1):
            return p.returncode == 0
        raise GitHubError("git cannot tell whether %s is on %s (is the commit fetched?)" % (sha[:12], ref))

    def edit_labels(self, n, add, remove):
        """Add and remove labels on #n. NoAnswer when the step ran out of time: the edit may have taken."""
        off = self._gh("issue", "edit", str(n), "-R", self.repo or "")
        on = ["issue-labels", str(n)]
        for label in add:
            off += ["--add-label", label]
            on += ["--add", label]
        for label in remove:
            off += ["--remove-label", label]
            on += ["--remove", label]
        self._run(off, on, "changing the labels of #%d" % n)

    def _post(self, off, on, text, what):
        """Run a comment step with the text in a private file, appended to both commands as --body-file <path>."""
        folder = _private_temp()
        try:
            path = os.path.join(folder, "comment.md")
            with open(path, "w", encoding="utf-8") as f:
                f.write(text)
            return self._run(off + ["--body-file", path], on + ["--body-file", path], what)
        finally:
            shutil.rmtree(folder, ignore_errors=True)

    def comment(self, n, text):
        return self._post(self._gh("issue", "comment", str(n), "-R", self.repo or ""), ["issue-comment", str(n)], text,
                   "commenting on #%d" % n)

    def pr(self, n, draft=False):
        """One pull request: number, state (OPEN, CLOSED or MERGED), head (headRefOid), branch (headRefName), base
        (baseRefName), and its head repository as GitHub gives it: fork (isCrossRepository), owner/name (headRepository
        and headRepositoryOwner) or None for each the answer does not hold (plain gh is asked for both and must give
        them; the broker's pr-view gives both too, an older broker neither), and files: the paths of its changed files,
        as merge-gate.md rule 2 › "Which checks" reads them (`files`; a rename is its new path only; each one, the
        first list's too, a changed path within the byte bounds, else the whole answer is refused). Both modes must
        give the list, and it must hold changedFiles paths: gh asks GitHub for the first 100 files only, so a longer
        list is cut short. Both modes then read the whole list page by page (pr_files: plain gh, or the broker's
        pr-files), with the same checks; a list that still falls short is refused, never used. With draft, also
        whether it is a draft (isDraft, which both modes must give)."""
        what = "reading pull request #%d" % n
        data = self._json(self._gh("pr", "view", str(n), "-R", self.repo or "", "--json",
                                   "number,state,headRefOid,headRefName,baseRefName,isCrossRepository,headRepository,"
                                   "headRepositoryOwner,files,changedFiles" + (",isDraft" if draft else "")),
                          ["pr-view", str(n)], what)
        out = self.pr_head_of(data, n, what)
        files, count = data.get("files"), data.get("changedFiles")
        if not isinstance(files, list) or not isinstance(count, int) or isinstance(count, bool) or count < 0:
            raise GitHubError("%s: the answer has no list of changed files and their count (files, changedFiles)%s"
                              % (what, "; this factory-github is older than factory verify needs, update it"
                                 if self.mode == "on" else ""))
        # Every path, the first ones too, follows the readers' path rule (changed_path): a path of another form
        # refuses the whole answer, unchanged, before anything uses it.
        paths, total = [], 0
        for f in files:
            p = f.get("path") if isinstance(f, dict) else None
            total = self._changed_path(p, total, "a changed file in the answer", what)
            paths.append(p)
        if len(paths) != count and count > GH_PR_FILES and len(paths) <= GH_PR_FILES:
            paths = self.pr_files(n, count, paths)
        if len(paths) != count:
            raise GitHubError("%s: the answer lists %d changed files of the %d the pull request has; an incomplete "
                              "list never selects the checks" % (what, len(paths), count))
        out["files"] = paths
        if draft:
            if not isinstance(data.get("isDraft"), bool):
                raise GitHubError("%s: the answer does not say whether it is a draft (isDraft)" % what)
            out["draft"] = data["isDraft"]
        return out

    def pr_head(self, n):
        """What decides whether a pull request's head may run here (pr_head_of()), without its changed files."""
        what = "reading pull request #%d" % n
        data = self._json(self._gh("pr", "view", str(n), "-R", self.repo or "", "--json",
                                   "number,state,headRefOid,headRefName,baseRefName,isCrossRepository,headRepository,"
                                   "headRepositoryOwner"), ["pr-view", str(n)], what)
        return self.pr_head_of(data, n, what)

    def pr_head_of(self, data, n, what):
        """The checked head of pull request n in an answer of gh pr view or the broker's pr-view: number, state, head,
        branch, base, fork and head_repo, as pr() describes them."""
        if not isinstance(data, dict) or data.get("number") != n:
            raise GitHubError("%s: the answer is not that pull request" % what)
        state, head = data.get("state"), data.get("headRefOid")
        if not isinstance(state, str) or state.upper() not in ("OPEN", "CLOSED", "MERGED"):
            raise GitHubError("%s: no open, closed or merged state in the answer" % what)
        if not isinstance(head, str) or not SHA.fullmatch(head):
            raise GitHubError("%s: the head is not a full commit SHA" % what)
        for key in ("baseRefName", "headRefName"):
            if not branch_name(data.get(key)):
                raise GitHubError("%s: %s is not a branch name" % (what, key))
        fork = data.get("isCrossRepository")
        if fork is not None and not isinstance(fork, bool):
            raise GitHubError("%s: isCrossRepository is not true or false" % what)
        repo = None
        if "headRepository" in data or "headRepositoryOwner" in data:
            hr, ho = data.get("headRepository"), data.get("headRepositoryOwner")
            name = hr.get("name") if isinstance(hr, dict) else None
            owner = ho.get("login") if isinstance(ho, dict) else None
            repo = "%s/%s" % (owner, name) if isinstance(owner, str) and isinstance(name, str) else ""
        if self.mode == "off" and (fork is None or repo is None):
            raise GitHubError("%s: the answer does not say which repository the head is in" % what)
        return {"number": n, "state": state.upper(), "head": head, "branch": data["headRefName"],
                "base": data["baseRefName"], "fork": fork, "head_repo": repo}

    def pr_files(self, n, count, first):
        """Every changed file of #n, read page by page through the REST API (pulls/<n>/files, 100 a page, `filename`:
        a rename is its new path only, as gh's `files` gives it): plain gh in mode off, the broker's pr-files in mode
        on (which reads the same pages, refuses any other shape, and gives files and capped). `count` is changedFiles
        and `first` the paths the pull request read gave. In both modes it is refused, never cut, when GitHub cannot
        list them all (more than PR_FILES_PAGES pages), when a page or the broker's answer is not a list of files with
        paths, when a path is not of the accepted form (changed_path) or the paths exceed the byte bounds, when the
        broker's answer has a key other than files and capped or a capped that does not fit its count, when the list
        is still short after the last page, when a path comes twice, or when the first paths are not all in it (the
        pull request changed between the reads). A head that moves after these reads is caught
        where the head is fetched and compared."""
        what = "reading the changed files of pull request #%d" % n
        if count > PR_FILES_PAGES * 100:
            raise GitHubError("%s: it has %d changed files and GitHub lists at most %d, so the list cannot be read "
                              "whole; an incomplete list never selects the checks" % (what, count, PR_FILES_PAGES * 100))
        paths = self._pr_files_on(n, what) if self.mode == "on" else self._pr_files_off(n, count, what)
        if len(paths) != count:
            raise GitHubError("%s: the list holds %d changed files of the %d the pull request has; an incomplete list "
                              "never selects the checks" % (what, len(paths), count))
        if len(set(paths)) != len(paths) or not set(first) <= set(paths):
            raise GitHubError("%s: the list does not match the first files the pull request's own read gave (gh pr "
                              "view, or factory-github pr-view): the pull request changed between the reads; run it "
                              "again" % what)
        return paths

    def _pr_files_on(self, n, what):
        """Mode on: the broker's pr-files answer, checked again here: exactly {"files": [path, ...], "capped": bool},
        every path a changed path within the byte bounds, and capped true exactly when the list holds GitHub's limit
        of PR_FILES_PAGES full pages (the broker says capped when all of them were full, and only then)."""
        data = self._json([], ["pr-files", str(n)], what)
        if not isinstance(data, dict) or set(data) != {"files", "capped"} or not isinstance(data["files"], list) \
                or not isinstance(data["capped"], bool):
            raise GitHubError("%s: factory-github's answer does not have exactly the keys files (a list) and capped "
                              "(true or false)" % what)
        paths, total = [], 0
        for p in data["files"]:
            total = self._changed_path(p, total, "a changed file in factory-github's answer", what)
            paths.append(p)
        if data["capped"] != (len(paths) == PR_FILES_PAGES * 100):
            raise GitHubError("%s: factory-github's answer says capped is %s with %d files; it is true only when "
                              "GitHub's limit of %d files was reached" % (what, "true" if data["capped"] else "false",
                                                                          len(paths), PR_FILES_PAGES * 100))
        return paths

    def _pr_files_off(self, n, count, what):
        """Mode off: the REST pages with plain gh, until a page is not full or `count` paths are read. Each filename
        must be a changed path within the byte bounds, checked before it is added."""
        paths, total = [], 0
        for page in range(1, PR_FILES_PAGES + 1):
            batch = self._json(self._gh("api", "-H", "Accept: application/vnd.github+json",
                                        "repos/%s/pulls/%d/files?per_page=100&page=%d" % (self.repo, n, page)), [],
                               what)
            if not isinstance(batch, list):
                raise GitHubError("%s: page %d is not a list" % (what, page))
            for f in batch:
                p = f.get("filename") if isinstance(f, dict) else None
                total = self._changed_path(p, total, "a changed file on page %d" % page, what)
                paths.append(p)
            if len(batch) < 100 or len(paths) >= count:
                break
        return paths

    @staticmethod
    def _changed_path(p, total, where, what):
        """The bytes read so far plus p's, when p is a changed path (changed_path) and the sum stays within
        CHANGED_FILES_BYTES; else an error naming `where`, never the value."""
        if not isinstance(p, str) or not p:
            raise GitHubError("%s: %s has no path" % (what, where))
        if not changed_path(p):
            raise GitHubError("%s: %s has no path of the accepted form (repository-relative, at most %d bytes, no "
                              "leading /, no empty, . or .. segment, no control character)"
                              % (what, where, CHANGED_PATH_BYTES))
        total += len(p.encode("utf-8"))
        if total > CHANGED_FILES_BYTES:
            raise GitHubError("%s: the changed files' paths hold more than %d bytes in all" % (what, CHANGED_FILES_BYTES))
        return total

    def fetch_pr(self, n):
        """Fetch origin's branches and the pull request's head as origin/pr/<n> (github-access.md › Fetch a PR's head;
        mode off fetches the same refs with plain git)."""
        self._run(["git", "fetch", "--no-tags", "origin", "+refs/heads/*:refs/remotes/origin/*",
                   "+refs/pull/%d/head:refs/remotes/origin/pr/%d" % (n, n)], ["fetch", "--pr", str(n)],
                  "fetching pull request #%d" % n)

    def fetch_branch(self, name):
        """Bring origin/<name> up to date: plain git names the branch in its refspec, so the checkout's own fetch
        settings cannot leave it out; the broker's fetch uses them (heads() then tells whether it did)."""
        self._run(["git", "fetch", "--no-tags", "origin", "+refs/heads/%s:refs/remotes/origin/%s" % (name, name)],
                  ["fetch"], "fetching origin/%s" % name)

    def heads(self):
        """origin's branches as origin itself lists them now (github-access.md › List remote branches): name -> SHA.
        A line of another shape refuses the whole answer."""
        text = self._run(["git", "ls-remote", "--heads", "origin"], ["ls-remote"], "listing origin's branches")
        out = {}
        for ln in text.splitlines():
            m = re.fullmatch(r"([0-9a-f]{40})\trefs/heads/(.+)", ln)
            if not m:
                raise GitHubError("listing origin's branches: a line of an unexpected shape")
            out[m.group(2)] = m.group(1)
        return out

    def pr_comment(self, n, text):
        """Comment on a pull request; returns what gh or the broker printed (the comment's address)."""
        return self._post(self._gh("pr", "comment", str(n), "-R", self.repo or ""), ["pr-comment", str(n)], text,
                          "commenting on pull request #%d" % n)


def _private_temp():
    """A new private folder: in the session temp folder when it exists (the broker accepts files there), else TMPDIR."""
    session = os.path.realpath("/tmp/claude-%d" % os.getuid())
    return tempfile.mkdtemp(prefix="factory-", dir=session if os.path.isdir(session) else None)


# --- the emergency stop ---------------------------------------------------------------------------------------------

def is_paused(project, github, env=None):
    """factory-pause status, next to this file: False on exit 0, True on 3 (paused). Anything else (cannot tell) is
    tried once more, as the hook does, and refuses when the second read cannot tell either.
    `env`: the environment it runs in (None: this process's)."""
    tool = os.path.join(HERE, "factory-pause")
    if not os.path.isfile(tool):
        raise Stop("factory-pause is missing next to factory; cannot tell whether the factory is paused, so nothing "
                   "changed (restore the core files with factory update)", 3)
    argv = ["sh", tool, "status", "-q"] + (["-R", github.repo] if github.mode == "off" else [])
    rc = 1
    for _ in range(2):
        try:
            rc = subprocess.run(argv, cwd=project.root, env=env, stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL,
                                stderr=subprocess.DEVNULL, timeout=GH_TIMEOUT).returncode
        except (OSError, subprocess.SubprocessError):
            rc = 1
        if rc in (0, 3):
            break
    if rc not in (0, 3):
        raise Stop("cannot tell whether the factory is paused (run factory pause status for the reason), so it counts "
                   "as paused; nothing changed", 3)
    return rc == 3


def require_not_paused(project, github, env=None):
    """The emergency stop: refuses while the factory is paused, or when is_paused() cannot tell."""
    if is_paused(project, github, env):
        raise Stop("the factory is paused (factory:paused on the status issue); nothing changed", 3)


# --- the board: labels, "Blocked by", done, owned paths, order --------------------------------------------------------

STATUS_LABELS = ("status:blocked", "status:ready", "status:in-progress", "status:in-review", "status:needs-human")
EPIC_LABEL = "type:epic"
CLAIMED = ("status:in-progress", "status:in-review")
TIERS = ("tier:deep", "tier:standard", "tier:light")

# "Blocked by" (reference/board.md › Follow-ups): one line, `Blocked by: #A, #B` or `Blocked by: none`.
# The candidate pattern only finds lines that look like one; the strict grammar below decides. Accepted:
#   Blocked by: none          **Blocked by:** none          **Blocked by**: none          (none or None)
#   Blocked by: #12           Blocked by: #12, #15          Blocked by: #149 (the dispatcher), #150
#   Blocked by: none (a decision, see the spec)
# Each entry is #<number>, optionally followed by one space and a note in parentheses without parentheses inside;
# `none` takes the same note and nothing else. The number is an issue's or a pull request's.
# Anything else on a candidate line (another repository, "and", a missing #, a trailing comma, a note with a comma
# inside its parentheses, anything but a note after none) makes the line unreadable, and an unreadable line, or two
# candidate lines, count as blocked.
BLOCKED_CANDIDATE = re.compile(r"^[\s>*_#-]*blocked[\s_*-]*by\b", re.IGNORECASE)
BLOCKED_LINE = re.compile(r"(?:\*\*Blocked by:\*\*|\*\*Blocked by\*\*:|Blocked by:) (.*\S)")
BLOCKED_ITEM = re.compile(r"#([1-9][0-9]{0,9})(?: \([^()]*\))?")
BLOCKED_NONE = re.compile(r"(?:none|None)(?: \([^()]*\))?")


def parse_blocked_by(body):
    """(kind, numbers, problem): kind is "none", "list", "missing" (no such line) or "unreadable" (problem says why)."""
    found = [(i + 1, ln.strip()) for i, ln in enumerate((body or "").splitlines()) if BLOCKED_CANDIDATE.match(ln)]
    if not found:
        return "missing", [], None
    if len(found) > 1:
        return "unreadable", [], "several \"Blocked by\" lines (lines %s)" % ", ".join(str(n) for n, _ in found)
    lineno, text = found[0]
    m = BLOCKED_LINE.fullmatch(text)
    if not m:
        return "unreadable", [], "line %d is not \"Blocked by: #A, #B\" or \"Blocked by: none\"" % lineno
    value = m.group(1)
    if BLOCKED_NONE.fullmatch(value):
        return "none", [], None
    numbers = []
    for item in value.split(","):
        im = BLOCKED_ITEM.fullmatch(item.strip())
        if not im:
            return "unreadable", [], "line %d has an entry that is not #<number>: %s" % (lineno, _quote(item.strip()))
        if int(im.group(1)) not in numbers:
            numbers.append(int(im.group(1)))
    return "list", numbers, None


def _quote(s, limit=40):
    s = s if len(s) <= limit else s[:limit] + "..."
    return '"%s"' % s


# "Done" for a closed blocker (reference/board.md › Unblock). A blocker counts as done when:
#   1. a merged pull request closes it (its closingIssuesReferences names this issue, in this repository) and that
#      pull request's merge commit is on origin/<default branch> after a fetch; or, when no merged pull request closes
#      it (a decision, an agent:human task),
#   2. its closing comment says it is done: the issue's last comment, whose first non-empty line is "Done" as a word
#      ("Done", "Done.", "Done: decided in #7", "Done - see the spec"), optionally after "🤖 Lead: " or "🤖 Solo: ".
# Not done, with the reason named: closed as not planned or as a duplicate (gh's stateReason; the broker does not give
# it, so in agent-token mode on such an issue is judged by 1 and 2 alone), a merged pull request whose merge commit is
# not on the default branch, or neither 1 nor 2. Evidence that cannot be read (the issue, its comments, the search,
# the default branch, the fetch, git) is "cannot tell", which blocks like not done.
# A number that is a pull request (its address says /pull/) is judged by its own state instead: done only when it is
# merged and its merge commit is on origin/<default branch> after the same fetch; open is open, closed without a
# merge is not done, and each says that it is a pull request. A closing comment never makes a pull request done.
DONE_COMMENT = re.compile(r"(?:🤖 (?:Lead|Solo): )?Done(?:$|[\s.:,;!\-–—])")
ISSUE_URL = re.compile(r"https://[^/\s]+/([A-Za-z0-9_.-]+)/([A-Za-z0-9_.-]+)/issues/([1-9][0-9]*)")
PULL_URL = re.compile(r"https://[^/\s]+/[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+/pull/([1-9][0-9]*)")


def done_comment(comments):
    if not comments:
        return False
    lines = [ln.strip() for ln in comments[-1].splitlines() if ln.strip()]
    return bool(lines) and bool(DONE_COMMENT.match(lines[0]))


def closes(pr, n, url):
    """True when the pull request's closingIssuesReferences names issue n of the repository in its url."""
    m = ISSUE_URL.fullmatch(url or "")
    if not m or int(m.group(3)) != n:
        return False
    owner, name = m.group(1).lower(), m.group(2).lower()
    for ref in pr.get("closingIssuesReferences") or []:
        if not isinstance(ref, dict) or ref.get("number") != n:
            continue
        if isinstance(ref.get("url"), str):
            if ref["url"].lower() == url.lower():
                return True
            continue
        repo = ref.get("repository") if isinstance(ref.get("repository"), dict) else {}
        own = repo.get("owner") if isinstance(repo.get("owner"), dict) else {}
        if str(repo.get("name", "")).lower() == name and str(own.get("login", "")).lower() == owner:
            return True
    return False


OWNED_HEADING = re.compile(r"^\s*(?:#{1,6}\s*|\*\*)?owned paths\b", re.IGNORECASE)
ANY_HEADING = re.compile(r"^\s*(?:#{1,6}\s|\*\*[^*]+\*\*\s*$)")
# The closing "Plan: ..." line of an issue body (plain, "**Plan:**" or "**Plan**:"): its code spans are not owned paths.
PLAN_LINE = re.compile(r"^\s*(?:\*\*|__)?plan\s*(?:\*\*|__)?\s*:", re.IGNORECASE)


def owned_paths(body):
    """The issue's owned paths, for display only (board.md › Owned paths): the code spans, else the list items, under
    its "Owned paths" heading up to the next heading or a "Plan:" line. None when it has no such heading."""
    lines = (body or "").splitlines()
    for i, ln in enumerate(lines):
        if OWNED_HEADING.match(ln):
            section = []
            rest = re.sub(OWNED_HEADING, "", ln, count=1).strip(" :*")
            if rest:
                section.append(rest)
            for nxt in lines[i + 1:]:
                if ANY_HEADING.match(nxt) or PLAN_LINE.match(nxt):
                    break
                section.append(nxt)
            text = "\n".join(section)
            spans = re.findall(r"`([^`\n]+)`", text)
            if spans:
                return spans
            items = [re.sub(r"^\s*[-*+]\s+", "", s).strip() for s in section if re.match(r"^\s*[-*+]\s+\S", s)]
            return items
    return None


def labels_of(issue):
    return set(issue["labels"])


def tiers_of(issue):
    return sorted(t for t in labels_of(issue) if t in TIERS)


def status_of(issue):
    return sorted(s for s in labels_of(issue) if s in STATUS_LABELS)


PRIORITY = re.compile(r"priority:P([0-9])")


def priority_of(issue):
    ps = [int(m.group(1)) for m in (PRIORITY.fullmatch(lb) for lb in issue["labels"]) if m]
    return min(ps) if ps else None


class Board:
    """Blockers and their evidence, read once per run: each blocker's state and "done" evidence is cached, so one run
    judges every issue by the same reads. A fresh Board reads everything again (claim's re-check before its write)."""

    def __init__(self, github):
        self.github = github
        self.cache = {}
        self.pulls = set()   # the blockers read so far whose number is a pull request's

    def done(self, n):
        """("done" | "open" | "not done" | "cannot tell", why) for blocker n."""
        if n not in self.cache:
            self.cache[n] = self._done(n)
        return self.cache[n]

    def _done(self, n):
        # Always a fresh read (cached for the run by done()): a blocker that was open in the list may have closed
        # since, and the list is never the evidence for a decision (review of #169).
        try:
            issue = self.github.issue(n, comments=True, pull=True)
        except GitHubError as e:
            return "cannot tell", str(e)
        pm = PULL_URL.fullmatch(issue["url"] or "")
        if pm and int(pm.group(1)) == n:
            self.pulls.add(n)
            return self._pull_done(n, issue)
        if issue["state"] == "MERGED":
            return "cannot tell", "it reads as merged but its address is not a pull request's"
        if issue["state"] == "OPEN":
            return "open", "open"
        if issue["reason"] in ("NOT_PLANNED", "DUPLICATE"):
            return "not done", "closed as %s" % ("not planned" if issue["reason"] == "NOT_PLANNED" else "a duplicate")
        if not ISSUE_URL.fullmatch(issue["url"] or ""):
            return "cannot tell", "its address is missing from the answer, so no pull request can be matched to it"
        try:
            prs = [p for p in self.github.merged_prs(n) if closes(p, n, issue["url"])]
        except GitHubError as e:
            return "cannot tell", str(e)
        if prs:
            missing = []
            for p in sorted(prs, key=lambda p: p.get("number") if _int(p.get("number")) else 0):
                mc = p.get("mergeCommit") if isinstance(p.get("mergeCommit"), dict) else {}
                sha, pn = mc.get("oid"), p.get("number")
                if not isinstance(sha, str) or not SHA.fullmatch(sha) or not _int(pn):
                    return "cannot tell", "a merged pull request that closes it has no readable merge commit"
                try:
                    if self.github.on_default(sha):
                        return "done", "merged in PR #%d" % pn
                except GitHubError as e:
                    return "cannot tell", str(e)
                missing.append("#%d" % pn)
            return "not done", "merged PR %s is not on %s" % (", ".join(missing), self.github.default_ref())
        if done_comment(issue["comments"]):
            return "done", "its closing comment says done"
        return "not done", "closed without a merged pull request that closes it or a closing comment that says done"

    def _pull_done(self, n, issue):
        """A blocker whose number is a pull request: done only when merged and its merge commit is on the default
        branch after the fetch. The issue read gave its state (OPEN, CLOSED or MERGED); the merge commit comes from
        the merged-pull-request search, which finds the pull request by its own number (same read in both modes)."""
        if issue["state"] == "OPEN":
            return "open", "open, not merged"
        if issue["state"] == "CLOSED":
            return "not done", "closed without a merge"
        try:
            found = [p for p in self.github.merged_prs(n) if p.get("number") == n]
        except GitHubError as e:
            return "cannot tell", str(e)
        mc = found[0].get("mergeCommit") if found and isinstance(found[0].get("mergeCommit"), dict) else {}
        sha = mc.get("oid")
        if not isinstance(sha, str) or not SHA.fullmatch(sha):
            return "cannot tell", "it is merged but its merge commit cannot be read"
        try:
            if self.github.on_default(sha):
                return "done", "merged pull request, its merge commit is on %s" % self.github.default_ref()
            return "not done", "merged, but its merge commit is not on %s" % self.github.default_ref()
        except GitHubError as e:
            return "cannot tell", str(e)

    def check(self, issue, require_line, native=None):
        """The blocker check of one issue (board.md › Unblock): the "Blocked by" line and the native blockers
        (`native`, or read now), each blocker judged by done(). free only when the line reads (or, with require_line
        False, is missing), the native blockers read, and every blocker of both is done."""
        kind, numbers, problem = parse_blocked_by(issue["body"])
        problems, notes = [], []
        if kind == "unreadable":
            problems.append("its \"Blocked by\" line cannot be read: %s" % problem)
        if native is None:
            try:
                native = self.github.deps(issue["number"], "blocked-by")
            except GitHubError as e:
                problems.append("its native blockers cannot be read: %s" % e)
                native = []
        if kind == "missing" and require_line and not native and not problems:
            problems.append("it has no \"Blocked by\" line and no native blockers, so what it waits for is unknown")
        line_set, native_set = set(numbers), {num for num, _ in native}
        if kind in ("list", "none") and native and line_set != native_set:
            notes.append("the \"Blocked by\" line and the native blockers differ (line: %s; native: %s); fix the "
                         "native links (board.md › Unblock)" % (_nums(sorted(line_set)) or "none",
                                                                 _nums(sorted(native_set))))
        open_, waiting, done = [], [], []
        for num in sorted(line_set | native_set):
            st, why = self.done(num)
            if st == "done":
                done.append((num, why))
            elif st == "open":
                open_.append(num)
            else:
                waiting.append((num, st, why))
        return {"free": not problems and not open_ and not waiting, "open": open_, "waiting": waiting,
                "problems": problems, "done": done, "notes": notes, "native": native, "line": numbers,
                "pulls": sorted(self.pulls & (line_set | native_set))}


def _nums(numbers):
    return ", ".join("#%d" % n for n in numbers)


def why_blocked(result):
    parts = list(result["problems"])
    pulls = result.get("pulls", [])
    issues_open = [n for n in result["open"] if n not in pulls]
    if issues_open:
        parts.append("open blocker%s %s" % ("s" if len(issues_open) > 1 else "", _nums(issues_open)))
    for n in result["open"]:
        if n in pulls:
            parts.append("#%d is an open pull request, not merged" % n)
    for num, st, why in result["waiting"]:
        if st != "not done":
            parts.append("whether #%d is done cannot be read: %s" % (num, why))
        elif num in pulls:
            parts.append("#%d is a pull request, not done: %s" % (num, why))
        else:
            parts.append("#%d is closed but not done: %s" % (num, why))
    return "; ".join(parts)


def done_text(result):
    return ", ".join("#%d (%s)" % (n, why) for n, why in result["done"]) or "none"


def guarded_move(github, n, seen, remove, add, require_line):
    """The label move of claim and unblock --apply. `seen` is the first read of #n and its blocker check. Re-read the
    issue and its native blockers; refuse (Stop 3) when the state, the labels, the body or the native blockers changed;
    else judge every blocker again from fresh reads and refuse when one is no longer done; then change the labels, read
    the issue back and fail (Stop 1) when the change did not take. An edit that ran out of time with no answer may
    have taken: the one read back decides, and when it fails or shows the old labels the move is Unconfirmed, never
    "not moved". GitHub has no compare-and-set on labels; the window left is the time between the last read and the
    write."""
    first, result = seen
    now = github.issue(n)
    native = github.deps(n, "blocked-by")
    changed = sorted(labels_of(now) ^ labels_of(first))
    if now["state"] != first["state"]:
        changed.append("state")
    if now["body"] != first["body"]:
        changed.append("body")
    if native != result["native"]:
        changed.append("native blockers")
    if now.get("state", "OPEN") != "OPEN":
        changed.append("closed")
    missing = sorted(set(remove) - labels_of(now))
    if missing:
        changed.append("no longer " + ", ".join(missing))   # a move only from the state it was decided on
    if changed:
        raise Stop("#%d changed between the read and the write (%s); nothing changed. Read the board again" %
                   (n, ", ".join(changed)), 3)
    again = Board(github).check(now, require_line, native=native)
    if not again["free"]:
        raise Stop("#%d: a blocker changed right before the write (%s); nothing changed" % (n, why_blocked(again)), 3)
    no_answer = None
    try:
        github.edit_labels(n, add, remove)
    except NoAnswer as e:
        no_answer = e   # no answer either way: the edit may have reached GitHub, so the read back decides
    try:
        after = labels_of(github.issue(n))
    except GitHubError as e:
        # The edit was sent; only the read-back failed. Never report that as "not moved", and never as a verified
        # move either.
        raise Unconfirmed("#%d: the label edit was sent%s, but reading the issue back failed (%s); check the issue "
                          "by hand" % (n, " and got no answer (%s)" % no_answer if no_answer else "", e))
    if not set(add) <= after or after & set(remove):
        if no_answer:
            raise Unconfirmed("#%d: the label edit was sent and got no answer (%s); the issue read back does not "
                              "show the change yet (labels now: %s), but it may still take; check the issue by hand"
                              % (n, no_answer, ", ".join(sorted(after)) or "none"))
        raise Stop("#%d: the label change did not take (labels now: %s); check the issue by hand" %
                   (n, ", ".join(sorted(after)) or "none"))
    return again


# --- the pick order (factory-lead › Picking work) ---------------------------------------------------------------------

# Rule 1, "jumps the queue". Readable from the board: the fix for a red default branch or nightly (RED_FIX, the label
# the lead sets when it files that fix), a priority:P0 issue, and a failed release's bug (priority:P1, its body starting
# with the deploy recipes' marker line). The red-branch fix comes first of the three, as the rule lists it.
RED_FIX = "incident:red-branch"
RELEASE_BUG = re.compile(r"<!-- factory-deploy-failed:\S+ -->")
ORDER_NOTE = ("Order: factory-lead › Picking work, rules 1-3. Rule 1 here reads " + RED_FIX + " (the fix for a red "
              "default branch or nightly, first of all), priority:P0 and failed-release bugs (priority:P1 with the "
              "deploy recipes' factory-deploy-failed marker); a red-branch fix filed without " + RED_FIX + " is not "
              "recognized: add the label. Rule 4 (small docs or spike issues filling a free slot) is the lead's call.")


def jumps_queue(issue):
    labels = labels_of(issue)
    if RED_FIX in labels:
        return RED_FIX
    if "priority:P0" in labels:
        return "priority:P0"
    first = next((ln.strip() for ln in issue["body"].splitlines() if ln.strip()), "")
    if "priority:P1" in labels and RELEASE_BUG.fullmatch(first):
        return "failed release, priority:P1"
    return None


def milestone_key(issue):
    ms = issue["milestone"]
    if not ms:
        return (2, "", 0)
    due = ms.get("dueOn") or ms.get("due_on")
    num = ms.get("number") if _int(ms.get("number")) else 0
    return (0, str(due), num) if due else (1, "", num)


def milestone_text(issue):
    ms = issue["milestone"]
    if not ms:
        return "none"
    due = ms.get("dueOn") or ms.get("due_on")
    return "%s%s" % (ms.get("title") or "?", " (due %s)" % str(due)[:10] if due else "")


def dependents_graph(github, full, checks, starts, open_numbers):
    """blocker -> open issues that wait on it: the "Blocked by" lines of every issue read, the native blockers of
    every issue checked, and the native `blocking` list of each start and of every open issue reached from one."""
    graph = {}
    for n, issue in full.items():
        for b in parse_blocked_by(issue["body"])[1]:
            graph.setdefault(b, set()).add(n)
    for n, result in checks.items():
        for b, _ in result["native"]:
            graph.setdefault(b, set()).add(n)
    todo, seen = list(starts), set()
    if todo:
        PROGRESS.step("reading which open issues wait on the %d that can start" % len(todo))
    while todo:
        x = todo.pop()
        if x in seen:
            continue
        seen.add(x)
        for d, st in github.deps(x, "blocking"):
            if st == "OPEN":
                graph.setdefault(x, set()).add(d)
        todo.extend(d for d in graph.get(x, ()) if d in open_numbers)
    return {b: {d for d in ds if d in open_numbers} for b, ds in graph.items()}


def critical_path(graph, n):
    """How many open issues wait on n, counted through (each once)."""
    seen, todo = set(), [n]
    while todo:
        for d in graph.get(todo.pop(), ()):
            if d not in seen and d != n:
                seen.add(d)
                todo.append(d)
    return len(seen)


# --- the board read shared by ready and unblock --------------------------------------------------------------------

def selected(issue, which):
    """The board's selection: an open issue carrying a status in `which` that nobody has claimed."""
    return (issue.get("state", "OPEN") == "OPEN" and bool(set(status_of(issue)) & set(which))
            and not labels_of(issue) & set(CLAIMED))


def read_board(github, which):
    """The open issues, the bodies of those carrying a status in `which`, and each one's blocker check. The detailed
    read is selected again: an issue claimed, closed or moved between the list and that read is left out and named
    in `changed`, never judged from a state it no longer has."""
    PROGRESS.step("reading the open issues")
    issues = github.open_issues()
    open_numbers = {i["number"] for i in issues}
    board = Board(github)
    full, checks, changed = {}, {}, []
    picked = [i for i in issues if selected(i, which)]
    for k, i in enumerate(picked, 1):
        PROGRESS.count("reading %d issue%s" % (len(picked), "" if len(picked) == 1 else "s"), k, len(picked))
        detail = github.issue(i["number"])
        if selected(detail, which):
            full[i["number"]] = detail
        else:
            changed.append(i["number"])
    for k, (n, issue) in enumerate(full.items(), 1):
        PROGRESS.count("checking the blockers of %d issue%s" % (len(full), "" if len(full) == 1 else "s"), k, len(full))
        checks[n] = board.check(issue, require_line="status:blocked" in labels_of(issue))
    return open_numbers, full, checks, changed


def _parse_flags(args, allowed, usage):
    flags = set()
    for a in args:
        if a in ("-h", "--help"):
            say(usage)
            raise Stop("", 0)
        if a not in allowed:
            raise Stop("unknown argument (not shown); usage: %s" % usage, 64)
        flags.add(a)
    return flags


# --- status ----------------------------------------------------------------------------------------------------------
# factory status [--dry-run] [--note "<section>: <text>"]...
# The status update of core/skills/factory-lead/references/handoff-and-status.md › Status issue, built from fixed board
# queries only: the open issues and their labels and milestones, the detailed read of the issues whose line needs more
# (blocked: the "Blocked by" line and the blocker check; in progress: the latest "started" comment), the open and the
# recently merged pull requests, their comments (review markers, fix-round reports), and the status issue's own labels
# and comments (factory:paused, open back-off records). A line the board cannot know (a gate with its recommended
# answer, a temporary rule) comes only from --note, into the section it names; nothing is invented.
#   - The update passes the page's validator (validate_status: the same checks as its shell snippet, with its own fresh
#     queries) before anything is posted. The status issue itself is the one open issue it does not name: the page
#     calls that the known, deliberate exception. A failed query is exit 1, a refused check exit 3; both post nothing.
#   - Fix rounds per merged pull request are counted from the pull request's comments, as model-policy.md rule 3 defines
#     a round: one fix-round report, a builder's `### Fix round <n> (review of …)`, the lead's `### Fix round <n>
#     (lead)` or an adaptation round's `### Fix round <n> (adaptation: …)`. A paused report has no such heading and
#     does not count. This count includes adaptation rounds, which rule 3 leaves out of the escalation count.
#   - Model fit (model-policy.md rule 6): the "Model fit:" lines of the reports and reviews on the same merged pull
#     requests, outside fenced blocks and HTML comments, counted per work kind, role and tier, by verdict. A line that
#     starts like one but is not exactly in the policy's form is counted as not parsed, with its pull request; its
#     kind or verdict is never guessed.
#   - An issue whose line needs a detailed read is placed by that read (re-selected), never by the list: one that was
#     claimed, moved or closed in between lands where it is now, or is left out (closed) and named on stderr.
#   - Write path: while the factory is paused, the update is still posted, with the **Paused** line first; when the pause
#     cannot be read, nothing is posted. It is read first, and again as its own subprocess right before the post, which
#     decides whether the line is there. Every other subcommand that writes refuses while paused. The post
#     is a new comment (broker: issue-comment). The status issue's body is never touched (decision 30), and the previous
#     status comment is not collapsed (that step is optional and has no broker verb). --dry-run prints and posts nothing.
#   - A body that was edited anyway gives one advisory line on stderr, here and in handoff-due (edited_body()). It
#     is never in the update and changes no exit code. It must be able to go away, or it is soon ignored: there is none
#     while the body is the fixed note, whoever wrote it back, and none for an edit from before the current lead's start.
#     The edit's time is read only when the body is not the note, with gh (mode off): no broker verb gives it, so in
#     mode on there is no line, as after a read that failed.

STATUS_LABEL, PAUSED_LABEL, BACKLOG_LABEL = "factory:status", "factory:paused", "status:backlog"
MERGED_DAYS = 7          # "Merged recently": pull requests merged on this many UTC days, today included
NOTE_SECTIONS = {"waiting": "waiting", "in-flight": "flight", "ready": "ready", "blocked": "blocked", "rules": "rules"}
NOTE_MAX = 500
PAUSED_LINE = "**Paused**: `factory:paused` is on this issue; nothing starts or merges until it is removed."
FIX_ROUND = re.compile(r"^### Fix round [1-9][0-9]* \(.+\)[ \t]*$", re.MULTILINE)
FENCE = re.compile(r"^ {0,3}(`{3,}|~{3,})")
HTML_COMMENT = re.compile(r"<!--.*?(?:-->|\Z)", re.DOTALL)
STARTED = re.compile(r"🤖 (?:Lead|Solo): started (\S+) on (\S+)")
REVIEW_MARKER = re.compile(r"<!-- factory:review ([^>]*)-->")
BACKOFF = re.compile(r"Back-off record: ([A-Za-z0-9._-]{1,60})")
BACKOFF_ENDED = re.compile(r"^ended \S", re.MULTILINE)
# The lead's start (handoff-and-status.md › Status issue, the "Lead since" line): the time in the heading of the latest
# "Lead handoff" record, else of the first status comment. Past HANDOFF_DAYS the line says "handoff due".
HANDOFF_HEAD = re.compile(r"[#*\s]*(?:🤖 Lead:[*\s]*)?Lead handoff\b(.*)")
STATUS_HEAD = re.compile(r"#+ Status ([0-9]{4}-[0-9]{2}-[0-9]{2} [0-9]{2}:[0-9]{2}) UTC")
HEAD_TIME = re.compile(r"([0-9]{4}-[0-9]{2}-[0-9]{2})[ T]([0-9]{2}:[0-9]{2})")
HANDOFF_DAYS = 2
# The status issue's body as factory-install writes it (the page's "fixed body"), in one line for comparing.
STATUS_NOTE = ('This issue is the factory\'s status board. **The latest status is the newest comment headed "Status" by '
               'the lead**; older ones are collapsed. Comment here to reach the lead.')
MERGED_LINE = re.compile(r"- #[0-9]+ via PR #[0-9]+ \([^,()]+, [0-9]+ fix rounds?\)")
BACKLOG_LINE = re.compile(r"(- )?Backlog \(status:backlog\): [0-9]+ issues?")
MODEL_FIT_LIKE = re.compile(r"[\s>*_`-]*model[ _-]*fit\W*:", re.IGNORECASE)
MODEL_FIT = re.compile(r"Model fit: (right|too weak|more than needed) \(([a-z][a-z-]{0,30}), [^\s,()]+, "
                       r"tier:([a-z][a-z0-9_-]{0,30}), kind ([A-Za-z0-9][A-Za-z0-9 ._-]{0,59})\): \S.*")
FIT_VERDICTS = ("right", "too weak", "more than needed")


class StatusGitHub(GitHub):
    """The reads and the post of `factory status`, in both columns of github-access.md, on top of GitHub."""

    def labelled(self, label, limit=LIST_LIMIT):
        """The open issues carrying a label. Refused when the answer may be cut."""
        what = "reading the open issues labelled %s" % label
        data = self._json(self._gh("issue", "list", "-R", self.repo or "", "--state", "open", "--label", label,
                                   "--limit", str(limit), "--json", "number,title,state,labels,milestone"),
                          ["issue-list", "--state", "open", "--label", label, "--limit", str(limit)], what)
        if not isinstance(data, list):
            raise GitHubError("%s: the answer is not a list" % what)
        if len(data) >= limit:
            raise GitHubError("%s: %d or more, which cannot be read whole" % (what, limit))
        return [_issue(i) for i in data]

    def issue_raw_comments(self, n):
        """One issue with its comments, oldest first, the comments as {body, url, created}: (issue, comments). `created`
        is GitHub's createdAt as given, never the time of an edit; None when the answer has none."""
        data = self._json(self._gh("issue", "view", str(n), "-R", self.repo or "", "--json",
                                   "number,title,body,state,labels,milestone,url,comments"),
                          ["issue-view", str(n), "--comments"], "reading issue #%d" % n)
        issue = _issue(data, need_body=True)
        if issue["number"] != n or issue["comments"] is None:
            raise GitHubError("reading issue #%d: the answer is not that issue with its comments" % n)
        return issue, [{"body": c["body"], "url": c.get("url") if isinstance(c.get("url"), str) else None,
                        "created": c.get("createdAt") if isinstance(c.get("createdAt"), str) else None}
                       for c in data["comments"]]

    def body_edited(self, n):
        """When issue n's body was last edited, as GitHub gives it, or None: never edited, or in mode on, where no
        broker verb gives it."""
        if self.mode != "off":
            return None
        what, (owner, name) = "reading when the body of #%d was edited" % n, self.repo.split("/", 1)
        text = self._run(self._gh("api", "graphql", "-f", "query=query($owner: String!, $name: String!, $n: Int!) { "
                                  "repository(owner: $owner, name: $name) { issue(number: $n) { lastEditedAt } } }",
                                  "-f", "owner=" + owner, "-f", "name=" + name, "-F", "n=%d" % n),
                         [], what, ADVICE_TIMEOUT)
        data = json_total(text)         # not JSON: a ValueError, as a time that cannot be read
        for key in ("data", "repository", "issue"):
            data = data.get(key) if isinstance(data, dict) else None
        if not isinstance(data, dict):
            raise GitHubError("%s: the answer is not that issue" % what)
        return data.get("lastEditedAt")

    def merged_since(self, day):
        """The pull requests merged from UTC day `day` (YYYY-MM-DD) to now, as prs() gives them, read whole however
        many there are: each search reads up to SEARCH_LIMIT, and a part that reaches it is split in two by merge day,
        down to one UTC day. One day of SEARCH_LIMIT or more is refused, never read in part."""
        try:
            since = datetime.date.fromisoformat(day)
        except ValueError:
            raise GitHubError("reading the merged pull requests: %s is not a day" % day)
        today = datetime.datetime.now(datetime.timezone.utc).date()
        seen = {}

        def read(first, last):   # merged from day `first` to day `last`; last None: to now
            q = "merged:>=%s" % first if last is None else "merged:%s..%s" % (first, last)   # dates print YYYY-MM-DD
            data = self.prs("merged", q, limit=SEARCH_LIMIT, refuse=False)
            if len(data) < SEARCH_LIMIT:
                for p in data:
                    _check_closing_refs(p)
                    seen.setdefault(p["number"], p)
                return
            end = last or max(today, first)
            if end <= first:
                raise GitHubError("reading the merged pull requests: %d or more merged on %s, which cannot be read "
                                  "whole" % (SEARCH_LIMIT, first))
            mid = first + (end - first) // 2
            read(first, mid)
            read(mid + datetime.timedelta(days=1), last)

        read(since, None)
        return sorted(seen.values(), key=lambda p: p["number"], reverse=True)

    def prs(self, state, search=None, limit=PR_LIMIT, refuse=True):
        """Pull requests: number, headRefOid, mergeCommit, mergedAt (mode off), closingIssuesReferences; at most
        `limit`. An answer of `limit` or more is refused, never read in part (merged_since asks with refuse False)."""
        what = "reading the %s pull requests" % state
        off = self._gh("pr", "list", "-R", self.repo or "", "--state", state, "--limit", str(limit), "--json",
                       "number,state,headRefOid,mergeCommit,closingIssuesReferences"
                       + (",mergedAt" if state == "merged" else ""))
        on = ["pr-list", "--state", state, "--limit", str(limit)]
        if search:
            off += ["--search", search]
            on += ["--search", search]
        data = self._json(off, on, what)
        if not isinstance(data, list) or not all(isinstance(p, dict) and _int(p.get("number")) for p in data):
            raise GitHubError("%s: the answer is not a list of pull requests" % what)
        if refuse and len(data) >= limit:
            raise GitHubError("%s: %d or more, which cannot be read whole" % (what, limit))
        return data

    def pr_comments(self, p):
        """The bodies of a pull request's comments, oldest first."""
        what = "reading the comments of PR #%d" % p
        data = self._json(self._gh("pr", "view", str(p), "-R", self.repo or "", "--json", "number,comments"),
                          ["pr-view", str(p), "--comments"], what)
        comments = data.get("comments") if isinstance(data, dict) else None
        if not isinstance(data, dict) or data.get("number") != p or not isinstance(comments, list):
            raise GitHubError("%s: the answer is not that pull request with its comments" % what)
        bodies = [c.get("body") if isinstance(c, dict) else None for c in comments]
        if not all(isinstance(b, str) for b in bodies):
            raise GitHubError("%s: a comment of an unexpected shape" % what)
        return bodies

    def commit_day(self, sha):
        """The UTC day of a commit on origin, after the run's one fetch (mode on has no merge date in its answer)."""
        self.default_ref()
        try:
            p = subprocess.run(["git", "show", "-s", "--format=%ct", sha, "--"], cwd=self.project.root,
                               stdin=subprocess.DEVNULL, stdout=subprocess.PIPE, stderr=subprocess.DEVNULL, timeout=60)
        except (OSError, subprocess.SubprocessError):
            p = None
        text = p.stdout.decode("utf-8", "replace").strip() if p is not None and p.returncode == 0 else ""
        if not re.fullmatch(r"[0-9]{1,12}", text):
            raise GitHubError("git cannot read the date of merge commit %s" % sha[:12])
        return datetime.datetime.fromtimestamp(int(text), datetime.timezone.utc).strftime("%Y-%m-%d")


def one_line(text):
    """A title or a note as one line of the update: control characters and line breaks become spaces."""
    return re.sub(r"\s+", " ", _clean(text)).strip()


def parse_status_args(args, usage):
    dry, notes = False, {k: [] for k in set(NOTE_SECTIONS.values())}
    i = 0
    while i < len(args):
        a = args[i]
        if a in ("-h", "--help"):
            say(usage)
            raise Stop("", 0)
        if a == "--dry-run":
            dry = True
        elif a == "--note" or a.startswith("--note="):
            if a == "--note":
                if i + 1 >= len(args):
                    raise Stop("--note needs \"<section>: <text>\"; usage: %s" % usage, 64)
                i += 1
                value = args[i]
            else:
                value = a[len("--note="):]
            section, sep, text = value.partition(":")
            text = one_line(text)
            if not sep or section.strip() not in NOTE_SECTIONS:
                raise Stop("a --note starts with its section (%s), then a colon; usage: %s"
                           % (", ".join(sorted(NOTE_SECTIONS)), usage), 64)
            if "\n" in value or "\r" in value or not text or len(text) > NOTE_MAX:
                raise Stop("a --note is one line of 1 to %d characters" % NOTE_MAX, 64)
            notes[NOTE_SECTIONS[section.strip()]].append(text[2:] if text.startswith("- ") else text)
        else:
            raise Stop("unknown argument (not shown); usage: %s" % usage, 64)
        i += 1
    return dry, notes


def status_section(issue):
    """Where an open issue goes in the update, from its labels."""
    labels = labels_of(issue)
    if issue["state"] != "OPEN":
        return "closed"
    if STATUS_LABEL in labels:
        return "self"
    if BACKLOG_LABEL in labels:
        return "backlog"
    if EPIC_LABEL in labels:
        return "epic"   # a breakdown, never built itself: its own section, whatever status it carries
    for label, section in (("status:needs-human", "waiting"), ("status:in-review", "review"),
                           ("status:in-progress", "progress"), ("status:blocked", "blocked")):
        if label in labels:
            return section
    if "agent:human" in labels:
        return "waiting"
    if "status:ready" in labels:
        return "ready"
    return "other"


REF_NAME = re.compile(r"[A-Za-z0-9_.-]+")


def _check_closing_refs(pr):
    """Refuse a merged pull request whose closingIssuesReferences cannot be read whole: it must be a list (an empty one
    closes nothing), each entry an issue number with its repository, named by a url to that issue or by repository.name
    and repository.owner.login. _closing_here() would read anything else as "closes nothing" and drop the pull request
    from the page without a word."""
    what = "reading the merged pull requests: PR #%d's closingIssuesReferences" % pr["number"]
    refs = pr.get("closingIssuesReferences")
    if not isinstance(refs, list):
        raise GitHubError("%s is missing or not a list" % what)
    for ref in refs:
        if not isinstance(ref, dict) or not _int(ref.get("number")):
            raise GitHubError("%s holds an entry without an issue number" % what)
        m = ISSUE_URL.fullmatch(ref["url"]) if isinstance(ref.get("url"), str) else None
        if m:
            if int(m.group(3)) != ref["number"]:
                raise GitHubError("%s holds an entry whose url is not that issue's" % what)
            continue
        r = ref.get("repository")
        o = r.get("owner") if isinstance(r, dict) else None
        if not (isinstance(r, dict) and isinstance(r.get("name"), str) and REF_NAME.fullmatch(r["name"])
                and isinstance(o, dict) and isinstance(o.get("login"), str) and REF_NAME.fullmatch(o["login"])):
            raise GitHubError("%s holds an entry without its repository" % what)


def _closing_here(pr, repo):
    """The issue numbers of this repository a pull request closes (its closingIssuesReferences)."""
    owner, name = (s.lower() for s in repo.split("/"))
    out = set()
    for ref in pr.get("closingIssuesReferences") or []:
        if not isinstance(ref, dict) or not _int(ref.get("number")):
            continue
        m = ISSUE_URL.fullmatch(ref["url"]) if isinstance(ref.get("url"), str) else None
        if m:
            here = m.group(1).lower() == owner and m.group(2).lower() == name and int(m.group(3)) == ref["number"]
        else:
            r = ref.get("repository") if isinstance(ref.get("repository"), dict) else {}
            o = r.get("owner") if isinstance(r.get("owner"), dict) else {}
            here = str(r.get("name", "")).lower() == name and str(o.get("login", "")).lower() == owner
        if here:
            out.add(ref["number"])
    return out


def first_line(body):
    """A comment's first line with text in it: where a handoff record, a status update and a back-off record say what
    they are."""
    return next((ln.strip() for ln in body.splitlines() if ln.strip()), "")


def report_text(body, opens=FENCE):
    """A comment without its HTML comments and fenced code blocks. A fix-round heading there is an example, not a report.
    An unclosed comment or fence runs to the end of the comment, as Markdown shows it. `opens` is what starts a fence."""
    out, fence = [], None
    for line in HTML_COMMENT.sub("", body).splitlines():
        m = opens.match(line)
        if fence is None:
            if m:
                fence = m.group(1)
            else:
                out.append(line)
        elif m and m.group(1)[0] == fence[0] and len(m.group(1)) >= len(fence) and not line[m.end():].strip():
            fence = None
    return "\n".join(out)


def fix_rounds(comments):
    """One round per fix-round report on the pull request, never an example of one. It counts every report,
    adaptations included, so it is not model-policy.md rule 3's escalation count (an adaptation does not count there);
    it is the count "Merged recently" prints."""
    return sum(1 for body in comments if FIX_ROUND.search(report_text(body)))


def model_fits(comments):
    """model-policy.md rule 6: ([(kind, role, tier, verdict)], lines not parsed) from a pull request's comments, never
    from an example inside a fenced block or an HTML comment."""
    found, unparsed = [], 0
    for body in comments:
        for line in report_text(body).splitlines():
            if not MODEL_FIT_LIKE.match(line):
                continue
            m = MODEL_FIT.fullmatch(line.strip())
            if m:
                found.append((m.group(4).strip(), m.group(2), m.group(3), m.group(1)))
            else:
                unparsed += 1
    return found, unparsed


def _marker(comments):
    """The latest review marker's fields, or None."""
    found = None
    for body in comments:
        for m in REVIEW_MARKER.finditer(body):
            found = m.group(1)
    if found is None:
        return None
    return dict(kv.split("=", 1) for kv in found.split() if "=" in kv)


def review_step(pr, comments):
    """The next step of an open pull request, from its latest review marker and its head."""
    mk = _marker(comments)
    if mk is None:
        return "waits for its first review"
    head, verdict = mk.get("head", ""), re.sub(r"[^A-Za-z0-9_-]", "", mk.get("verdict", "")) or "no verdict"
    current = pr.get("headRefOid") if isinstance(pr.get("headRefOid"), str) else ""
    if not re.fullmatch(r"[0-9a-f]{7,40}", head) or not current.startswith(head):
        return "the latest review (%s) is on an older head: re-review, or check that it carries over" % verdict
    if verdict == "merge" and all(mk.get(k) == "0" for k in ("p0", "p1", "p2", "human")):
        return "the review says merge: the merge gate is next"
    counts = " ".join("%s=%s" % (k, re.sub(r"[^0-9]", "", mk.get(k, "")) or "?") for k in ("p0", "p1", "p2"))
    return "the review says %s (%s): a fix round is next" % (verdict, counts)


def lead_start(comments):
    """When the current lead started, from the status issue's comments ({body, url}, oldest first): (start, stamp,
    source), or (None, None, why it cannot tell). The one reading behind the "Lead since" line and factory
    handoff-due, so the two never disagree."""
    handoff = first_status = None
    for c in comments:
        first = first_line(c["body"])
        m = HANDOFF_HEAD.match(first)
        if m:
            handoff = m.group(1)
        elif first_status is None and STATUS_HEAD.fullmatch(first):
            first_status = STATUS_HEAD.fullmatch(first).group(1)
    if handoff is not None:
        t = HEAD_TIME.search(handoff)
        stamp, source = (t.group(1) + " " + t.group(2) if t else None), "its Lead handoff record"
        if stamp is None:
            return None, None, "the latest Lead handoff record has no UTC time in its heading"
    elif first_status is not None:
        stamp, source = first_status, "the first status comment; no Lead handoff record yet"
    else:
        return None, None, "no Lead handoff record or status comment on this issue yet"
    try:
        start = datetime.datetime.strptime(stamp, "%Y-%m-%d %H:%M").replace(tzinfo=datetime.timezone.utc)
    except ValueError:
        return None, None, "%s UTC is not a real time" % stamp
    return start, stamp, source


def handoff_due(start, now):
    """The trigger's second case (handoff-and-status.md › When to hand off): over HANDOFF_DAYS since `start`."""
    return now - start > datetime.timedelta(days=HANDOFF_DAYS)


def lead_line(comments, now):
    """The "Lead since" line from the status issue's comments ({body, url}, oldest first) at UTC time `now`."""
    start, stamp, source = lead_start(comments)
    if start is None:
        return "Lead since: cannot tell (%s)" % source
    line = "Lead since %s UTC (%s)" % (stamp, source)
    if handoff_due(start, now):
        line += ": **handoff due** (over %d days; hand off at the next quiet point)" % HANDOFF_DAYS
    return line


def edited_body(github, issue, comments):
    """The advisory line for a status issue whose body was edited since the current lead started (or at any time, when
    that start is not known) and is not the fixed note now, else None. Advice: a failed read is None too."""
    if " ".join(issue["body"].split()) == STATUS_NOTE:
        return None
    try:
        at = github.body_edited(issue["number"])
        if not isinstance(at, str) or not POST_TIME.fullmatch(at):
            return None
        edited = datetime.datetime.strptime(at[:19], "%Y-%m-%dT%H:%M:%S").replace(tzinfo=datetime.timezone.utc)
    except (GitHubError, ValueError):
        return None
    start = lead_start(comments)[0]
    if start is not None and edited < start:
        return None
    return ("status issue body edited at %s UTC: no agent rewrites it (decisions 29, 30); post status as a comment"
            % edited.strftime("%Y-%m-%d %H:%M"))


def build_status(github, notes):
    """(update text, status issue number, numbers left out because they closed meanwhile, the advisory line of
    edited_body() or None). Every read but that line's own must succeed."""
    repo = github.project.repo()
    status = github.labelled(STATUS_LABEL, limit=10)
    if not status:
        raise Stop("no open issue is labelled %s (factory-init creates it); nothing was posted" % STATUS_LABEL)
    if len(status) > 1:
        raise Stop("several open issues are labelled %s (%s): ask the user which one to keep; nothing was posted"
                   % (STATUS_LABEL, _nums(sorted(i["number"] for i in status))), 3)
    s = status[0]["number"]
    PROGRESS.step("reading the Factory status issue and the open issues")
    status_issue, status_comments = github.issue_raw_comments(s)
    issues = github.open_issues()

    placed, changed = {}, []
    detailed = sum(1 for i in issues if status_section(i) in ("blocked", "progress"))
    k = 0
    for i in issues:
        section = status_section(i)
        if section in ("blocked", "progress"):
            k += 1
            PROGRESS.count("reading %d blocked or in-progress issue%s" % (detailed, "" if detailed == 1 else "s"), k,
                           detailed)
            detail = github.issue(i["number"], comments=True)   # the detailed read decides, never the list
            if status_section(detail) != section:
                changed.append(i["number"])
            i, section = detail, status_section(detail)
        if section in ("closed", "self"):
            continue
        placed.setdefault(section, []).append(i)
    closed = [n for n in changed if n not in {i["number"] for v in placed.values() for i in v}]

    board = Board(github)
    PROGRESS.step("reading the open pull requests and those merged in the last %d days" % MERGED_DAYS)
    open_prs = github.prs("open") if placed.get("review") else []
    since = (datetime.datetime.now(datetime.timezone.utc).date()
             - datetime.timedelta(days=MERGED_DAYS - 1)).strftime("%Y-%m-%d")
    merged = github.merged_since(since)

    def title(i):
        return one_line(i["title"])

    now = datetime.datetime.now(datetime.timezone.utc)
    out = ["## Status %s" % now.strftime("%Y-%m-%d %H:%M UTC"), ""]
    if PAUSED_LABEL in labels_of(status_issue):
        out += [PAUSED_LINE, ""]
    out += [lead_line(status_comments, now), ""]

    def section(heading, lines, empty="nothing"):
        out.extend(["### " + heading, ""] + (lines or [empty]) + [""])

    by_number = lambda key: sorted(placed.get(key, []), key=lambda i: i["number"])   # noqa: E731

    waiting = ["- #%d %s (%s)" % (i["number"], title(i), "status:needs-human" if "status:needs-human" in labels_of(i)
                                   else "agent:human") for i in by_number("waiting")]
    section("Waiting on you", waiting + ["- " + t for t in notes["waiting"]])

    flight = []
    if placed.get("review"):
        PROGRESS.step("reading the review step of %d issue%s in review" % (len(placed["review"]),
                                                                       "" if len(placed["review"]) == 1 else "s"))
    for i in sorted(placed.get("progress", []) + placed.get("review", []), key=lambda i: i["number"]):
        if status_section(i) == "progress":
            started = [m for m in (STARTED.search(c) for c in i["comments"] or []) if m]
            how = ("in progress (%s, %s)" % (one_line(started[-1].group(1)), one_line(started[-1].group(2)))
                   if started else "in progress (no \"started\" comment)")
        else:
            prs = sorted((p for p in open_prs if i["number"] in _closing_here(p, repo)), key=lambda p: p["number"])
            if not prs:
                how = "in review (no open pull request closes it)"
            else:
                how = "in review (%s)" % "; ".join("PR #%d, %s" % (p["number"], review_step(p, github.pr_comments(
                    p["number"]))) for p in prs)
        flight.append("- #%d %s: %s" % (i["number"], title(i), how))
    section("In flight", flight + ["- " + t for t in notes["flight"]])

    ready = []
    for i in sorted(placed.get("ready", []), key=lambda i: (milestone_key(i), i["number"])):
        tiers = tiers_of(i)
        ready.append("- #%d %s (%s, %s)" % (i["number"], title(i),
                                             "no milestone" if not i["milestone"] else milestone_text(i),
                                             tiers[0] if len(tiers) == 1 else ("no tier" if not tiers
                                                                               else "several tiers")))
    nb = len(placed.get("backlog", []))
    ready.append("- Backlog (status:backlog): %d issue%s" % (nb, "" if nb == 1 else "s"))
    section("Ready next", ready + ["- " + t for t in notes["ready"]])

    blocked = []
    nblocked = len(placed.get("blocked", []))
    for k, i in enumerate(by_number("blocked"), 1):
        PROGRESS.count("checking the blockers of %d blocked issue%s" % (nblocked, "" if nblocked == 1 else "s"), k,
                       nblocked)
        # Every read the line rests on must succeed: the native blockers and each blocker's done evidence. The blocker
        # check reports a read it could not make as a reason; here that is a failed query, and nothing is posted.
        result = board.check(i, require_line=True, native=github.deps(i["number"], "blocked-by"))
        unread = [why for _, st, why in result["waiting"] if st == "cannot tell"]
        if unread:
            raise GitHubError("#%d: a blocker's evidence cannot be read (%s)" % (i["number"], unread[0]))
        blocked.append("- #%d %s: %s" % (i["number"], title(i), one_line(why_blocked(result)) if not result["free"]
                                         else "every blocker is done; factory unblock --apply moves it"))
    section("Blocked", blocked + ["- " + t for t in notes["blocked"]])

    epics = []
    for i in by_number("epic"):
        # An epic keeps the labels a person would act on in its line, so a needs-human epic is not lost here.
        kept = sorted(labels_of(i) & (set(STATUS_LABELS) | {"agent:human"}))
        epics.append("- #%d %s%s" % (i["number"], title(i), " (%s)" % ", ".join(kept) if kept else ""))
    if epics:
        section("Epics", epics)
    if placed.get("other"):
        section("No status label", ["- #%d %s" % (i["number"], title(i)) for i in by_number("other")])

    merged_lines, fits, unparsed = [], {}, []
    for k, p in enumerate(sorted(merged, key=lambda p: p["number"], reverse=True), 1):
        PROGRESS.count("reading %d merged pull request%s" % (len(merged), "" if len(merged) == 1 else "s"), k,
                       len(merged))
        numbers = _closing_here(p, repo)
        if not numbers:
            continue
        day = p.get("mergedAt")[:10] if isinstance(p.get("mergedAt"), str) else ""
        if not re.fullmatch(r"[0-9]{4}-[0-9]{2}-[0-9]{2}", day):
            mc = p.get("mergeCommit") if isinstance(p.get("mergeCommit"), dict) else {}
            sha = mc.get("oid")
            if not isinstance(sha, str) or not SHA.fullmatch(sha):
                raise GitHubError("merged PR #%d has neither a merge date nor a readable merge commit" % p["number"])
            day = github.commit_day(sha)
        comments = github.pr_comments(p["number"])
        r = fix_rounds(comments)
        for n in sorted(numbers):
            merged_lines.append("- #%d via PR #%d (%s, %d fix round%s)" % (n, p["number"], day, r, "" if r == 1 else "s"))
        found, bad = model_fits(comments)
        for kind, role, tier, verdict in found:
            counts = fits.setdefault((kind, role, tier), dict.fromkeys(FIT_VERDICTS, 0))
            counts[verdict] += 1
        if bad:
            unparsed.append((p["number"], bad))
    section("Merged recently", merged_lines)

    fit_lines = ["- kind %s, %s, tier:%s: %s" % (kind, role, tier, ", ".join("%d %s" % (c[v], v) for v in FIT_VERDICTS))
                 for (kind, role, tier), c in sorted(fits.items())]
    if unparsed:
        nu = sum(b for _, b in unparsed)
        fit_lines.append("- not parsed: %d line%s (%s)" % (nu, "" if nu == 1 else "s", ", ".join(
            "PR #%d" % p for p, _ in sorted(unparsed, reverse=True))))
    section("Model fit (merged recently)", fit_lines, empty="none")

    rules = []
    for c in status_comments:
        first = first_line(c["body"])
        m = BACKOFF.fullmatch(first)
        if m and not BACKOFF_ENDED.search(c["body"]):
            rules.append("- back-off on %s (%s)" % (m.group(1), c["url"] or "its record on this issue"))
    section("Temporary rules", rules + ["- " + t for t in notes["rules"]], empty="none")

    return redact("\n".join(out).rstrip("\n") + "\n"), s, closed, edited_body(github, status_issue, status_comments)


def validate_status(text, open_numbers, backlog_numbers, exempt=()):
    """handoff-and-status.md › Publishing status, step 2, in Python: (1, [message]) on a FAIL, (2, [messages]) on a
    CHECK, (0, []) when it passes. open_numbers and backlog_numbers come from the validator's own fresh queries."""
    lines = text.splitlines()
    if not text.strip():
        return 1, ["FAIL: empty"]
    for h in ("### Waiting on you", "### In flight"):
        if h not in lines:
            return 1, ["FAIL: section missing: %s" % h]
    if not open_numbers:
        return 1, ["FAIL: open-issue query empty"]
    found = [ln for ln in lines if BACKLOG_LINE.fullmatch(ln)]
    if len(found) != 1:
        return 1, ["FAIL: need exactly one backlog summary line (0 issues when there are none)"]
    if int(re.findall(r"[0-9]+", found[0])[-1]) != len(backlog_numbers):
        return 1, ["FAIL: backlog count does not match the %d status:backlog issues" % len(backlog_numbers)]
    in_merged = False
    for ln in lines:
        if ln.startswith("### "):
            in_merged = ln == "### Merged recently"
            continue
        if in_merged and ln.startswith("- ") and not MERGED_LINE.fullmatch(ln):
            return 1, ["FAIL: merged item without its fix-round count: %s" % ln]
    checks = ["CHECK: open issue #%d not listed" % n
              for n in sorted(set(open_numbers) - set(backlog_numbers) - set(exempt))
              if not re.search(r"#%d([^0-9]|$)" % n, text, re.MULTILINE)]
    return (2, checks) if checks else (0, [])


def with_paused_line(text, paused):
    """The update with the Paused line right under its heading when `paused`, and without it when not."""
    head, _, rest = text.partition("\n\n")
    if rest.startswith(PAUSED_LINE + "\n\n"):
        rest = rest[len(PAUSED_LINE) + 2:]
    return head + "\n\n" + (PAUSED_LINE + "\n\n" if paused else "") + rest


def cmd_status(args):
    usage = COMMANDS["status"][1]
    dry, notes = parse_status_args(args, usage)
    project = Project()
    github = StatusGitHub(project)
    if not dry:
        is_paused(project, github)        # paused or not, it goes on; it refuses only when it cannot tell
    text, s, closed, edited = build_status(github, notes)
    if edited:
        note("factory status: " + edited)
    for n in closed:
        note("factory status: #%d closed between the list and its read; left out" % n)
    # The validator's own queries, fresh, as the page's snippet runs them.
    PROGRESS.step("validating the update")
    open_numbers = [i["number"] for i in github.open_issues()]
    backlog = [i["number"] for i in github.labelled(BACKLOG_LABEL)]
    v, messages = validate_status(text, open_numbers, backlog, exempt=(s,))
    if dry:
        for ln in text.rstrip("\n").split("\n"):
            say(ln)
    if v:
        for m in messages:
            note("factory status: %s" % m)
        raise Stop("the validator refused the update; nothing was posted", 3)
    if dry:
        note("factory status: the validator passes; --dry-run, so nothing was posted (status issue #%d)" % s)
        return 0
    text = with_paused_line(text, is_paused(project, github))   # its own subprocess, right before the post
    PROGRESS.step("posting the update on the Factory status issue")
    try:
        answer = github.comment(s, text)
    except GitHubError as e:
        raise Stop("the status update was not posted: %s" % e)
    say(posted_line("posted the status update on the Factory status issue", project, s, answer))
    return 0


# --- handoff-due -----------------------------------------------------------------------------------------------------
# factory handoff-due: the time trigger of factory-lead › Handoff and resuming, as a check the lead runs at every wake
# scan and right after each summary. Two reads (the status issue, then its comments; a third for edited_body()'s line on
# stderr, only when the body is not the fixed note), no post and no pause check (it changes nothing). The time comes from
# lead_start(), as the status update's "Lead since" line counts it. One line:
# exit 3 "handoff due: ...", exit 0 "handoff not due: ...", exit 1 "cannot tell (...)" on stderr. A checkout without
# factory.yaml (the factory repo itself, #872) names its repository from a github.com origin (use_remote_repo).

def status_board(github):
    """(the one status issue, its comments, oldest first): the one read behind handoff-due and handoff plan
    and check. Two reads; a failed one, no status issue or several is never guessed from."""
    status = github.labelled(STATUS_LABEL, limit=10)
    if len(status) != 1:
        raise Stop("cannot tell (%s open issues are labelled %s; factory status says what to do)"
                   % ("no" if not status else "several", STATUS_LABEL))
    return github.issue_raw_comments(status[0]["number"])


def cmd_handoff_due(args):
    _parse_flags(args, set(), COMMANDS["handoff-due"][1])
    project = Project()
    use_remote_repo(project, any_checkout=True)
    github = StatusGitHub(project)
    try:
        issue, comments = status_board(github)
    except GitHubError as e:
        raise Stop("cannot tell (%s)" % one_line(str(e)))
    edited = edited_body(github, issue, comments)
    if edited:
        note("factory handoff-due: " + edited)
    start, stamp, source = lead_start(comments)
    if start is None:
        raise Stop("cannot tell (%s)" % source)
    now = datetime.datetime.now(datetime.timezone.utc)
    if handoff_due(start, now):
        say("handoff due: lead since %s UTC (%s), over %d days; hand off at the next quiet point, starting with "
            "factory handoff plan"
            % (stamp, source, HANDOFF_DAYS))
        return 3
    say("handoff not due: lead since %s UTC (%s); due after %s UTC"
        % (stamp, source, (start + datetime.timedelta(days=HANDOFF_DAYS)).strftime("%Y-%m-%d %H:%M")))
    return 0


# --- handoff plan, handoff check -------------------------------------------------------------------------------------
# factory handoff plan and check: the handoff record of factory-lead › Handing off and Taking over, as a command. Both
# only read: the status issue and its comments (status_board(), as handoff-due), the clock, the repository's name and the
# runtime adapter's declaration of the record. They post nothing, change no state and give nobody the lead: `plan`
# cannot stop two outgoing leads that run it at the same moment, and `check` is advice.
#
# The split. Core, here: the heading, the title form "Lead Agent #<n> (<date>)", the number's arithmetic, the Compound
# field, and "every field is filled in". The adapter, in runtime/<name>/handoff-record.yaml: its fields, their first
# text and hints, what a field must contain, and the names of the states. The core names no runtime: it takes the one
# adapter that declares a record, or the one --runtime names when several do; it never picks one of several.
#
# handoff-record.yaml, every key (an unknown or missing one refuses the file, so a typo never drops a rule):
#   outgoing, new, state   the names of the fields that name the outgoing lead, the new lead, and the state
#   pending                the states of a handoff that still goes on, in order; the first one is the State field's text
#   done, stopped          the state that ends a handoff, and the one of a handoff that was given up
#   with_state             fields that arrived together with the state: a record that has one of them but no state is
#                          damaged; a record with none of them is from before there was a state. [] when every record
#                          of this adapter has had a state
#   fields                 in order, each: name; text (filled in by plan; {title}, {n} and {repo} are replaced, {repo}
#                          is <owner>-<name>); hint (an HTML comment, so it never counts as an answer); needs: a list of
#                          {say, match, from}: the regex `match` must be found in the field, from the state `from` on
#                          (always, without it); it takes in the whole value, up to what ends it, so that a cut-off or
#                          longer value does not pass. The `new` field has its title as `{title}` in backticks, and has
#                          a need from `done`: what shows that the new lead's thread is in the record. A group named
#                          `id` in that regex is the thread's id: one that the outgoing field has too does not count
#
# Reading a record (handoff_fields()): HTML comments and fenced blocks are left out first. A field starts at column 0 as
# `- **<Name>:** text` (or `**<Name>**:`), or as a heading `### <Name>`, with an optional `:` or `(note)`; letter case
# does not count. Every declared field and Compound is a boundary, and so is another labelled bullet (for a bullet) or a
# heading of the same or a higher level. A field with no letter or digit is empty; one that appears twice has no value.
#
# One value per field, in one place, read whole; everything else in the field is a note for people and decides nothing:
#   state            the name the field starts with, up to one of `, ; : . ( [`, a dash, a line break or the end
#   planned title    the first text between backticks in the new lead's field
#   end date         in the outgoing lead's field, its title from `Lead Agent #` to the closing bracket, however marked;
#                    of several, the one with the highest number, leaving out the planned title's number
#   what a need asks the match of its regex, wherever the field has it
# A note may name any state or title. That is safe because no single word ends a handoff: the done state also needs the
# new lead's thread in the record, and the stopped state needs the stopped heading (handoff_outcome()).

HANDOFF_ADAPTER = "handoff-record.yaml"
COMPOUND_FIELD = "Compound"
COMPOUND_HINT = "what the factory-compound run decided, with links; or none, and why"
HANDOFF_DRIFT = 30       # minutes a heading's time may be from the post: writing the record takes some, a slip more
STOPPED_HEAD = re.compile(r"[#*\s]*(?:🤖 Lead:[*\s]*)?Stopped lead handoff\b(.*)")
HANDOFF_FORM = re.compile(r"[#*\s]*(?:🤖 Lead:[*\s]*)?(?:Lead|Stopped lead) handoff "
                          r"([0-9]{4}-[0-9]{2}-[0-9]{2} [0-9]{2}:[0-9]{2}) UTC[*\s]*")
HANDOFF_LIKE = re.compile(r"\bhand-?\s?off\b", re.IGNORECASE)
RECORD_FENCE = re.compile(r"^[ \t>]*(?:[-*+][ \t]+)?(`{3,}(?!.*`)|~{3,})")
# (?<![^\W_]): a title or number starts a word, and an underscore before it is Markdown's mark, not a letter of it.
LEAD_TITLE = re.compile(r"(?<![^\W_])Lead Agent #([1-9][0-9]{0,5}) \(([0-9]{4}-[0-9]{2}-[0-9]{2})\)")
LEAD_TITLE_ENDED = re.compile(r"Lead Agent #[0-9]+ \(([0-9]{4}-[0-9]{2}-[0-9]{2}) → ([0-9]{4}-[0-9]{2}-[0-9]{2})\)")
LEAD_TITLE_START = re.compile(r"(?<![^\W_])Lead Agent #([0-9]{1,6})(?![0-9])(?: \([^()\n]*\))?")
CODE_SPAN = re.compile(r"(?<!`)(`+)(?!`)(.+?)(?<!`)\1(?!`)")
LEAD_NUMBER = re.compile(r"(?<![^\W_])lead(?:[ \t]+agent)?[ \t]+#?([1-9][0-9]{0,5})(?![0-9-]|\.[0-9])", re.IGNORECASE)
LABELLED = re.compile(r"[-*+][ \t]+\*\*[^*]+(?::\*\*|\*\*[ \t]*:)")
RECORD_HEADING = re.compile(r"(#{1,6})[ \t]+(.*?)(?:[ \t]+#+)?[ \t]*")
FIELD_NAME = re.compile(r"[^\W\d_][\w '/-]{0,59}")
RUNTIME_NAME = re.compile(r"[a-z0-9][a-z0-9_-]{0,39}")
RECORD_SLOT = re.compile(r"\{(?:title|n|repo)\}")
POST_TIME = re.compile(r"[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}(?:\.[0-9]+)?Z")


def same_name(name):
    """A field's or state's name for comparing: no letter case, one space between words."""
    return " ".join(name.split()).casefold()


def real_day(day):
    try:
        datetime.datetime.strptime(day, "%Y-%m-%d")
    except ValueError:
        return False
    return True


def handoff_adapter(name):
    """The handoff record as the runtime adapter declares it, checked whole before anything uses it: the adapter `name`,
    or the only one that declares a record. Stop (exit 1) when there is none, when several do and none is named, and
    when the file is not exactly what the section's comment says."""
    top = os.path.dirname(HERE)                     # core/ in the factory repo, .factory/ in a project
    root = os.path.join(os.path.dirname(top) if os.path.basename(top) == "core" else top, "runtime")
    try:
        found = sorted(d for d in os.listdir(root) if os.path.isfile(os.path.join(root, d, HANDOFF_ADAPTER)))
    except OSError:
        found = []
    if name is None and len(found) > 1:
        raise Stop("cannot tell (several runtime adapters declare a handoff record: %s; name yours with --runtime)"
                   % ", ".join(found))
    if not found or name not in [None] + found:
        raise Stop("cannot tell (%s declares a handoff record, runtime/<adapter>/%s%s)" % (
            "no runtime adapter" if name is None else "no runtime adapter %s" % name, HANDOFF_ADAPTER,
            "; these do: " + ", ".join(found) if found else ""))
    name = name or found[0]

    def bad(why):
        raise Stop("cannot tell (runtime/%s/%s cannot be used: %s)" % (name, HANDOFF_ADAPTER, why))

    def text(value, what, optional=False):
        if value is None and optional:
            return ""
        if not isinstance(value, str) or not value.strip() or CONTROL.search(value) or "<!--" in value or "-->" in value:
            bad("%s is not one line of text" % what)
        return value.strip()

    def names(value, what):
        if not isinstance(value, list) or not value:
            bad("%s is not a list of names" % what)
        out = [text(v, "an entry of %s" % what) for v in value]
        if len(set(map(same_name, out))) != len(out):
            bad("%s holds a name twice" % what)
        return out

    def keys(value, what, required, optional=()):
        if not isinstance(value, dict):
            bad("%s is not a mapping" % what)
        for k in required:
            if k not in value:
                bad("%s has no %s" % (what, k))
        for k in value:
            if k not in required and k not in optional:
                bad("%s has a key that is not known (not shown)" % what)

    try:
        doc = load_yaml(os.path.join(root, name, HANDOFF_ADAPTER))
    except Refused as e:
        bad(one_line(str(e)))
    except (OSError, ValueError, RecursionError):
        bad("it cannot be read")
    keys(doc, "the file", ("outgoing", "new", "state", "pending", "done", "stopped", "with_state", "fields"))
    pending, done, stopped = names(doc["pending"], "pending"), text(doc["done"], "done"), text(doc["stopped"], "stopped")
    states = pending + [done, stopped]
    if len(set(map(same_name, states))) != len(states) or not all(FIELD_NAME.fullmatch(s) for s in states):
        bad("the states are not different names")
    if not isinstance(doc["fields"], list) or not doc["fields"]:
        bad("fields is not a list")
    fields = []
    for k, f in enumerate(doc["fields"], 1):
        what = "field %d" % k
        keys(f, what, ("name",), ("text", "hint", "needs"))
        field = {"name": text(f["name"], "the name of " + what), "text": text(f.get("text"), "the text of " + what, True),
                 "hint": text(f.get("hint"), "the hint of " + what, True), "needs": []}
        if not FIELD_NAME.fullmatch(field["name"]):
            bad("%s has a name that is not plain words" % what)
        if not field["text"] and not field["hint"]:
            bad("%s has neither a text nor a hint" % what)
        if re.search(r"[{}]", RECORD_SLOT.sub("", field["text"])):
            bad("%s uses a placeholder that is not {title}, {n} or {repo}" % what)
        needs = f.get("needs", [])
        if not isinstance(needs, list) or ("needs" in f and not needs):
            bad("the needs of %s are not a list" % what)
        for need in needs:
            keys(need, "a need of " + what, ("say", "match"), ("from",))
            say_, match = text(need["say"], "say of " + what), text(need["match"], "match of " + what)
            start = need.get("from")
            if "from" in need and start not in pending + [done]:
                bad("%s has a from that is not a state of a handoff that goes on" % what)
            try:
                rx = re.compile(match)
                if rx.search(""):
                    bad("%s has a match that any text meets" % what)
            except (re.error, OverflowError, RecursionError):
                bad("%s has a match that is not a regular expression" % what)
            if start is not None and rx.search(field["text"]):
                bad("%s has a match that its own text already meets" % what)
            field["needs"].append({"say": say_, "rx": rx, "from": start})
        fields.append(field)
    known = [same_name(f["name"]) for f in fields]
    if len(set(known)) != len(known):
        bad("two fields have the same name")
    if same_name(COMPOUND_FIELD) in known:
        bad("the field %s is the core's own" % COMPOUND_FIELD)
    roles = {}
    for role in ("outgoing", "new", "state"):
        wanted = same_name(text(doc[role], role))
        if wanted not in known or wanted in roles.values():
            bad("%s does not name a field of its own" % role)
        roles[role] = wanted
    by_name = dict(zip(known, fields))
    with_state = [same_name(n) for n in names(doc["with_state"], "with_state")] if doc["with_state"] != [] else []
    if any(n not in known or n in roles.values() for n in with_state):
        bad("with_state names something that is not a field, or the outgoing, new or state field")
    adapter = {"fields": fields, "names": known + [same_name(COMPOUND_FIELD)], "pending": pending, "done": done,
               "stopped": stopped, "states": states, "with_state": with_state, "new_field": by_name[roles["new"]],
               "state_name": by_name[roles["state"]]["name"]}
    adapter.update(roles)
    if handoff_state(by_name[roles["state"]]["text"], adapter) != pending[0]:
        bad("the text of the state field is not the first pending state")
    if "`{title}`" not in adapter["new_field"]["text"]:
        bad("the text of the new lead's field has no {title} between backticks")
    if not any(need["from"] == done for need in adapter["new_field"]["needs"]):
        bad("the new lead's field has no need from the state %s" % done)
    return adapter


def handoff_state(value, adapter):
    """The state a State field holds, as the adapter spells it, or None: the name the field starts with, up to a
    delimiter or the end. What follows the delimiter is a note, never read, whatever states it names. `probingXYZ`,
    `handed overish`, `probing or granted` and `not probing` start with no state."""
    names = sorted(adapter["states"], key=len, reverse=True)
    m = re.match(r"""\s*(?:[-+][ \t]+)?[\s*_`"“”]*(%s)(?![^\W_]|-)[*_`"“”]*[ \t]*(?:[,;:.(\[–—\n]|-[ \t]|\Z)"""
                 % "|".join(r"\s+".join(map(re.escape, s.split())) for s in names), value, re.IGNORECASE)
    return {same_name(s): s for s in names}[same_name(m.group(1))] if m else None


def handoff_fields(body, names):
    """The record's fields: {name: [each occurrence's text]} for the canonical `names` (the adapter's and Compound), as
    the section's comment says."""
    label = "|".join(r"[ \t]+".join(map(re.escape, n.split())) for n in sorted(names, key=len, reverse=True))
    bullet = re.compile(r"[-*+][ \t]+\*\*[ \t]*(%s)[ \t]*(?::[ \t]*\*\*|\*\*[ \t]*:)(.*)" % label, re.IGNORECASE)
    title = re.compile(r"\**(%s)[ \t]*(?:\*\*)?:?(?:\*\*)?(?:[ \t]*\(.*\))?\**:?" % label, re.IGNORECASE)
    found, lines, level, blank = {n: [] for n in names}, None, 0, False      # level 0: inside a bullet's field

    def start(name):
        found[same_name(name)].append([])
        return found[same_name(name)][-1]
    for line in report_text(body, RECORD_FENCE).splitlines():
        m = bullet.fullmatch(line)
        if m:
            lines, level, blank = start(m.group(1)), 0, False
            lines.append(m.group(2))
            continue
        h = RECORD_HEADING.fullmatch(line)
        if h:
            m = title.fullmatch(h.group(2))
            if m:
                lines, level = start(m.group(1)), len(h.group(1))
            elif len(h.group(1)) <= level or not level:
                lines = None
            continue                    # a heading's own words are never a field's text
        if lines is None:
            continue
        if not level and not line.strip():
            blank = True
        elif not level:
            if line[0] not in " \t" and (LABELLED.match(line) or (blank and not re.match(r"[-*+][ \t]|[0-9]+[.)][ \t]",
                                                                                         line))):
                lines = None            # the next item, or a paragraph after the list: not this field's text
                continue
            blank = False
        lines.append(line)
    return {n: ["\n".join(v) for v in values] for n, values in found.items()}


def filled(value):
    return re.search(r"[^\W_]", value) is not None


def handoff_record(comment, adapter):
    """One comment of the status issue, read as a handoff record: its link, times, heading (`kind`: "lead", "stopped" or
    None), fields, state, and whether it is an attempt at a handoff: headed as one, or a comment whose first line speaks
    of a handoff and that has both leads' fields (a record in the wrong words must not hide behind an older one)."""
    first = first_line(comment["body"])
    r = {"url": comment["url"] or "a comment without a link", "created": None, "first": first,
         "kind": "stopped" if STOPPED_HEAD.match(first) else "lead" if HANDOFF_HEAD.match(first) else None,
         "fields": handoff_fields(comment["body"], adapter["names"])}
    if comment["created"] and POST_TIME.fullmatch(comment["created"]):
        try:
            r["created"] = datetime.datetime.strptime(comment["created"][:19], "%Y-%m-%dT%H:%M:%S").replace(
                tzinfo=datetime.timezone.utc)
        except ValueError:
            pass
    state = the_field(r, adapter["state"])
    r["state"] = handoff_state(state, adapter) if state else None
    r["attempt"] = bool(r["kind"] or (HANDOFF_LIKE.search(first) and r["fields"][adapter["outgoing"]]
                                      and r["fields"][adapter["new"]]))
    return r


def the_field(r, name):
    """A field's text when it is there once and filled in, else None."""
    values = r["fields"][name]
    return values[0] if len(values) == 1 and filled(values[0]) else None


def outgoing_id(need, value, r, adapter):
    """The id a need of the new lead's field finds in `value`, when the outgoing lead's field has every id it finds
    there: then the new lead's own is not in the record. Else None, as for a need whose regex has no group `id`."""
    if need["from"] != adapter["done"] or "id" not in need["rx"].groupindex:
        return None
    ids = [m.group("id") for m in need["rx"].finditer(value)]
    old = {m.group("id") for v in r["fields"][adapter["outgoing"]] for m in need["rx"].finditer(v)}
    return ids[0] if ids and old.issuperset(ids) else None


def new_lead_named(r, adapter):
    """Whether the record holds what the new lead's field needs once the handoff is done: its own thread."""
    value = the_field(r, adapter["new"])
    return value is not None and all(need["rx"].search(value) and outgoing_id(need, value, r, adapter) is None
                                     for need in adapter["new_field"]["needs"] if need["from"] == adapter["done"])


def found(text, limit=100):
    """What a record holds, for a repair line: one line, in quotes, cut short."""
    text = one_line(text)
    return '"%s"' % (text if len(text) <= limit else text[:limit] + "...") if filled(text) else "nothing"


def handoff_outcome(r, adapter):
    """How an attempt stands: ("ended" | "pending" | "unclear", why). A new attempt may follow only an ended one, and
    ended is always shown by the record, never taken from what it does not say: the done state with the new lead's
    thread, the stopped state under a stopped heading, or, in a record from before there was a state, that thread."""
    state, stopped = r["state"], r["kind"] == "stopped"
    if r["fields"][adapter["state"]]:
        if state is None:
            values = r["fields"][adapter["state"]]
            return "unclear", ("it has %d %s fields" % (len(values), adapter["state_name"]) if len(values) > 1 else
                               "its %s field does not start with a state: found %s"
                               % (adapter["state_name"], found(first_line(values[0]))))
        if stopped != (state == adapter["stopped"]):
            return "unclear", "its heading and its state (%s) disagree" % state
        if state in adapter["pending"]:
            return "pending", "state %s" % state
        if state == adapter["done"] and not new_lead_named(r, adapter):
            return "unclear", "its state is %s, but it does not name the new lead's thread" % state
        return "ended", "state %s" % state
    if (r["kind"] == "lead" and adapter["with_state"] and new_lead_named(r, adapter)
            and not any(r["fields"][n] for n in adapter["with_state"])):
        return "ended", "a record from before there was a state, which names the new lead's thread"
    return "unclear", "it has no %s field" % adapter["state_name"]


def planned_title(r, adapter):
    """The planned title: ((title, number), None), or (None, what was expected and found). It is the first text between
    backticks in the new lead's field, where plan writes it, and all of it; a title later in the field is a note."""
    span = CODE_SPAN.search(the_field(r, adapter["new"]) or "")
    m = LEAD_TITLE.fullmatch(span.group(2)) if span else None
    if m and real_day(m.group(2)):
        return (m.group(0), int(m.group(1))), None
    return None, ('expected the planned title "Lead Agent #<n> (<YYYY-MM-DD>)" between the first backticks, found %s'
                  % found(span.group(2) if span else ""))


def lead_number(r, adapter):
    """The number of the newest lead the record names, or None: the planned title's. Without a readable one, the highest
    that the new lead's field could mean (in a title of today, or in any older form on its first line), else that the
    outgoing lead's field could: a number too many is skipped, a number used twice makes two leads of one name."""
    planned = planned_title(r, adapter)[0]
    if planned:
        return planned[1]
    for name in (adapter["new"], adapter["outgoing"]):
        numbers = [int(n) for v in r["fields"][name] for n in LEAD_NUMBER.findall(first_line(v))
                   + [m.group(1) for m in LEAD_TITLE.finditer(v)]]
        if numbers:
            return max(numbers)
    return None


def handoff_args(args, usage, flags):
    """({flag: value}, [the other arguments]) of a handoff verb; every flag takes a value, once."""
    values, rest, i = {}, [], 0
    while i < len(args):
        flag, eq, value = args[i].partition("=")
        if flag in flags:
            if not eq:
                i += 1
                value = args[i] if i < len(args) else ""
            if flag in values or not value.strip():
                raise Stop("%s takes one value, once; usage: %s" % (flag, usage), 64)
            values[flag] = value.strip()
        elif args[i].startswith("-"):
            raise Stop("unknown argument (not shown); usage: %s" % usage, 64)
        else:
            rest.append(args[i])
        i += 1
    if "--runtime" in values and not RUNTIME_NAME.fullmatch(values["--runtime"]):
        raise Stop("--runtime is the name of a folder under runtime/; usage: %s" % usage, 64)
    return values, rest


def handoff_board(runtime):
    """(project, adapter, the status issue's number, every comment of it read as a record, oldest first)."""
    project = Project()
    adapter = handoff_adapter(runtime)
    use_remote_repo(project, any_checkout=True)
    issue, comments = status_board(StatusGitHub(project))
    return project, adapter, issue["number"], [handoff_record(c, adapter) for c in comments]


def handoff_plan(args, usage):
    values, rest = handoff_args(args, usage, ("--highest", "--runtime"))
    highest = values.get("--highest", "")
    if rest or not re.fullmatch(r"none|[1-9][0-9]{0,5}", highest):
        raise Stop("give the highest number among the lead thread titles (--highest <k>), or --highest none when the "
                   "whole list was read and none has a number; the runtime adapter's handoff says how to find it; "
                   "usage: %s" % usage, 64)
    project, adapter, _, records = handoff_board(values.get("--runtime"))
    last = next((r for r in reversed(records) if r["attempt"]), None)
    if last:
        how, why = handoff_outcome(last, adapter)
        planned, why_not = planned_title(last, adapter)
        planned = 'planned title "%s"' % planned[0] if planned else "no readable planned title: " + why_not
        if how == "pending":
            raise Stop("a handoff is pending (%s, %s, %s): resume that attempt from its state, with its saved title and "
                       "launch id, as the runtime adapter's handoff says; nothing new was planned. A state is written "
                       "only when the adapter's steps have reached it, never to make plan succeed"
                       % (last["url"], why, planned), 3)
        if how == "unclear":
            raise Stop("the latest handoff record does not say how its handoff ended (%s: %s; %s): nothing new was "
                       "planned, since that attempt may have started a lead. Look for its thread with the runtime "
                       "adapter's search before a retry, then write into that record the state its steps have really "
                       "reached, and go on from there" % (last["url"], why, planned), 3)
    recorded = lead_number(last, adapter) if last else None
    seen = None if highest == "none" else int(highest)
    n = max(recorded or 0, seen or 0) + 1
    now = datetime.datetime.now(datetime.timezone.utc)
    day = now.astimezone().strftime("%Y-%m-%d")     # the machine's local date; the heading's time is UTC
    title = "Lead Agent #%d (%s)" % (n, day)
    fill = {"{title}": title, "{n}": str(n), "{repo}": project.repo().replace("/", "-")}
    out = ["## Lead handoff %s UTC" % now.strftime("%Y-%m-%d %H:%M"), ""]
    for f in adapter["fields"] + [{"name": COMPOUND_FIELD, "text": "", "hint": COMPOUND_HINT}]:
        out.append(" ".join(["- **%s:**" % f["name"]]
                            + ([RECORD_SLOT.sub(lambda m: fill[m.group(0)], f["text"])] if f["text"] else [])
                            + (["<!-- %s -->" % f["hint"]] if f["hint"] else [])))
    for ln in out:
        say(ln)
    note('factory handoff plan: lead #%d (highest in the record: %s, in the titles: %s), local date %s, title "%s"; '
         "nothing was posted" % (n, recorded or "none", seen or "none", day, title))
    return 0


def handoff_problems(r, before, adapter, title):
    """What to repair in a record, one line each: its heading, each field, the new lead's title and number."""
    out, state = [], r["state"]
    planned, why_not = planned_title(r, adapter)
    word = "Stopped lead handoff" if state == adapter["stopped"] else "Lead handoff"
    m = HANDOFF_FORM.fullmatch(r["first"])
    if not m or (r["kind"] == "stopped") != (state == adapter["stopped"]):
        out.append('heading: expected "%s <YYYY-MM-DD HH:MM> UTC"%s, found %s'
                   % (word, " (the state is %s)" % state if m and state else "", found(r["first"])))
    if m:
        try:
            at = datetime.datetime.strptime(m.group(1), "%Y-%m-%d %H:%M").replace(tzinfo=datetime.timezone.utc)
        except ValueError:
            out.append("heading: %s UTC is not a real time" % m.group(1))
        else:
            if r["created"] is None:
                note("factory handoff check: GitHub gave no time for the comment, so the heading's time was not compared")
            else:
                away = int(abs((at - r["created"]).total_seconds()) // 60)
                if away > HANDOFF_DRIFT:
                    out.append("heading: its time is %d minutes from when the record was posted (%s UTC)"
                               % (away, r["created"].strftime("%Y-%m-%d %H:%M")))
    order = adapter["pending"] + [adapter["done"]]
    for f in adapter["fields"] + [{"name": COMPOUND_FIELD, "needs": []}]:
        name = same_name(f["name"])
        values = r["fields"][name]
        if len(values) > 1:
            out.append("twice: %s is there %d times; keep one" % (f["name"], len(values)))
        elif not values:
            out.append('missing: %s (a line "- **%s:** ...")' % (f["name"], f["name"]))
        elif not filled(values[0]):
            out.append('empty: %s (write "none" when there is nothing)' % f["name"])
        else:
            for need in f["needs"]:
                due = need["from"] is None or (state in order and order.index(state) >= order.index(need["from"]))
                if due and not need["rx"].search(values[0]):
                    out.append("%s: expected %s, found %s" % (f["name"], need["say"], found(values[0])))
                elif due and name == adapter["new"] and outgoing_id(need, values[0], r, adapter):
                    out.append("%s: expected %s that the outgoing lead's field does not have, found only %s"
                               % (f["name"], need["say"], found(outgoing_id(need, values[0], r, adapter))))
            if name == adapter["state"] and state is None:
                out.append("%s: expected the field to start with one of %s, then a comma, semicolon, colon, full stop, "
                           "bracket, dash or line break before any note, found %s"
                           % (f["name"], ", ".join(adapter["states"]), found(first_line(values[0]))))
            if name == adapter["outgoing"] and state == adapter["done"]:
                # Its own title has the highest number there but the new lead's: a note may name both that and older ones.
                titles = [(int(m.group(1)), m.group(0)) for m in LEAD_TITLE_START.finditer(values[0])
                          if not planned or int(m.group(1)) != planned[1]]
                own = [t for n, t in titles if n == max(titles)[0]]
                ends = [e for e in map(LEAD_TITLE_ENDED.fullmatch, own) if e]
                if own and not any(real_day(e.group(1)) and real_day(e.group(2)) for e in ends):
                    out.append('%s: expected its title with the end date, "Lead Agent #<n> (<start> → <end>)", found %s'
                               % (f["name"], found(own[-1])))
            if name == adapter["new"] and not planned:
                out.append("%s: %s" % (f["name"], why_not))
    earlier = lead_number(before, adapter) if before else None
    if planned and earlier and planned[1] <= earlier:
        out.append("%s: #%d is not above #%d, the number in the record before it"
                   % (adapter["new_field"]["name"], planned[1], earlier))
    if title is not None and planned and one_line(title) != planned[0]:
        out.append('title: this thread is "%s", the record plans "%s"; rename no other thread'
                   % (one_line(title)[:200], planned[0]))
    return out


def handoff_check(args, usage):
    values, rest = handoff_args(args, usage, ("--title", "--runtime"))
    if len(rest) > 1 or (rest and not POSTED_COMMENT.fullmatch(rest[0])):
        raise Stop("give one comment id or link, or none for the latest record; usage: %s" % usage, 64)
    _, adapter, number, records = handoff_board(values.get("--runtime"))
    # A handoff given up in good order is no lead's record: the latest one is the latest attempt but those.
    live = [r for r in records if r["attempt"]
            and not (r["kind"] == "stopped" and r["state"] == adapter["stopped"])]
    if rest:
        cid = POSTED_COMMENT.fullmatch(rest[0]).group(1)
        r = next((x for x in records if x["url"].endswith("#issuecomment-" + cid)), None)
        if r is None:
            say("record: this comment is not on the status issue #%d" % number)
            return 2
    elif not live:
        say("record: there is no Lead handoff record on the status issue #%d" % number)
        return 2
    else:
        r = live[-1]
    if r["kind"] == "stopped" and r["state"] == adapter["stopped"]:
        say("record: this handoff was stopped; no lead resumes from it (%s)" % r["url"])
        return 2
    at = records.index(r)
    before = next((x for x in reversed(records[:at]) if x["attempt"]), None)
    problems = handoff_problems(r, before, adapter, values.get("--title"))
    if live and records.index(live[-1]) > at:
        problems.append("record: a newer Lead handoff record exists: %s" % live[-1]["url"])
    for line in problems:
        say(line)
    if problems:
        note("factory handoff check: %d to repair in %s; advice only, it changes nobody's role"
             % (len(problems), r["url"]))
        return 2
    say("handoff record complete: %s (state %s)" % (r["url"], r["state"]))
    return 0


def cmd_handoff(args):
    usage = COMMANDS["handoff"][1]
    if any(a in ("-h", "--help") for a in args):
        say(usage)
        return 0
    verb = args[0] if args else ""
    if verb not in ("plan", "check"):
        raise Stop("say plan or check; usage: %s" % usage, 64)
    try:
        return (handoff_plan if verb == "plan" else handoff_check)(args[1:], usage)
    except (Stop, GitHubError) as e:     # one message, and exit 1 always says "cannot tell"
        why, code = one_line(str(e)), getattr(e, "code", 1)
        if code == 1 and not why.startswith("cannot tell"):
            why = "cannot tell (%s)" % why
        note("factory handoff %s: %s" % (verb, why))
        return code


# --- ready -----------------------------------------------------------------------------------------------------------

def cmd_ready(args):
    flags = _parse_flags(args, {"--json"}, COMMANDS["ready"][1])
    github = GitHub(Project())
    open_numbers, full, checks, changed = read_board(github, ("status:ready", "status:blocked"))
    rows, left_out, not_free = [], [], []
    for n in sorted(full):
        issue, result = full[n], checks[n]
        labels = labels_of(issue)
        if not result["free"]:
            if "status:ready" in labels:
                not_free.append((n, why_blocked(result)))
            continue
        how = "status:ready" if "status:ready" in labels else "blockers done"
        if result["done"]:
            how += ": " + done_text(result)
        if "agent:human" in labels or "type:epic" in labels:
            left_out.append((n, "agent:human" if "agent:human" in labels else "type:epic"))
            continue
        rows.append((issue, how))
    graph = dependents_graph(github, full, checks, [i["number"] for i, _ in rows], open_numbers)
    paths = {i["number"]: critical_path(graph, i["number"]) for i, _ in rows}

    def key(row):
        i = row[0]
        p = priority_of(i)
        jq = jumps_queue(i)
        return (0 if jq == RED_FIX else 1 if jq else 2, milestone_key(i), 10 if p is None else p, -paths[i["number"]], i["number"])

    rows.sort(key=key)
    notes = [x for n in sorted(checks) for x in ("#%d: %s" % (n, y) for y in checks[n]["notes"])]
    if "--json" in flags:
        say(json.dumps({"ready": [{"number": i["number"], "title": i["title"], "tiers": tiers_of(i),
                                   "milestone": milestone_text(i), "owned_paths": owned_paths(i["body"]),
                                   "jumps_queue": jumps_queue(i), "critical_path": paths[i["number"]],
                                   "why": how} for i, how in rows],
                        "left_out": [{"number": n, "why": w} for n, w in left_out],
                        "ready_but_blocked": [{"number": n, "why": w} for n, w in not_free],
                        "changed": [{"number": n} for n in changed],
                        "notes": notes, "order": ORDER_NOTE}, sort_keys=True))
        return 0
    if not rows:
        say("Nothing can start now.")
    for i, how in rows:
        tiers = tiers_of(i)
        tier = tiers[0] if len(tiers) == 1 else ("no tier" if not tiers else "several tiers")
        say("#%d  %s  milestone: %s  %s" % (i["number"], tier, milestone_text(i), i["title"]))
        owned = owned_paths(i["body"])
        say("      owned paths: %s" % (", ".join(owned) if owned else "none listed"))
        extra = []
        if jumps_queue(i):
            extra.append("jumps the queue (%s)" % jumps_queue(i))
        if paths[i["number"]]:
            extra.append("unblocks %d open issue%s" % (paths[i["number"]], "s" if paths[i["number"]] > 1 else ""))
        if len(tiers) != 1:
            extra.append("claim refuses it until it has one tier label")
        say("      %s%s" % (how, "".join("; " + x for x in extra)))
    for n in changed:
        say("note: #%d changed between the list and its read (claimed, closed or moved); left out" % n)
    for n, w in left_out:
        say("left out: #%d (%s, for a person)" % (n, w) if w == "agent:human" else
            "left out: #%d (%s: propose a breakdown first)" % (n, w))
    for n, w in not_free:
        say("left out: #%d is status:ready but blocked: %s" % (n, w))
    for x in notes:
        say("note: %s" % x)
    say(ORDER_NOTE)
    return 0


# --- unblock ---------------------------------------------------------------------------------------------------------

def cmd_unblock(args):
    flags = _parse_flags(args, {"--apply", "--json"}, COMMANDS["unblock"][1])
    apply = "--apply" in flags
    project = Project()
    github = GitHub(project)
    if apply:
        require_not_paused(project, github)
    _, full, checks, changed = read_board(github, ("status:blocked",))
    # An epic is a breakdown, never built itself: it is never proposed or moved to status:ready, as ready leaves it out.
    epics = sorted(n for n in checks if EPIC_LABEL in labels_of(full[n]))
    free = sorted(n for n, c in checks.items() if c["free"] and n not in epics)
    still = sorted(n for n, c in checks.items() if not c["free"] and n not in epics)
    moved, unconfirmed, failed = [], [], []
    if apply:
        for i, n in enumerate(free):
            PROGRESS.count("moving %d issue%s to status:ready" % (len(free), "" if len(free) == 1 else "s"), i + 1,
                           len(free))
            # Each move is its own step: the emergency stop is checked again right before it, so a pause set while
            # this runs stops every move still to come (board.md › Pause).
            try:
                require_not_paused(project, github)
            except Stop as e:
                failed.extend((m, "not moved: %s" % e.message, e.code) for m in free[i:])
                break
            try:
                again = guarded_move(github, n, (full[n], checks[n]), remove=["status:blocked"],
                                     add=["status:ready"], require_line=True)
            except Stop as e:
                failed.append((n, e.message, e.code))
                continue
            except Unconfirmed as e:
                unconfirmed.append(n)
                failed.append((n, str(e), 1))
                continue
            except GitHubError as e:
                failed.append((n, str(e), 1))
                continue
            moved.append(n)   # the label moved and was read back: it counts as moved whatever happens to the comment
            # The comment is a write of its own: the pause is checked again right before it.
            try:
                require_not_paused(project, github)
            except Stop as e:
                failed.append((n, "moved to status:ready; its comment was not posted: %s" % e.message, e.code))
                failed.extend((m, "not moved: %s" % e.message, e.code) for m in free[i + 1:])
                break
            try:
                github.comment(n, "🤖 factory unblock: every blocker is done (%s); moved to status:ready.\n"
                               % done_text(again))
            except GitHubError as e:
                failed.append((n, "moved to status:ready, but the comment failed: %s" % e, 1))
    if "--json" in flags:
        say(json.dumps({"unblocked" if apply else "can_unblock":
                        [{"number": n, "done": [b for b, _ in checks[n]["done"]]} for n in (moved if apply else free)],
                        "unconfirmed": [{"number": n} for n in unconfirmed],
                        "changed": [{"number": n} for n in changed],
                        "still_blocked": [{"number": n, "why": why_blocked(checks[n])} for n in still],
                        "left_out": [{"number": n, "why": EPIC_LABEL} for n in epics],
                        "failed": [{"number": n, "why": m} for n, m, _ in failed],
                        "notes": [{"number": n, "note": x} for n in sorted(checks) for x in checks[n]["notes"]]},
                       sort_keys=True))
    else:
        if not checks:
            say("No open issue is status:blocked.")
        for n in free:
            verb = ("moved to status:ready" if n in moved else
                    "label edit sent, not confirmed" if n in unconfirmed else ("not moved" if apply else "can move"))
            say("#%d  %s: every blocker is done (%s)  %s" % (n, verb, done_text(checks[n]), full[n]["title"]))
        for n in still:
            say("#%d  still blocked: %s  %s" % (n, why_blocked(checks[n]), full[n]["title"]))
        for n in epics:
            say("left out: #%d (%s: propose a breakdown first)" % (n, EPIC_LABEL))
        for n in sorted(checks):
            for x in checks[n]["notes"]:
                say("note: #%d: %s" % (n, x))
        for n in changed:
            say("note: #%d changed between the list and its read (claimed, closed or moved); left out" % n)
        if free and not apply:
            say("Run factory unblock --apply to move %s to status:ready." % _nums(free))
    if apply:
        # What changed and where, as the last line: on stdout, or on stderr with --json, whose stdout is the JSON alone.
        done = ("moved %s from status:blocked to status:ready: %s" % (_nums(moved), ", ".join(
            issue_link(project, n) for n in moved)) if moved else "moved nothing to status:ready")
        if "--json" in flags:
            note("factory unblock: %s" % done)
        else:
            say(done)
    for n, m, _ in failed:
        note("factory unblock: #%d: %s" % (n, m))
    if failed:
        return 3 if all(code == 3 for _, _, code in failed) else 1
    return 0


# --- claim -----------------------------------------------------------------------------------------------------------

def cmd_claim(args):
    usage = COMMANDS["claim"][1]
    if any(a in ("-h", "--help") for a in args):
        say(usage)
        return 0
    if len(args) != 1 or not re.fullmatch(r"#?[1-9][0-9]{0,9}", args[0]):
        raise Stop("give one issue number; usage: %s" % usage, 64)
    n = int(args[0].lstrip("#"))
    project = Project()
    github = GitHub(project)
    require_not_paused(project, github)
    PROGRESS.step("reading issue #%d" % n)
    issue = github.issue(n)
    labels = labels_of(issue)

    def refuse(why):
        raise Stop("refused: #%d %s; nothing changed" % (n, why), 3)

    if issue["state"] != "OPEN":
        refuse("is closed")
    if labels & set(CLAIMED):
        refuse("is already claimed (%s)" % ", ".join(sorted(labels & set(CLAIMED))))
    tiers = tiers_of(issue)
    if not tiers:
        refuse("has no tier label (tier:deep, tier:standard or tier:light); give it one first")
    if len(tiers) > 1:
        refuse("has several tier labels (%s); keep one" % ", ".join(tiers))
    if "agent:human" in labels:
        refuse("is agent:human: only a person does it")
    status = status_of(issue)
    if status not in (["status:ready"], ["status:blocked"]):
        refuse("is not ready (status: %s)" % (", ".join(status) or "none"))
    require_line = status == ["status:blocked"]
    PROGRESS.step("checking the blockers of #%d" % n)
    result = Board(github).check(issue, require_line)
    if not result["free"]:
        refuse("is blocked: %s" % why_blocked(result))
    try:
        guarded_move(github, n, (issue, result), remove=status, add=["status:in-progress"], require_line=require_line)
    except Unconfirmed as e:
        say("claim of #%d sent (%s -> status:in-progress), not confirmed: check %s" % (n, status[0],
                                                                                    issue_link(project, n)))
        raise Stop(str(e), 1)
    for x in result["notes"]:
        say("note: %s" % x)
    say("claimed #%d (%s): %s -> status:in-progress: %s" % (n, tiers[0], status[0], issue_link(project, n)))
    return 0


# --- the machine settings (docs/factory-yaml.md › Machine settings) ----------------------------------------------------

def core_defaults():
    """The core's defaults.yaml, one folder up from this file (core/defaults.yaml, .factory/defaults.yaml)."""
    try:
        d = load_yaml(os.path.join(HERE, "..", "defaults.yaml"))
    except (Refused, OSError, UnicodeDecodeError):
        d = None
    if not isinstance(d, dict):
        raise Stop("the core's defaults.yaml (one folder up from factory) is missing or cannot be read; restore the core "
                   "files with factory update")
    return d


def machine_limits():
    """{heavy, test_workers}: ~/.factory/machine.yaml › limits over the machine section of the core's defaults.yaml.
    The file is machine state: factory-safe-paths.py's open_machine_file() opens HOME (trusted as the home), then
    ~/.factory, then the file, each by descriptor; the last two are never followed through a link and are checked by
    their rule (as the slots' folders are), the same walk factory doctor's machine
    check and factory settings read it with, and an unsafe one stops the run with its reason. The text read from that
    descriptor is judged by factory-doctor's machine check; a file it fails stops the run, and nothing is guessed."""
    machine = core_defaults().get("machine")
    core = machine.get("limits") if isinstance(machine, dict) else None
    limits = dict(core) if isinstance(core, dict) else {}
    try:
        paths = _load_paths()
    except BaseException:  # noqa: B036 (one fixed refusal)
        raise Stop("factory-safe-paths.py is missing or broken next to factory; restore the core files with factory "
                   "update")
    try:
        fd = paths.open_machine_file()
    except paths.Unsafe as e:
        raise Stop(str(e))
    if fd is not None:
        del _doctor.OUT[:]
        try:
            doc = _doctor.check_machine("~/.factory/machine.yaml", fd)
        finally:
            os.close(fd)
            del _doctor.OUT[:]
        if not isinstance(doc, dict):
            raise Stop("~/.factory/machine.yaml is not valid; run factory doctor for what to fix")
        own = doc.get("limits")
        limits.update(own if isinstance(own, dict) else {})
    out = {}
    for k in ("heavy", "test_workers"):
        lo, hi = _doctor.MACHINE_LIMITS[k]
        v = limits.get(k)
        if not _int(v) or not lo <= v <= hi:
            raise Stop("machine.limits.%s has no usable value (neither ~/.factory/machine.yaml nor the core's defaults "
                       "give one from %d to %d); run factory doctor" % (k, lo, hi))
        out[k] = v
    return out


def _verify_workers(limit):
    """The worker count of a verify run: the caller's FACTORY_TEST_WORKERS when it is digits only, from 1 up to the
    machine's limit; otherwise the limit, with one line saying so (a value with anything but printable ASCII is not
    echoed)."""
    raw = os.environ.get("FACTORY_TEST_WORKERS")
    if raw is None:
        return limit
    if re.fullmatch(r"[0-9]{1,9}", raw) and 1 <= int(raw) <= limit:
        return int(raw)
    shown = "FACTORY_TEST_WORKERS=%s" % raw if re.fullmatch(r"[ -~]{0,40}", raw) else "FACTORY_TEST_WORKERS"
    note("factory verify: %s is not a whole number from 1 to %d (the machine limit); using %d workers"
         % (shown, limit, limit))
    return limit


# --- the machine's slots (docs/factory-yaml.md › Machine settings, "How leads share it") -----------------------------

# A pool is a folder, ~/.factory/locks/<pool>/, shared by every project and session on the machine. Each process that
# wants a slot joins a queue: one file per process, named by its ticket (12 digits, one more than the highest ticket
# there, created with O_EXCL), holding {pid, since}. The process keeps an exclusive flock on its file for as long as it
# waits or holds, and the command it runs in the slot inherits that open file (and with it the lock), as does
# everything the command starts that keeps it. The kernel drops the lock when the last of them ends, in any way, so an
# unlocked entry is a dead holder's and whoever sees it removes it; a wrapper killed with SIGKILL leaves the slot held
# for as long as its command still runs. Fair, first come first served: a process holds a slot when fewer than the
# pool's limit of live entries have a lower ticket; it waits otherwise, reading the limit again on every poll. Each
# entry's rank only falls as the entries ahead of it end, so no more than the limit hold at once (a limit lowered while
# slots are held applies to the next one taken). The folders and the entries are machine state: opened by descriptor
# and checked by factory-safe-paths.py's rule (a real folder or regular file of yours, no symbolic link, no hard link,
# no group or other write), and one that breaks it stops the run. Limits, stated plainly: a process the command leaves
# running in the background after a wrapper died keeps the slot until it ends or closes the file; and the folder must
# be on a local disk (flock).
#
# Queue now, start later (lock heavy --wait-only, #572). A harness call has a time limit, so waiting in line and then
# running a long heavy command in the same call can lose the run. --wait-only joins the queue with a shared flock and
# a claim in its entry (the SHA-256 of a random code, never the code), waits in line in the foreground, and prints the
# claim "<ticket>:<code>" once at the start. When its ticket reaches a slot, it forks one holder (its own session, no
# output, nothing but the entry and the folder open) and exits, which ends the call. The holder keeps the entry's lock
# for --hold minutes at most (default HOLD_DEFAULT, at most HOLD_MAX), then gives the ticket back, and it ends sooner
# when anyone appends to the entry. Only a run of factory verify or factory lock heavy -- with
# FACTORY_LOCK_HEAVY_CLAIM=<ticket>:<code> in its environment takes the ticket; a plain command with the variable set
# does not, and the slot-reached line says so. That run opens the entry, checks the code against the claim, takes its
# own shared flock on the same entry and appends one line: the holder sees the entry grow, closes its descriptor and
# ends, and the entry stays held by the run, which then waits in line from that ticket's place as any other run. A
# claim is used once: the check and the append run under the pool's claims.lock (an exclusive flock), and an entry
# that already holds a claimed_by, dropped_by or expired_at line refuses every later claim, so one ticket runs one
# command. Without the right code it joins at the back. Who may claim: the folder and the entry are the user's own
# (the safe-path rule), so only the same user on this machine can open the entry, and the code a run needs is printed
# to the caller of --wait-only only; a process that guesses the ticket's name does not have it. A dead holder or
# waiter leaves an unlocked entry that the next poll removes, as for every entry, so neither ever blocks the queue.
#
# Three more rules keep a held ticket from idling (#688). (1) A hold that runs out with no claim is not silent: under
# claims.lock the holder appends {expired_at} to the entry (so a late claim is refused, not raced), then writes a
# record expired-<epoch>-<ticket> next to the entries ({ticket, since, until, expired_at, folder}, never the claim)
# before it gives the ticket back; the dashboard shows it, so a heavy run started outside the lock is seen. Each new
# record removes those older than EXPIRED_KEEP. (2) One held ticket per folder: the entry's first line names the folder
# the --wait-only run was called from (the top of its git checkout or worktree, else the folder itself, resolved), and
# a new --wait-only from that folder first gives back every ticket of the folder that a holder keeps for an unused
# claim, with a dropped_by line under claims.lock, as a claiming run gives one back. It needs no code (the folder is
# the proof, and only the same user can open the entries) and prints none. Tickets of one folder still in line are
# settled when they reach a slot: that step (the checks, then the fork, up to the holder's own line in the entry) runs
# under claims.lock, and the older ticket keeps the slot. A newer one that reaches a slot while an older one of its
# folder is held gives itself back; an older one that reaches a slot gives back the newer ones held. A ticket a run
# claimed, and every other folder's, is never touched, and first come first served is unchanged.
# (3) factory lock heavy --give-back, with the claim in FACTORY_LOCK_HEAVY_CLAIM, gives a ticket back on purpose: the
# same check as a claim, then a dropped_by line; a wrong or used claim is refused and changes nothing.
LOCK_POLL = 0.25
JOIN_AGE = 60           # seconds an empty, unlocked entry counts as a joiner still writing it, not as a dead one
TICKET = re.compile(r"[0-9]{12}")
HELD = re.compile(r"([0-9]{12}):([0-9]{1,9})")   # FACTORY_LOCK_<POOL>: the held ticket and its inherited descriptor
CLAIM = re.compile(r"([0-9]{12}):([0-9a-f]{32})")  # FACTORY_LOCK_<POOL>_CLAIM: a ticket --wait-only holds, and its code
CLAIM_HASH = re.compile(r"[0-9a-f]{64}")      # what an entry keeps of its claim code (claim_hash)
# Minutes a held ticket waits for its claim. The default covers the wake and the start of step 2; the cap leaves five
# minutes more for a slow wake and keeps the most a forgotten claim can idle a slot at a quarter of an hour (#688).
HOLD_DEFAULT, HOLD_MAX = 10, 15
EXPIRED = re.compile(r"expired-([0-9]{10})-([0-9]{12})")   # an unclaimed expiry's record (rule 1 above)
EXPIRED_KEEP = 3600     # seconds a record stays; the dashboard shows it for less
USED = ("claimed_by", "dropped_by", "expired_at")         # a line of any of these uses a ticket's claim up
MAX_FOLDER = 4096       # bytes of the queueing folder kept in an entry; a longer one is not kept
HOLDER_WAIT = 10        # seconds a promotion keeps claims.lock at most while its new holder writes its line


def _load_paths():
    spec = importlib.util.spec_from_file_location("factory_safe_paths", os.path.join(HERE, "factory-safe-paths.py"))
    mod = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(mod)
    return mod


def open_pool(pool):
    """~/.factory/locks/<pool>/ as a folder descriptor, every folder from ~/.factory down opened and checked by
    factory-safe-paths.py's rule (created 0700 when missing); an unsafe one stops the run before anything is read."""
    try:
        paths = _load_paths()
    except BaseException:  # noqa: B036 (one fixed refusal)
        raise Stop("factory-safe-paths.py is missing or broken next to factory; restore the core files with factory "
                   "update")
    fds = []
    try:
        fds.append(paths.open_home("the machine's slots (~/.factory/locks/)"))
        fds.append(paths.open_at(fds[-1], ".factory", "~/.factory", True, True))
        fds.append(paths.open_at(fds[-1], "locks", "~/.factory/locks", True, True))
        pool_fd = paths.open_at(fds[-1], pool, "~/.factory/locks/" + pool, True, True)
    except paths.Unsafe as e:
        raise Stop(str(e))
    finally:
        for fd in fds:
            os.close(fd)
    return paths, pool_fd


class Slot:
    """One slot of a machine-wide pool: take() waits in line for it, give_back() leaves. `limit` is a function that
    returns the pool's current limit. A process that already holds this pool's slot (factory verify run under factory
    lock heavy) finds it in FACTORY_LOCK_<POOL> as "<ticket>:<descriptor>" and uses it, without queueing again, only
    when that descriptor is open in it and is that live entry. A run with FACTORY_LOCK_<POOL>_CLAIM takes over the
    ticket a --wait-only run holds for it (the comment above), and waits in line from there."""

    def __init__(self, pool, limit):
        self.pool, self.limit = pool, limit
        self.paths, self.dirfd = open_pool(pool)
        self.env = "FACTORY_LOCK_" + pool.upper()
        self.claim_env = self.env + "_CLAIM"
        self.fd = self.name = self.ticket = self.held = None

    def _where(self, name=""):
        return "~/.factory/locks/%s/%s" % (self.pool, name)

    def _open(self, name, **kw):
        try:
            return self.paths.open_at(self.dirfd, name, self._where(name), False, kw.pop("create", False), **kw)
        except self.paths.Unsafe as e:
            raise Stop(str(e))

    def _same(self, name, fd):
        try:
            a, b = os.stat(name, dir_fd=self.dirfd, follow_symlinks=False), os.fstat(fd)
        except OSError:
            return False
        return (a.st_ino, a.st_dev) == (b.st_ino, b.st_dev)

    def _tickets(self):
        try:
            names = os.listdir(self.dirfd)
        except OSError as e:
            raise Stop("cannot read %s (%s)" % (self._where(), e.__class__.__name__))
        return sorted(int(n) for n in names if TICKET.fullmatch(n))

    def _alive(self, name, remove=True):
        """True while the entry's process lives (it, or the command it runs, holds the entry's flock), or while it is
        still being written (empty, younger than JOIN_AGE). A dead one's entry is removed. An entry that breaks the
        safe-path rule stops the run."""
        fd = self._open(name)
        if fd is None:
            return False
        try:
            try:
                fcntl.flock(fd, fcntl.LOCK_EX | fcntl.LOCK_NB)
            except OSError as e:
                if e.errno in (errno.EWOULDBLOCK, errno.EAGAIN, errno.EACCES):
                    return True
                raise Stop("cannot test %s (%s); the folder must be on a local disk" % (self._where(name),
                                                                                       e.__class__.__name__))
            st = os.fstat(fd)
            if st.st_size == 0 and time.time() - st.st_mtime < JOIN_AGE:
                return True
            if remove and self._same(name, fd):
                try:
                    os.unlink(name, dir_fd=self.dirfd)
                except FileNotFoundError:
                    pass
            return False
        finally:
            os.close(fd)

    def _join(self, shared=False, claim=None, folder=None):
        """Create the next ticket as a new file (O_EXCL, so a taken number is never shared), lock it (shared for a
        ticket a later run may claim, exclusive otherwise; either way _alive counts it), then write who holds it, and
        the claim's hash and the queueing folder when there are. Until it is written, other processes count the empty entry as alive (JOIN_AGE). SIGINT, SIGTERM and
        SIGHUP stay blocked from before the file is created until the slot knows it (self.fd, self.name), so one
        that comes in between waits until give_back() can remove the entry, instead of leaving it for others to
        count as a live joiner."""
        for _ in range(1000):
            tickets = self._tickets()
            n = (tickets[-1] if tickets else 0) + 1
            name = "%012d" % n
            mask = signal.pthread_sigmask(signal.SIG_BLOCK, STOP_SIGNALS)
            try:
                try:
                    fd = self._open(name, create=True, write=True, exclusive=True)
                except FileExistsError:
                    continue
                try:
                    fcntl.flock(fd, fcntl.LOCK_SH if shared else fcntl.LOCK_EX)
                except OSError as e:
                    # No lock held: nothing says the name is still this process's file (a pause past JOIN_AGE could
                    # let _alive reap it and another process reuse the number), so leave it for _alive's age-based
                    # clean-up.
                    os.close(fd)
                    raise Stop("cannot lock %s (%s)" % (self._where(name), e.__class__.__name__))
                try:
                    who = {"pid": os.getpid(), "since": int(time.time())}
                    if claim:
                        who["claim"] = claim
                    if folder:
                        who["folder"] = folder
                    os.write(fd, (json.dumps(who) + "\n").encode())
                except OSError as e:
                    # The lock is held, so nobody can reap the ticket: remove this process's own empty ticket now
                    # instead of leaving it for others to count as a joiner still writing, for up to JOIN_AGE. A
                    # failing unlink leaves it for _alive.
                    try:
                        if self._same(name, fd):
                            os.unlink(name, dir_fd=self.dirfd)
                    except OSError:
                        pass
                    finally:
                        os.close(fd)
                    raise Stop("cannot write %s (%s)" % (self._where(name), e.__class__.__name__))
                if not self._same(name, fd):
                    os.close(fd)
                    continue
                self.fd, self.name, self.ticket = fd, name, n
                return
            finally:
                signal.pthread_sigmask(signal.SIG_SETMASK, mask)
        raise Stop("could not join the queue in %s" % self._where())

    def _inherited(self):
        m = HELD.fullmatch(os.environ.get(self.env) or "")
        if not m:
            return None
        name, fd = m.group(1), int(m.group(2))
        try:
            ok = self._same(name, fd) and self._alive(name, remove=False)
        except Stop:
            ok = False
        return fd if ok else None

    def take(self, who):
        self.held = self._inherited()
        claim = os.environ.pop(self.claim_env, None)    # used here once; never passed on to a command
        if self.held is not None:
            if claim is not None:
                self.drop_claim(who, claim)
            return
        if claim is not None:
            why = self._claim(claim)
            if why:
                note("%s: %s cannot be used (%s); joining the queue at the back" % (who, self.claim_env, why))
            else:
                note("%s: took over the %s ticket %s from its holder" % (who, self.pool, self.name))
        if self.fd is None:
            self._join()
        self._wait(who)

    def _wait(self, who, stop=None):
        """Wait in line until fewer than the limit of live entries have a lower ticket: True then. With `stop`, a
        function polled on every round, False as soon as it returns True."""
        started, said = time.time(), False
        while True:
            if stop is not None and stop():
                return False
            limit = self.limit()
            ahead = sum(1 for t in self._tickets() if t < self.ticket and self._alive("%012d" % t))
            if ahead < limit:
                break
            if not said:
                note("%s: waiting for a %s slot: %d ahead, limit %d (machine.limits.%s)" % (who, self.pool, ahead,
                                                                                          limit, self.pool))
                said = True
            time.sleep(LOCK_POLL)
        if said:
            note("%s: %s slot taken after %ds" % (who, self.pool, int(time.time() - started)))
        return True

    def _consume(self, raw, kind):
        """Use a claim once: `kind` is "claimed_by" (take the ticket over) or "dropped_by" (give it back). Under the
        pool's claims.lock (an exclusive flock, held only for these few steps, so two runs with the same claim are
        judged one after the other): the claim must name a live entry, its code must match the hash in the entry,
        and the entry must carry no earlier claimed_by or dropped_by line. Then, for a takeover, this process takes a
        shared flock on the entry next to the holder's, and the entry must still be that file; then one line of
        `kind` is appended, which uses the claim up and tells the holder to end. A refused claim changes nothing in
        the entry. Returns (name, descriptor) for a takeover (the entry stays held through it), (name, None) for a
        drop, or (None, the reason it was refused)."""
        m = CLAIM.fullmatch(raw or "")
        if not m:
            return None, "it is not <ticket>:<code> as factory lock heavy --wait-only printed it"
        name, code = m.group(1), m.group(2)
        guard = self._open("claims.lock", create=True, write=True)
        fd = None
        try:
            fcntl.flock(guard, fcntl.LOCK_EX)
            fd = self._open(name, write=True)
            if fd is None:
                return None, "ticket %s is no longer in the queue: given back, or its holder ended" % name
            records = _records(fd)
            want = records[0].get("claim") if records else None
            # Only the shape claim_hash writes is compared: a damaged or hand-edited entry (a non-ASCII string, which
            # compare_digest refuses with TypeError, or any other shape) is a claim this code does not match.
            if not isinstance(want, str) or not CLAIM_HASH.fullmatch(want) or \
                    not hmac.compare_digest(want, claim_hash(code)):
                return None, "its code is not the claim of ticket %s" % name
            if any("expired_at" in r for r in records[1:]):
                return None, "the hold of ticket %s ran out before this claim; it is being given back" % name
            if _used(records):
                return None, "the claim of ticket %s was already used: a claim takes over its ticket once" % name
            if not self._alive(name, remove=False):
                return None, "ticket %s has no holder any more" % name
            if kind == "claimed_by":
                try:
                    fcntl.flock(fd, fcntl.LOCK_SH | fcntl.LOCK_NB)
                except OSError:
                    return None, "ticket %s is being removed" % name
                if not self._same(name, fd):
                    return None, "ticket %s was given back" % name
            os.write(fd, (json.dumps({kind: os.getpid(), "at": int(time.time())}) + "\n").encode())
            if kind == "claimed_by":
                held, fd = fd, None
                return name, held
            return name, None
        except OSError as e:
            return None, "ticket %s cannot be used (%s)" % (name, e.__class__.__name__)
        finally:
            if fd is not None:
                os.close(fd)   # not taken over: this process's lock on it (if any) ends with the descriptor
            os.close(guard)

    def _claim(self, raw):
        """Take over the ticket a claim names (_consume); the entry stays held by this process. None when done, else
        the reason it was not."""
        name, got = self._consume(raw, "claimed_by")
        if name is None:
            return got
        self.fd, self.name, self.ticket = got, name, int(name)
        return None

    def drop_claim(self, who, raw):
        """A claim this run does not use: use it up with a drop line (_consume), so the holder gives the ticket back
        now rather than at its bound."""
        name, why = self._consume(raw, "dropped_by")
        if name is None:
            note("%s: %s is not used by this run, and %s" % (who, self.claim_env, why))
        else:
            note("%s: %s is not used by this run; its ticket %s is given back" % (who, self.claim_env, name))

    def claims_guard(self):
        """The pool's claims.lock, taken exclusively: claims, drops, expiries and promotions run one at a time under
        it. The caller closes the descriptor to release it."""
        guard = self._open("claims.lock", create=True, write=True)
        try:
            fcntl.flock(guard, fcntl.LOCK_EX)
        except BaseException:
            os.close(guard)
            raise
        return guard

    def reservations(self, folder, skip=None, drop=lambda name: False):
        """Under claims.lock (the caller holds it): the tickets other than `skip` queued from `folder` that a holder
        keeps for an unused claim. A ticket a run claimed, one still in line and one of another folder are none of
        them. Each one for which drop(name) is True gets a dropped_by line, so its holder gives it back. Returns
        [(name, dropped)] in ticket order."""
        out = []
        if not folder:
            return out
        for t in self._tickets():
            name = "%012d" % t
            if name == skip:
                continue
            fd = self._open(name, write=True)
            if fd is None:
                continue
            try:
                records = _records(fd)
                first = records[0] if records else {}
                if not isinstance(first.get("claim"), str) or first.get("folder") != folder or _used(records) \
                        or not any(_pid(r.get("holder")) for r in records[1:]) \
                        or not self._alive(name, remove=False) or not self._same(name, fd):
                    continue
                dropped = bool(drop(name))
                if dropped:
                    os.write(fd, (json.dumps({"dropped_by": os.getpid(), "at": int(time.time())}) + "\n").encode())
                out.append((name, dropped))
            finally:
                os.close(fd)
        return out

    def drop_held_from(self, folder):
        """One held ticket per folder (rule 2 above the class), when a --wait-only run joins: give back every ticket
        queued from `folder` that a holder keeps for an unused claim. The names given back."""
        if not folder:
            return []
        guard = self.claims_guard()
        try:
            return [name for name, dropped in self.reservations(folder, drop=lambda name: True) if dropped]
        finally:
            os.close(guard)

    def expire(self, expect, until):
        """The holder's end at its bound with no claim (rule 1 above the class): under claims.lock, and only while the
        entry is still `expect` bytes (nothing claimed or dropped it), append {expired_at}, then write the record
        and remove records older than EXPIRED_KEEP. True when it expired; any failure leaves the record out, never
        the give-back."""
        guard = self._open("claims.lock", create=True, write=True)
        try:
            fcntl.flock(guard, fcntl.LOCK_EX)
            if os.fstat(self.fd).st_size != expect:
                return False
            now = int(time.time())
            os.write(self.fd, (json.dumps({"expired_at": now}) + "\n").encode())
            first = (_records(self.fd) or [{}])[0]
        finally:
            os.close(guard)
        rec = {"ticket": self.name, "since": first.get("since"), "until": until, "expired_at": now}
        if isinstance(first.get("folder"), str):
            rec["folder"] = first["folder"]
        name = "expired-%010d-%s" % (now, self.name)
        try:
            fd = self._open(name, create=True, write=True, exclusive=True)
            try:
                os.write(fd, (json.dumps(rec) + "\n").encode())
            finally:
                os.close(fd)
        except (OSError, Stop):
            pass
        for old in os.listdir(self.dirfd):
            m = EXPIRED.fullmatch(old)
            if m and now - int(m.group(1)) > EXPIRED_KEEP:
                try:
                    os.unlink(old, dir_fd=self.dirfd)
                except OSError:
                    pass
        return True

    def child_env(self, env):
        env = dict(env)
        env.pop(self.claim_env, None)
        if self.held is not None:
            env[self.env] = os.environ.get(self.env, "")
        elif self.fd is not None:
            env[self.env] = "%s:%d" % (self.name, self.fd)
        return env

    def child_fds(self):
        """The open entry the command inherits (its own, or the one this process inherited), so the slot stays held
        while the command lives, even when this process dies first."""
        fd = self.fd if self.fd is not None else self.held
        return (fd,) if fd is not None else ()

    def give_back(self):
        """Leave the line. The command, and any background child of it, inherited the entry's descriptor and with it
        the flock: close ours first, then remove the entry only when no process still holds that flock (_alive's own
        test). A still-held entry stays and is counted, and _alive removes it once its last holder ends. It runs while
        the command's exit code is on its way out, so a refusal or a filesystem error here is reported, never raised:
        the entry is left for the next run's check to clear or stop on."""
        if self.fd is not None:
            name, mine = self.name, self._same(self.name, self.fd)
            os.close(self.fd)
            self.fd = None
            if mine:
                try:
                    self._alive(name)
                except Stop as e:
                    note("factory: %s; the slot entry was left in place" % e.message)
                except OSError as e:
                    note("factory: cannot remove %s (%s); the slot entry was left in place"
                         % (self._where(name), e.__class__.__name__))
        if self.dirfd is not None:
            os.close(self.dirfd)
            self.dirfd = None


def _records(fd):
    """The JSON lines of an entry (its first 64 KiB), one dict each; a line that is not an object is {}."""
    records = []
    for ln in os.pread(fd, 65536, 0).split(b"\n"):
        try:
            rec = json_total(ln)
        except (ValueError, UnicodeDecodeError):
            rec = None
        records.append(rec if isinstance(rec, dict) else {})
    return records


def _used(records):
    """True when a line after the first uses the ticket's claim up (USED)."""
    return any(k in r for r in records[1:] for k in USED)


def _pid(v):
    return isinstance(v, int) and not isinstance(v, bool) and v > 0


def queue_folder():
    """The folder a --wait-only run queues from, as its entry keeps it: the nearest folder at or above the working
    folder (resolved) that holds a .git (a checkout or a worktree), else the working folder; None when it cannot be
    told or is longer than MAX_FOLDER."""
    try:
        here = os.path.realpath(os.getcwd())
    except OSError:
        return None
    d = here
    while True:
        if os.path.lexists(os.path.join(d, ".git")):
            break
        up = os.path.dirname(d)
        if up == d:
            d = here
            break
        d = up
    return d if len(d.encode("utf-8", "surrogateescape")) <= MAX_FOLDER else None


def claim_hash(code):
    """What a ticket's entry keeps of its claim code: its SHA-256, so reading the entry never gives the code."""
    return hashlib.sha256(code.encode()).hexdigest()


def _limit_reader(key):
    """A function returning machine.limits.<key> as it is now; a machine file broken while waiting keeps the last
    good value (the first read stops the run instead)."""
    last = [machine_limits()[key]]

    def read():
        try:
            last[0] = machine_limits()[key]
        except Stop:
            pass
        return last[0]
    return read


class Signalled(Exception):
    def __init__(self, signum):
        Exception.__init__(self, signum)
        self.signum = signum


def _raise_on(signum, frame):
    raise Signalled(signum)


STOP_SIGNALS = (signal.SIGINT, signal.SIGTERM, signal.SIGHUP)


def on_signals(handler):
    """Set `handler` for SIGINT, SIGTERM and SIGHUP; returns the old handlers for restore_signals()."""
    return {s: signal.signal(s, handler) for s in STOP_SIGNALS}


def restore_signals(old):
    for s, h in old.items():
        signal.signal(s, h)


def _child_start(group, mask):
    """A preexec_fn for a command forked while the stop signals are blocked (signal.pthread_sigmask): its own process
    group or session first, then the signal mask as it was before the block, so the command starts as usual."""
    def start():
        group()
        signal.pthread_sigmask(signal.SIG_SETMASK, mask)
    return start


# --- stop: the runs a caller can stop (#933) ---------------------------------------------------------------------------
# factory verify and factory lock heavy -- <command> each make a run id, give it to their commands as FACTORY_RUN_ID,
# print it on their start line next to the pid, and keep a record of it in ~/.factory/runs/<id>.json (the folders
# 0700, the file 0600, on this machine only): the id, the command, the pid, the worktree the run started in
# (queue_folder(): the nearest folder at or above the working folder that holds a .git, resolved) and the process's
# start time as ps gives it. The run holds a POSIX write lock (fcntl) on the record from before it appears under its
# name until it ends, and removes it on every way out, a stop signal before its own handlers included (run_cleanup).
# A POSIX lock belongs to the process that holds it and is never inherited, and the system names that process
# (F_GETLK); while it holds the lock its pid cannot be reused. So factory stop signals only the lock's holder, and only
# when the holder is the pid the record names, that pid has the recorded start time, and the record's worktree is the
# caller's: a crafted record held by another process, or a reused pid, is never signalled. A record with no lock on it
# is a dead run's, never trusted: refused and removed. Every worktree's run has the same command line, so a PID read
# from a process list can be another worktree's run. SIGINT first, SIGTERM after the grace period, never SIGKILL; the
# run passes each on to its command's process group and ends only once that whole group is gone.
RUNS_DIR = "runs"
RUN_ID = re.compile(r"[0-9a-f]{16}")
RUN_MAX = 4096          # bytes of a run record read at most; a longer one cannot be read
RUN_KEYS = {"run", "command", "pid", "worktree", "start"}
STOP_GRACE = 30         # seconds factory stop waits after SIGINT, and again after SIGTERM (FACTORY_STOP_GRACE)
# struct flock as F_GETLK fills it, per system, with the C struct's full size (Linux: 4 bytes of tail padding, which
# struct does not add by itself); another system cannot tell a lock's holder, so factory stop refuses.
FLOCK_LAYOUT = {"darwin": ("@qqihh", ("start", "len", "pid", "type", "whence")),
                "linux": ("@hhqqi4x", ("type", "whence", "start", "len", "pid"))}


def proc_start(pid):
    """The start time of process `pid` as ps gives it (ps -o lstart=, to the second), or None when ps cannot tell
    (no such process, no ps)."""
    try:
        p = subprocess.run(["ps", "-o", "lstart=", "-p", str(pid)], stdin=subprocess.DEVNULL, stdout=subprocess.PIPE,
                           stderr=subprocess.DEVNULL, env=dict(os.environ, LC_ALL="C"), timeout=10)
    except (OSError, subprocess.SubprocessError):
        return None
    text = " ".join(p.stdout.decode("utf-8", "replace").split())
    return text if p.returncode == 0 and 0 < len(text) <= 64 else None


def lock_holder(fd):
    """The pid holding a POSIX lock on the open file `fd`, 0 when nobody does; Stop when this system cannot tell."""
    layout = FLOCK_LAYOUT.get(sys.platform if sys.platform != "linux2" else "linux")
    if layout is None:
        raise Stop("this system's lock records (struct flock) are not known here, so the run's process cannot be told; "
                   "nothing was stopped", 3)
    fmt, names = layout
    query = dict(type=fcntl.F_WRLCK, whence=os.SEEK_SET, start=0, len=0, pid=0)
    try:
        got = fcntl.fcntl(fd, fcntl.F_GETLK, struct.pack(fmt, *(query[k] for k in names)))
    except OSError as e:
        raise Stop("the lock on the run's record cannot be read (%s); nothing was stopped" % e.__class__.__name__, 3)
    lock = dict(zip(names, struct.unpack(fmt, got)))
    return 0 if lock["type"] == fcntl.F_UNLCK else lock["pid"]


def _runs_folder(paths, create):
    """~/.factory/runs/ as a folder descriptor, every folder from ~/.factory down opened and checked by
    factory-safe-paths.py's rule (created 0700 when missing and `create`); None when missing otherwise."""
    fds = [paths.open_home("the run records (~/.factory/%s/)" % RUNS_DIR)]
    try:
        for name, where in ((".factory", "~/.factory"), (RUNS_DIR, "~/.factory/" + RUNS_DIR)):
            fd = paths.open_at(fds[-1], name, where, True, create)
            if fd is None:
                return None
            fds.append(fd)
        return fds.pop()
    finally:
        for fd in fds:
            os.close(fd)


class RunRecord:
    """This run's id and record (the comment above). begin() makes both, or leaves `id` None with `why` saying why (the
    run then goes on without them); remove() takes the record away, under its final or its temporary name. Both are
    safe to call when the other failed, and remove() more than once."""

    def __init__(self):
        self.id = self.why = self.fd = self.folder = None
        self.names = []

    def begin(self, command):
        try:
            self._write(command)
        except Exception as e:  # Unsafe, OSError, Stop, a broken helper: the run goes on, only factory stop is lost
            self.why = getattr(e, "message", None) or str(e) or e.__class__.__name__
            self.remove()
            self.id = None
            os.environ.pop("FACTORY_RUN_ID", None)      # never a caller's id for this run's commands
        return self

    def _write(self, command):
        paths = _load_paths()
        worktree = queue_folder()
        if worktree is None:
            raise Stop("its working folder cannot be told")
        start = proc_start(os.getpid())
        if start is None:
            raise Stop("ps does not give this process's start time")
        self.id = run = secrets.token_hex(8)
        self.folder = _runs_folder(paths, True)
        where = "~/.factory/%s/" % RUNS_DIR
        new, name = ".new-%s" % run, "%s.json" % run
        self.names = [new]                           # from the moment it may exist, remove() takes it away
        self.fd = paths.open_at(self.folder, new, where + new, False, True, write=True, exclusive=True)
        fcntl.lockf(self.fd, fcntl.LOCK_EX | fcntl.LOCK_NB)   # held until remove() closes it, or the process ends
        data = json.dumps({"run": run, "command": command, "pid": os.getpid(), "worktree": worktree,
                           "start": start}).encode() + b"\n"
        while data:
            data = data[os.write(self.fd, data):]
        self.names = [new, name]
        os.rename(new, name, src_dir_fd=self.folder, dst_dir_fd=self.folder)
        os.environ["FACTORY_RUN_ID"] = run

    def remove(self):
        try:
            for name in self.names:
                if self.fd is not None and _same_file(name, self.fd, self.folder):
                    try:
                        os.unlink(name, dir_fd=self.folder)
                    except OSError:
                        pass
        finally:
            fds, self.fd, self.folder, self.names = (self.fd, self.folder), None, None, []
            for fd in fds:
                if fd is not None:
                    try:
                        os.close(fd)
                    except OSError:
                        pass


@contextlib.contextmanager
def run_cleanup(command):
    """This run's record (RunRecord), for a `with`. A stop signal (SIGINT, SIGTERM, SIGHUP) that comes before the
    run's own handlers, or after them, removes the record and then ends the process by that signal, as it would have
    ended without the record; the run's own handlers (on_signals) take over in between and give these back after."""
    run = RunRecord()

    def stopped(signum, frame):
        run.remove()
        signal.signal(signum, signal.SIG_DFL)
        os.kill(os.getpid(), signum)
        os._exit(128 + signum)          # not reached: the signal's default action ends the process

    old = on_signals(stopped)
    try:
        yield run.begin(command)
    finally:
        run.remove()
        restore_signals(old)


def _run_fields(fd, run):
    """A run record's fields, decoded totally, or None when any field has the wrong type, size or value (text that is
    not a path this system can use included), a field is missing or extra, or the id is not the record's name."""
    try:
        raw = os.pread(fd, RUN_MAX + 1, 0)
        doc = json_total(raw) if len(raw) <= RUN_MAX else None
    except (OSError, ValueError):
        return None
    if not isinstance(doc, dict) or set(doc) != RUN_KEYS or doc["run"] != run or \
            doc["command"] not in ("verify", "lock") or not _pid(doc["pid"]) or doc["pid"] >= 2 ** 31:
        return None
    wt, start = doc["worktree"], doc["start"]
    if not isinstance(wt, str) or not isinstance(start, str) or not 0 < len(start) <= 64 or not start.isprintable():
        return None
    try:
        if not os.path.isabs(wt) or "\0" in wt or len(os.fsencode(wt)) > MAX_FOLDER:
            return None
        doc["real"] = os.path.realpath(wt)
    except (ValueError, OSError):           # UnicodeEncodeError is a ValueError: a lone surrogate the system refuses
        return None
    return doc


def _stop_grace():
    v = os.environ.get("FACTORY_STOP_GRACE")
    if v is None:
        return STOP_GRACE
    if re.fullmatch(r"[1-9][0-9]{0,2}", v) and int(v) <= 600:
        return int(v)
    note("factory stop: FACTORY_STOP_GRACE is not a whole number of seconds from 1 to 600; it waits %d seconds"
         % STOP_GRACE)
    return STOP_GRACE


def _run_ended(fd, seconds):
    """True once nobody holds the record's lock (its run has ended) within `seconds`."""
    deadline = time.monotonic() + seconds
    while True:
        if not lock_holder(fd):
            return True
        if time.monotonic() >= deadline:
            return False
        time.sleep(0.1)


def group_gone(pgid):
    """True when no process is left in process group `pgid` (one this user may not signal counts as gone)."""
    try:
        os.killpg(pgid, 0)
    except ProcessLookupError:
        return True
    except PermissionError:
        return True
    return False


def wait_group(pgid):
    """Wait until process group `pgid` is gone; the caller's handlers pass on any stop signal meanwhile."""
    while not group_gone(pgid):
        time.sleep(0.1)


def cmd_stop(args):
    usage = COMMANDS["stop"][1]
    if args[:1] in (["-h"], ["--help"]):
        say(usage)
        say(COMMANDS["stop"][2])
        return 0
    if len(args) != 1 or not RUN_ID.fullmatch(args[0]):
        raise Stop("give one run id, as the run's start line prints it (16 characters, 0-9 and a-f); usage: %s"
                   % usage, 64)
    run = args[0]
    grace = _stop_grace()
    here = queue_folder()
    if here is None:
        raise Stop("this working folder cannot be told, so no run can be matched to it; nothing was stopped", 3)
    paths = _load_paths()
    where = "~/.factory/%s/%s.json" % (RUNS_DIR, run)
    folder = fd = None
    try:
        try:
            folder = _runs_folder(paths, False)
            fd = None if folder is None else paths.open_at(folder, "%s.json" % run, where, False, False)
        except paths.Unsafe as e:
            raise Stop("%s; nothing was stopped" % e, 3)
        if fd is None:
            raise Stop("no run %s is recorded on this machine: it has ended, or the id is wrong; nothing was stopped"
                       % run, 3)
        if not lock_holder(fd):
            if _same_file("%s.json" % run, fd, folder):
                try:
                    os.unlink("%s.json" % run, dir_fd=folder)
                except OSError:
                    pass
            raise Stop("run %s has ended: its record has no lock on it, so it is not trusted, and it was removed; "
                       "nothing was stopped" % run, 3)
        rec = _run_fields(fd, run)
        if rec is None:
            raise Stop("the record of run %s cannot be read as written; nothing was stopped" % run, 3)
        if rec["real"] != here:
            raise Stop("run %s started in another worktree (%s), not in this one (%s): a run is stopped only from its "
                       "own worktree; nothing was stopped" % (run, ascii(rec["worktree"])[1:-1], here), 3)
        pid = rec["pid"]
        for sig, name in ((signal.SIGINT, "SIGINT"), (signal.SIGTERM, "SIGTERM")):
            nothing = "nothing %s stopped" % ("was" if sig == signal.SIGINT else "more was")
            if proc_start(pid) != rec["start"]:
                if not lock_holder(fd):
                    say("factory stop: run %s has ended" % run)
                    return 0
                raise Stop("pid %d of run %s does not have the start time its record holds, so it may be another "
                           "process now and is not signalled; %s" % (pid, run, nothing), 3)
            # The target is the lock's holder, read last: while it holds the lock its pid is not reused.
            holder = lock_holder(fd)
            if not holder:
                say("factory stop: run %s has ended" % run)
                return 0
            if holder != pid:
                raise Stop("the record of run %s names pid %d, but pid %d holds its lock, so neither is signalled; %s"
                           % (run, pid, holder, nothing), 3)
            try:
                os.kill(holder, sig)
            except ProcessLookupError:
                pass
            say("factory stop: run %s (%s, pid %d): %s sent; waiting up to %d seconds for it to end"
                % (run, "factory " + rec["command"], pid, name, grace))
            sys.stdout.flush()
            if _run_ended(fd, grace):
                say("factory stop: run %s has ended" % run)
                return 0
        raise Stop("run %s still runs %d seconds after SIGTERM; nothing more is sent (never SIGKILL): look at what it "
                   "waits for" % (run, grace), 1)
    finally:
        for d in (fd, folder):
            if d is not None:
                os.close(d)


# --- lock --------------------------------------------------------------------------------------------------------------

def cmd_lock(args):
    usage = COMMANDS["lock"][1]
    if args[:1] in (["-h"], ["--help"]):
        say(usage)
        say(COMMANDS["lock"][2])
        return 0
    if args[:2] == ["heavy", "--wait-only"]:
        rest = args[2:]
        if rest == []:
            return lock_wait(HOLD_DEFAULT)
        if len(rest) == 2 and rest[0] == "--hold" and re.fullmatch(r"[0-9]{1,2}(\.[0-9]{1,2})?", rest[1]) and \
                0 < float(rest[1]) <= HOLD_MAX:
            return lock_wait(float(rest[1]))
        raise Stop("--wait-only takes only --hold <minutes>, more than 0 and at most %d; usage: %s"
                   % (HOLD_MAX, usage), 64)
    if args[:2] == ["heavy", "--give-back"]:
        if args[2:] or not os.environ.get("FACTORY_LOCK_HEAVY_CLAIM"):
            raise Stop("--give-back takes no argument, and the claim in FACTORY_LOCK_HEAVY_CLAIM; usage: %s" % usage,
                       64)
        return lock_give_back()
    if len(args) < 3 or args[0] != "heavy" or args[1] != "--":
        raise Stop("give the pool and the command after --; usage: %s" % usage, 64)
    with run_cleanup("lock") as run:
        started("lock", "the wrapper of the command, before it waits for the heavy slot; SIGINT, SIGTERM and SIGHUP sent "
                        "to this pid are passed on to the command's process group", run)
        return _lock_run(args[2:])


def _lock_run(argv):
    """factory lock heavy -- <command>: take a heavy slot, then run the command in a process group of its own."""
    slot = Slot("heavy", _limit_reader("heavy"))
    old = on_signals(_raise_on)
    try:
        slot.take("factory lock")
        # The command runs in a process group of its own, holding the slot's open entry (Slot.child_fds); the wrapper
        # passes SIGINT, SIGTERM and SIGHUP on to that whole group and waits for the command. Those signals stay
        # blocked from before the fork until the forwarder is set, so one that comes in between waits and then reaches
        # the command, instead of ending the wrapper while the command runs on without its slot.
        mask = signal.pthread_sigmask(signal.SIG_BLOCK, STOP_SIGNALS)
        try:
            try:
                child = subprocess.Popen(argv, env=slot.child_env(os.environ), pass_fds=slot.child_fds(),
                                         preexec_fn=_child_start(os.setpgrp, mask))
            except FileNotFoundError:
                raise Stop("the command was not found (not shown)", 127)
            except (OSError, subprocess.SubprocessError):
                raise Stop("the command could not start (not shown)", 126)

            forwarded = []

            def forward(signum, frame):
                forwarded.append(signum)
                try:
                    os.killpg(child.pid, signum)
                except OSError:
                    pass
            on_signals(forward)
        finally:
            signal.pthread_sigmask(signal.SIG_SETMASK, mask)
        rc = child.wait()
        # Stopped: the run ends only once its whole process group is gone (a child may outlive the command that started
        # it, ignoring the signal), passing on every later stop signal meanwhile; nothing is escalated here.
        if forwarded:
            wait_group(child.pid)
        return rc if rc >= 0 else 128 - rc
    except Signalled as e:
        raise Stop("stopped by signal %d before the command ran" % e.signum, 128 + e.signum)
    finally:
        restore_signals(old)
        slot.give_back()


def lock_give_back():
    """factory lock heavy --give-back: give back the ticket FACTORY_LOCK_HEAVY_CLAIM names, on purpose (rule 3 above
    Slot). Exit 0 when given back, 3 when the claim is refused (nothing is then given back)."""
    slot = Slot("heavy", _limit_reader("heavy"))
    try:
        name, why = slot._consume(os.environ.pop(slot.claim_env), "dropped_by")
    finally:
        slot.give_back()
    if name is None:
        raise Stop("%s cannot be given back (%s); nothing was given back" % (slot.claim_env, why), 3)
    say("factory lock: ticket %s is given back; its holder ends and the slot goes to the next in line" % name)
    return 0


def lock_wait(hold):
    """factory lock heavy --wait-only: join the queue with a claim, wait in line, then leave the ticket to one holder
    process for `hold` minutes and exit (the comment above Slot says how a later run takes it over). A ticket of the
    same folder that a holder still keeps for an unused claim is given back first (rule 2 there)."""
    code = secrets.token_hex(16)
    started("lock", "waiting in line for a heavy ticket (SIGTERM to this pid gives the place up; once the slot is reached "
                    "this process exits and a holder takes over)")
    slot = Slot("heavy", _limit_reader("heavy"))
    old = on_signals(_raise_on)
    try:
        folder = queue_folder()
        for name in slot.drop_held_from(folder):
            say("factory lock: ticket %s, held for an unused claim from this folder, is given back: one held ticket "
                "per folder" % name)
        slot._join(shared=True, claim=claim_hash(code), folder=folder)
        size = os.fstat(slot.fd).st_size
        claim = "%s=%s:%s" % (slot.claim_env, slot.name, code)
        say("factory lock: in the heavy queue as ticket %s; claim it with %s in the environment of factory verify or "
            "factory lock heavy --" % (slot.name, claim))
        sys.stdout.flush()
        if not slot._wait("factory lock", lambda: os.fstat(slot.fd).st_size > size):
            # give_back (below) closes the entry and removes it only when no process holds it any more: a claiming
            # run keeps it, a dropped one goes.
            say("factory lock: ticket %s was claimed (or given back) by another run while it waited" % slot.name)
            return 0
        # Becoming a held reservation runs under claims.lock, up to the holder's own line (rule 2 above Slot): no claim,
        # drop, expiry or other promotion comes in between, so two tickets of one folder never both end up held.
        guard = slot.claims_guard()
        try:
            return _promote(slot, size, hold, claim, folder)
        finally:
            os.close(guard)
    except OSError as e:
        raise Stop("could not leave the ticket to a holder (%s); it was given back" % e.__class__.__name__)
    except Signalled as e:
        raise Stop("stopped by signal %d while waiting in line; the ticket was given back" % e.signum,
                   128 + e.signum)
    finally:
        restore_signals(old)
        slot.give_back()


def _promote(slot, size, hold, claim, folder):
    """The slot is reached and claims.lock is held: give the ticket to a holder, or give it back. Claimed or dropped
    while it waited: nothing more to do (exit 0). An older ticket of the same folder already held for an unused claim
    keeps the slot: this one is used up and given back (exit 3). Otherwise newer tickets of the folder held for an
    unused claim are given back, a holder is forked, and the lock is kept until the holder wrote its line. A holder
    that ends before its line, or has not written it within HOLDER_WAIT (it is then stopped), holds nothing: the
    ticket is given back and the run stops with exit 1."""
    if os.fstat(slot.fd).st_size > size:
        say("factory lock: ticket %s was claimed (or given back) by another run while it waited" % slot.name)
        return 0
    held = slot.reservations(folder, skip=slot.name)
    older = [name for name, _ in held if name < slot.name]
    if older:
        os.write(slot.fd, (json.dumps({"dropped_by": os.getpid(), "at": int(time.time())}) + "\n").encode())
        say("factory lock: ticket %s is given back: ticket %s, queued earlier from this folder, already holds a slot "
            "for its claim; use that claim, or give it back first (one held ticket per folder)" % (slot.name, older[0]))
        return 3
    for name, dropped in slot.reservations(folder, skip=slot.name, drop=lambda name: name > slot.name):
        if dropped:
            say("factory lock: ticket %s, held for an unused claim from this folder, is given back: the older ticket "
                "%s keeps the slot (one held ticket per folder)" % (name, slot.name))
    if _open_fds() is None:
        raise Stop("this system lists no open descriptors (/dev/fd, /proc/self/fd), so a holder cannot prove it "
                   "keeps none of the caller's open; ticket %s was given back, and the heavy run must wait in line "
                   "itself" % slot.name)
    minutes = ("%g" % hold)
    until = time.strftime("%H:%M", time.localtime(time.time() + hold * 60))
    sys.stdout.flush()
    sys.stderr.flush()
    mask = signal.pthread_sigmask(signal.SIG_BLOCK, STOP_SIGNALS)
    try:
        pid = os.fork()
        if pid == 0:
            _hold_ticket(slot, size, hold, mask)     # never returns
        # Keep claims.lock until the holder's line is in the entry (or the holder ended, or HOLDER_WAIT passed).
        # Nothing else writes to the entry meanwhile (claims.lock), so its growth is the holder's line.
        deadline, ended = time.monotonic() + HOLDER_WAIT, False
        while os.fstat(slot.fd).st_size == size and time.monotonic() < deadline:
            if os.waitpid(pid, os.WNOHANG)[0]:
                ended = True
                break
            time.sleep(0.01)
        if os.fstat(slot.fd).st_size == size:
            # No line: the holder ended without it, or did not write it within HOLDER_WAIT. Either way the handoff
            # failed. A late holder is stopped (SIGKILL: it may not have its signal handlers yet) and reaped here,
            # still under claims.lock, so no claim can have reached the ticket meanwhile and no late line can follow;
            # give_back (lock_wait's finally) then removes the entry, which nothing else holds.
            if not ended:
                try:
                    os.kill(pid, signal.SIGKILL)
                except ProcessLookupError:
                    pass
                os.waitpid(pid, 0)
            raise Stop("the holder of ticket %s %s, so the reservation is lost and the ticket was given back; queue "
                       "again with factory lock heavy --wait-only"
                       % (slot.name, "ended before it took the ticket" if ended else
                          "did not take the ticket within %g seconds and was stopped" % HOLDER_WAIT))
        os.close(slot.fd)
        slot.fd = None      # the holder has the entry now
    finally:
        signal.pthread_sigmask(signal.SIG_SETMASK, mask)
    say("factory lock: heavy slot reached: ticket %s is held for you until %s (%s minutes). Start the heavy run "
        "now as: %s factory lock heavy -- <command> (or the same claim before factory verify); only these two take "
        "the ticket, a plain command with the claim in its environment does not, and the ticket is given back at "
        "%s. Not running it? Give it back now with the same claim before factory lock heavy --give-back"
        % (slot.name, until, minutes, claim, until))
    return 0


def _open_fds():
    """The descriptors open in this process, read from /dev/fd (or /proc/self/fd), or None when neither can be read.
    The listing's own descriptor may be among them; it is closed by then."""
    for where in ("/dev/fd", "/proc/self/fd"):
        try:
            return {int(n) for n in os.listdir(where) if n.isdigit()}
        except OSError:
            continue
    return None


def _close_inherited(keep):
    """Close every descriptor but `keep` that the listing names, with no cap. True only when a second listing shows
    no other open descriptor (a number in it that fstat finds closed was the listing's own). Without a listing
    nothing proves which descriptors are open (one may sit above the open-file limit, which can be lowered after it
    was opened), so it closes nothing and returns False: the holder then refuses to hold."""
    fds = _open_fds()
    if fds is None:
        return False
    for fd in fds - keep:
        try:
            os.close(fd)
        except OSError:
            pass            # the listing's own descriptor, already closed
    left = _open_fds()
    if left is None:
        return False
    for fd in left - keep:
        try:
            os.fstat(fd)
        except OSError:
            continue
        return False
    return True


def _hold_ticket(slot, size, hold, mask):
    """The holder a --wait-only run leaves behind: its own session (the caller's harness call ends without it), no
    output, nothing open but the entry and the folder. It ends after `hold` minutes, when stopped by SIGINT, SIGTERM
    or SIGHUP, or as soon as the entry grows past its own line (a claim or a drop), and gives the ticket back on the
    way out: the entry is removed unless a claiming run holds it. A crash or SIGKILL drops its lock with it, and the
    next poll removes the entry."""
    try:
        os.setsid()
        null = os.open(os.devnull, os.O_RDWR)
        for target in (0, 1, 2):
            os.dup2(null, target)
        if not _close_inherited({0, 1, 2, slot.fd, slot.dirfd}):
            slot.give_back()      # a descriptor of the caller may still be open: never hold the ticket with it
            return
        stop = []
        for s in STOP_SIGNALS:
            signal.signal(s, lambda signum, frame: stop.append(signum))
        signal.pthread_sigmask(signal.SIG_SETMASK, mask)
        until = int(time.time() + hold * 60)
        line = (json.dumps({"holder": os.getpid(), "until": until}) + "\n").encode()
        expect = size + os.write(slot.fd, line)
        if os.fstat(slot.fd).st_size == expect:     # anything more came from a claim made before this line
            deadline = time.monotonic() + hold * 60
            while not stop and time.monotonic() < deadline and os.fstat(slot.fd).st_size <= expect:
                time.sleep(LOCK_POLL)
            if not stop and os.fstat(slot.fd).st_size <= expect:
                try:
                    slot.expire(expect, until)      # the bound, with no claim: recorded (rule 1 above Slot)
                except (OSError, Stop):
                    pass
        slot.give_back()
    finally:
        os._exit(0)


# --- verify ------------------------------------------------------------------------------------------------------------

EVIDENCE = "<!-- factory:evidence head=%s tree=%s result=pass -->"
TAIL_LINES = 20
CHECKER_PATH = ".factory/bin/factory-release-check"    # where a project keeps the release checker (factory-install)
_checker = []
_checker_source = []


def holds_marker(text):
    """True when `text` holds any mention of a record tag, which is stricter than what the release checker reads as a
    marker: the checker counts a tag only when a record field follows it or it opens an HTML comment
    (counts_as_marker()), while this refuses every mention, prose included, which is the safe side. A marker later than
    the evidence record contradicts it (deploy contract › "a marker that contradicts is read loosely"), so no tag may
    appear in the comment after its first line, in --why, or on this tool's output. The grammar is the checker's own,
    not a copy: its loose() view of text (line breaks, compatibility forms, accents, invisible characters, look-alike
    letters) and its LOOSE_MARKER, loaded from factory-release-check next to this file."""
    load_checker()
    return bool(_checker[0].LOOSE_MARKER.search(_checker[0].loose(text)))


def checker_bytes():
    """The raw bytes of factory-release-check next to this file, read without running any of it."""
    try:
        with open(os.path.join(HERE, "factory-release-check"), "rb") as f:
            return f.read()
    except OSError:
        raise Stop("factory-release-check is missing next to factory; it holds the record-marker grammar, so nothing "
                   "is checked or posted without it (restore the core files with factory update)")


def load_checker(source=None):
    """Run factory-release-check once, from `source` (bytes already verified by verified_checker()) or else from the
    file next to this file, and keep the module and the bytes it ran from. Later calls reuse it."""
    if _checker:
        return _checker[0]
    if source is None:
        source = checker_bytes()
    path = os.path.join(HERE, "factory-release-check")
    try:
        loader = importlib.machinery.SourceFileLoader("factory_release_check", path)
        mod = importlib.util.module_from_spec(importlib.util.spec_from_loader(loader.name, loader))
        exec(compile(source, path, "exec", dont_inherit=True), mod.__dict__)
        if not callable(getattr(mod, "loose", None)) or not hasattr(mod, "LOOSE_MARKER"):
            raise ImportError("no marker grammar")
    except (Exception, SystemExit):  # noqa: B902 (any failure to load it is the one refusal below)
        raise Stop("factory-release-check is missing or broken next to factory; it holds the record-marker "
                   "grammar, so nothing is checked or posted without it (restore the core files with factory "
                   "update)")
    _checker.append(mod)
    _checker_source.append(source)
    return mod


def glob_regex(pattern):
    """A `when` glob as factory-ci.yml reads it: `*` within one folder name, `**` across folders, `?` one character
    other than /, the whole path."""
    out, i = "", 0
    while i < len(pattern):
        if pattern.startswith("**/", i):
            out, i = out + "(?:.*/)?", i + 3
        elif pattern.startswith("**", i):
            out, i = out + ".*", i + 2
        elif pattern[i] == "*":
            out, i = out + "[^/]*", i + 1
        elif pattern[i] == "?":
            out, i = out + "[^/]", i + 1
        else:
            out, i = out + re.escape(pattern[i]), i + 1
    return re.compile(out + r"\Z", re.DOTALL)


def path_selected(path, patterns):
    """Ordered globs, the last that matches decides; a `!` pattern deselects (factory-ci.yml's rule)."""
    result = False
    for p in patterns:
        negate = p.startswith("!")
        if glob_regex(p[1:] if negate else p).match(path):
            result = not negate
    return result


def needed_checks(checks, changed):
    """[(name, check)] in factory.yaml's order: every check whose `gate` is not false and whose `when` selects a
    changed file (no `when`: any changed file), as merge-gate.md rule 2 ("Which checks") picks them."""
    return [(name, c) for name, c in checks.items()
            if c["gate"] and any(c["when"] is None or path_selected(f, c["when"]) for f in changed)]


def verify_config(tree):
    """commands.setup, commands.verify, commands.checks and ci.external from the factory.yaml in `tree` (the head being
    verified, so its own commands and `when` lists decide), after factory-doctor's check of the whole file passes (a
    file it fails is never used), with each check's entry defaults (core/defaults.yaml). A check's own `setup` prepares
    the CI runner and never runs locally, so it is left out."""
    defaults = core_defaults()
    del _doctor.OUT[:]
    doc = _doctor.check_factory_yaml(tree, defaults)
    failed = any(ln.startswith("R\tfactory.yaml\tfail\t") for ln in _doctor.OUT)
    del _doctor.OUT[:]
    if not isinstance(doc, dict) or failed:
        raise Stop("the head's factory.yaml is missing or does not pass factory doctor's check (run factory doctor on "
                   "that commit); nothing ran")
    commands = doc["commands"]
    entry = (defaults.get("entry_defaults") or {}).get("commands.checks.<name>") or {}
    checks = {}
    for name, c in (commands.get("checks") or {}).items():
        full = dict(entry, **c)
        checks[name] = {"run": full["run"], "when": full.get("when"), "heavy": full.get("heavy") is True,
                        "gate": full.get("gate") is not False}
    ci = doc.get("ci") if isinstance(doc.get("ci"), dict) else {}
    return {"setup": commands.get("setup") or None, "verify": commands["verify"], "checks": checks,
            "external": ci.get("external", [])}


def git(cwd, *args, what=None, raw=False):
    """git's output (stripped text, or bytes with raw); a failure stops the run with `what`."""
    try:
        p = subprocess.run(["git"] + list(args), cwd=cwd, stdin=subprocess.DEVNULL, stdout=subprocess.PIPE,
                           stderr=subprocess.PIPE, timeout=600)
    except (OSError, subprocess.SubprocessError):
        raise Stop("%s: git did not finish" % (what or "git"))
    if p.returncode != 0:
        raise Stop("%s (git: %s)" % (what or "git failed", short(p.stderr.decode("utf-8", "replace"))))
    return p.stdout if raw else p.stdout.decode("utf-8", "replace").strip()


ANSI = re.compile(r"\x1b\[[0-9;?]*[ -/]*[@-~]")
PYTEST = re.compile(r"=*\s*((?:\d+ [a-z]+(?:, )?)+) in [0-9.]+s\b.*")
UNITTEST_RAN = re.compile(r"Ran (\d+) tests? in .*")
UNITTEST_END = re.compile(r"(OK|FAILED)(?: \((.*)\))?")
JEST = re.compile(r"Tests:\s+(.*?),?\s*(\d+) total")
VITEST = re.compile(r"Tests\s+(\d+ [a-z]+(?: \| \d+ [a-z]+)*)\s+\((\d+)\)")
NODE = re.compile(r"[#ℹ]\s+(pass|fail|skipped|skip|todo|cancelled)\s+(\d+)")
MOCHA = re.compile(r"(\d+) (passing|pending|failing)\b.*")
CARGO = re.compile(r"test result: \w+\. (\d+) passed; (\d+) failed; (\d+) ignored\b.*")
RSPEC = re.compile(r"(\d+) examples?, (\d+) failures?(?:, (\d+) pending)?\b.*")
ITEM = re.compile(r"(\d+) ([a-z]+)")


def test_counts(text):
    """(passed, skipped, failed), summed over every summary line of a test runner it knows (pytest, unittest, Jest,
    Vitest, node:test and TAP, Mocha, cargo test, RSpec) in a command's output; None when there is none. For the
    report only: a command passes or fails by its exit code, and a pass whose output reports failures counts as a
    failure."""
    total, found, pending_ran = [0, 0, 0], False, None

    def add(p=0, s=0, f=0):
        total[0] += p
        total[1] += s
        total[2] += f

    for raw in ANSI.sub("", text).replace("\r", "\n").splitlines():
        ln = raw.strip()
        m = PYTEST.fullmatch(ln)
        if m:
            items = {k: int(v) for v, k in ITEM.findall(m.group(1))}
            if {"passed", "failed", "skipped", "error", "errors"} & set(items):
                add(items.get("passed", 0) + items.get("xpassed", 0), items.get("skipped", 0) + items.get("xfailed", 0),
                    items.get("failed", 0) + items.get("error", 0) + items.get("errors", 0))
                found = True
            continue
        m = UNITTEST_RAN.fullmatch(ln)
        if m:
            pending_ran = int(m.group(1))
            continue
        m = UNITTEST_END.fullmatch(ln)
        if m and pending_ran is not None:
            items = dict((k.strip(), int(v)) for k, v in re.findall(r"([a-z ]+)=(\d+)", m.group(2) or ""))
            failed = items.get("failures", 0) + items.get("errors", 0) + items.get("unexpected successes", 0)
            skipped = items.get("skipped", 0) + items.get("expected failures", 0)
            add(max(pending_ran - failed - skipped, 0), skipped, failed)
            pending_ran, found = None, True
            continue
        m = JEST.fullmatch(ln)
        if m:
            items = {k: int(v) for v, k in ITEM.findall(m.group(1))}
            add(items.get("passed", 0), items.get("skipped", 0) + items.get("todo", 0) + items.get("pending", 0),
                items.get("failed", 0))
            found = True
            continue
        m = VITEST.fullmatch(ln)
        if m:
            items = {k: int(v) for v, k in ITEM.findall(m.group(1))}
            add(items.get("passed", 0), items.get("skipped", 0) + items.get("todo", 0), items.get("failed", 0))
            found = True
            continue
        m = NODE.fullmatch(ln)
        if m:
            k, v = m.group(1), int(m.group(2))
            add(v if k == "pass" else 0, v if k in ("skipped", "skip", "todo") else 0, v if k in ("fail", "cancelled") else 0)
            found = True
            continue
        m = MOCHA.fullmatch(ln)
        if m:
            v, k = int(m.group(1)), m.group(2)
            add(v if k == "passing" else 0, v if k == "pending" else 0, v if k == "failing" else 0)
            found = True
            continue
        m = CARGO.fullmatch(ln)
        if m:
            add(int(m.group(1)), int(m.group(3)), int(m.group(2)))
            found = True
            continue
        m = RSPEC.fullmatch(ln)
        if m:
            ex, fl, pe = int(m.group(1)), int(m.group(2)), int(m.group(3) or 0)
            add(max(ex - fl - pe, 0), pe, fl)
            found = True
    return tuple(total) if found else None


def code_span(cmd):
    """The command as Markdown inline code, fenced so a backtick inside it cannot end the span."""
    runs = re.findall(r"`+", cmd)
    fence = "`" * (max((len(r) for r in runs), default=0) + 1)
    pad = " " if runs else ""
    return fence + pad + cmd + pad + fence


def evidence_line(step, counts):
    """One line of the evidence comment (merge-gate.md › rule 2, "Local evidence"); a command on several lines goes in
    a fenced block under it."""
    if step["kind"] == "setup":
        result = "passed (%s)" % step["label"]
    elif counts is None:
        result = "passed, no test counts in its output (%s)" % step["label"]
    else:
        result = "passed, %d passed, %d skipped, %d failed (%s)" % (counts + (step["label"],))
    cmd = step["cmd"]
    if "\n" not in cmd:
        return "- %s: %s" % (code_span(cmd), result)
    fence = "`" * max(3, max((len(r) for r in re.findall(r"`+", cmd)), default=0) + 1)
    body = "\n".join("  " + ln for ln in cmd.splitlines())
    return "- %s:\n  %ssh\n%s\n  %s" % (result, fence, body, fence)


def _kill_group(p):
    for sig in (signal.SIGTERM, signal.SIGKILL):
        try:
            os.killpg(p.pid, sig)
        except OSError:
            return
        try:
            p.wait(timeout=5)
            return
        except subprocess.TimeoutExpired:
            continue


def _stop_group(p, signum):
    """A stop signal came while a step ran: pass it, and every stop signal after it, on to the step's process group,
    and wait until that whole group is gone. Nothing is escalated here and nothing sends SIGKILL: the stopper sends
    SIGTERM after its own grace period (factory stop)."""
    def forward(s, frame):
        try:
            os.killpg(p.pid, s)
        except OSError:
            pass
    old = on_signals(forward)
    try:
        forward(signum, None)
        p.wait()
        wait_group(p.pid)
    finally:
        restore_signals(old)


def run_step(step, cwd, env, log, slot):
    """Run one command with `sh -c` (a ci.external step: with its own `argv`, ext_argv) in the clean tree, its output
    (stdout and stderr) into `log`. `slot` is the heavy slot the run holds (taken by cmd_verify, or None): every
    command, heavy or not, then holds it too (Slot.child_env, Slot.child_fds), so one that runs factory lock heavy
    reuses it. Returns the exit code. The command runs in its own process group, ended with it on any stop. SIGINT,
    SIGTERM and SIGHUP stay blocked from before the fork until the command is known, so one that comes in between ends
    the command too, not only this process."""
    if slot:
        env = slot.child_env(env)
    with open(log, "wb") as out:
        mask = signal.pthread_sigmask(signal.SIG_BLOCK, STOP_SIGNALS)
        try:
            p = subprocess.Popen(step.get("argv", ["sh", "-c"]) + [step["cmd"]], cwd=cwd, env=env,
                                 stdin=subprocess.DEVNULL, stdout=out, stderr=subprocess.STDOUT,
                                 preexec_fn=_child_start(os.setsid, mask),
                                 pass_fds=slot.child_fds() if slot else ())
            try:
                signal.pthread_sigmask(signal.SIG_SETMASK, mask)
                return p.wait()
            except Signalled as e:
                _stop_group(p, e.signum)
                raise
            except BaseException:
                _kill_group(p)      # an error of this tool, not a stop: the step must not run on without it
                raise
        finally:
            signal.pthread_sigmask(signal.SIG_SETMASK, mask)


LOG_LIMIT = 64 * 1024 * 1024    # bytes of a step's output read back (its end), and the most a kept log holds


def read_log(log, limit=LOG_LIMIT):
    try:
        with open(log, "rb") as f:
            f.seek(0, os.SEEK_END)
            size = f.tell()
            f.seek(max(0, size - limit))
            return f.read().decode("utf-8", "replace")
    except OSError:
        return ""


# A failed step (#689): its full output is kept in ~/.factory/verify-failed/, and the printed failure shows the lines
# that name a failure from anywhere in it before the last lines. The patterns are generic (no tool's own words), and a
# count of zero ("0 failed", "0 errors") is not a failure. FAILED_KEEP: the newest 10 logs stay, enough for the last few
# fix rounds of every project on the machine, and bounded: each file holds at most LOG_LIMIT bytes as written (after
# redaction, header and cut notice included), so the folder stays under 640 MiB. A log's name starts with its UTC
# write time to the nanosecond; the newest are judged by that time, then by name, and the log just written is never
# the one removed.
FAILED_DIR = "verify-failed"
FAILED_LOCK = ".lock"      # in FAILED_DIR: held while a log is named, written and the folder pruned
FAILED_KEEP = 10
FAILED_NAME = re.compile(r"([0-9]{8}T[0-9]{6})(?:\.([0-9]{9}))?Z-[0-9a-f]{12}-[0-9]{1,10}\.log")
LINE_START = re.compile(r"[\r\n](?=[\s\S])")
FAILED_CUT = "[factory verify: the output was longer than this file may hold; what follows is its last part]\n"
FAILURE_MARK = re.compile(r"error[:\]]|\bfail(?:s|ed|ure|ures|ing)?\b|\bpanic|exception\b|traceback|assert|"
                          r"^\s*not ok\b|[✘✗✖✕❌]", re.I)
ZERO_COUNT = re.compile(r"\b0 (?:failed|failures?|failing|errors?)\b", re.I)
MARK_LINES = 15
MARK_WIDTH = 300
CUT_ROUNDS = 8      # cuts with no line start in the room that failed_log_bytes() tries before it keeps no output


def failure_lines(output):
    """(marked, extra, tail): up to MARK_LINES lines above the tail that name a failure (FAILURE_MARK, outside a zero
    count), each cut to MARK_WIDTH characters; how many more there are; and the last TAIL_LINES non-empty lines."""
    lines = [ln for ln in output.splitlines() if ln.strip()]
    tail = lines[-TAIL_LINES:]
    marked = [ln if len(ln) <= MARK_WIDTH else ln[:MARK_WIDTH] + " …" for ln in lines[:len(lines) - len(tail)]
              if FAILURE_MARK.search(ZERO_COUNT.sub("", ln))]
    return marked[:MARK_LINES], max(0, len(marked) - MARK_LINES), tail


def cut_start(output):
    """The end of a cut source from its first line start: after the first \n or \r that has text after it, else after
    the first whitespace character, else nothing. Every credential shape redact() knows is a run of characters with no
    whitespace in it (a key's BEGIN line has spaces, but no secret), so the dropped start holds whatever part of a
    credential the cut left, and what follows starts at the boundary of a word."""
    line = LINE_START.search(output)
    if line:
        return output[line.end():]
    space = re.search(r"\s", output)
    rest = output[space.end():] if space else ""
    return rest if rest.strip() else ""


def failed_log_bytes(header, output, cut):
    """The bytes a kept log holds: header, then the output, both redacted, at most LOG_LIMIT bytes in all. `cut` says
    the output is already the end of a longer one (read_log): its start may be the end of a credential whose prefix,
    which redaction looks for, was cut off, so everything up to its first line end (\n or \r) is dropped, or, with no
    line start in it, up to its first whitespace character. No credential shape holds whitespace (cut_start()).
    Too long a result keeps the end of the redacted output from a line start, redacted again, with FAILED_CUT after
    the header. A part with no line start in it (one line longer than the room, such as progress text joined by \r,
    with at most the output's last line end) is kept as it is: it is a piece of output that was already redacted
    whole, and it is redacted again too. A round that cuts at a line start drops at least one line (part is shorter
    than body, since header and body did not fit); a round with no line start only repeats while the second redaction
    makes the part longer, at most CUT_ROUNDS times, then the header and its notice stand alone, so it always ends."""
    if cut:
        output = cut_start(output)
    body = redact(output).encode("utf-8", "replace")
    rounds = 0
    while True:
        top = redact(header + (FAILED_CUT if cut else "")).encode("utf-8", "replace")
        if len(top) + len(body) <= LOG_LIMIT or not body:
            return top + body       # (no body: the header and its notice alone, a few lines of factory.yaml's command)
        cut = True
        top = redact(header + FAILED_CUT).encode("utf-8", "replace")
        part = body[len(body) - (LOG_LIMIT - len(top)):] if LOG_LIMIT > len(top) else b""
        part = part.decode("utf-8", "ignore")
        if part.partition("\n")[2]:
            part = part.partition("\n")[2]
        else:
            rounds += 1
            if rounds > CUT_ROUNDS:
                part = ""
        body = redact(part).encode("utf-8", "replace")


def _log_size(log):
    try:
        return os.path.getsize(log)
    except OSError:
        return 0


def _failed_key(name):
    m = FAILED_NAME.fullmatch(name)
    return m.group(1), int(m.group(2) or 0), name


def keep_failed_log(head, header, output, cut=False):
    """Write failed_log_bytes() to a new file ~/.factory/verify-failed/<UTC time to the ns>-<head>-<pid>.log (the folder
    0700, the file 0600, each opened by descriptor and checked by factory-safe-paths.py's rule), then remove all but the
    newest FAILED_KEEP such files, never the one just written. Returns the path as printed (~/.factory/...); Unsafe or
    OSError when it cannot be kept, which the caller reports without changing the run's result.
    The bytes are built first, with no lock (redacting a large output takes seconds). Then, under an exclusive flock
    on the folder's FAILED_LOCK file, the name's time is taken, the file created and written, and the folder pruned:
    every writer does these steps under that lock, so no prune ever sees a log that is still being written, and a
    log's name time is never older than its write."""
    paths = _load_paths()
    data = failed_log_bytes(header, output, cut)
    fds = []
    try:
        fds.append(paths.open_home("the failed checks' logs (~/.factory/%s/)" % FAILED_DIR))
        fds.append(paths.open_at(fds[-1], ".factory", "~/.factory", True, True))
        fds.append(paths.open_at(fds[-1], FAILED_DIR, "~/.factory/" + FAILED_DIR, True, True))
        folder = fds[-1]
        os.fchmod(folder, 0o700)
        fds.append(paths.open_at(folder, FAILED_LOCK, "~/.factory/%s/%s" % (FAILED_DIR, FAILED_LOCK), False, True,
                                 write=True))
        fcntl.flock(fds[-1], fcntl.LOCK_EX)     # released when its descriptor is closed (the finally below)
        ns = time.time_ns()
        name = "%s.%09dZ-%s-%d.log" % (time.strftime("%Y%m%dT%H%M%S", time.gmtime(ns // 10 ** 9)), ns % 10 ** 9,
                                       head[:12], os.getpid())
        where = "~/.factory/%s/%s" % (FAILED_DIR, name)
        fd = paths.open_at(folder, name, where, False, True, write=True, exclusive=True)
        try:
            while data:
                data = data[os.write(fd, data):]
        finally:
            os.close(fd)
        others = sorted((n for n in os.listdir(folder) if n != name and FAILED_NAME.fullmatch(n)), key=_failed_key,
                        reverse=True)
        for old in others[FAILED_KEEP - 1:]:
            try:
                os.unlink(old, dir_fd=folder)
            except FileNotFoundError:
                pass
    finally:
        for fd in reversed(fds):
            os.close(fd)
    return where


def report_failure(step, why_failed, output, head, log):
    """The failure of a verify step, on stderr (note() redacts every line): the command, where its full output is
    kept, the lines that name a failure, then the last lines."""
    note("factory verify: %s failed (%s): %s" % (step["label"], why_failed, step["cmd"]))
    header = "factory verify: %s failed (%s) on head %s: %s\n\n" % (step["label"], why_failed, head, step["cmd"])
    try:
        note("factory verify: its full output is kept in %s" % keep_failed_log(head, header, output, _log_size(log) > LOG_LIMIT))
    except Signalled:
        raise
    except Exception as e:  # the run has failed already; only the log is lost (Unsafe, OSError, a broken helper)
        note("factory verify: its full output could not be kept (%s)" % (str(e) or e.__class__.__name__))
    marked, extra, tail = failure_lines(output)
    if marked:
        note("factory verify: the lines that name a failure, above the last lines:")
        for ln in marked:
            note("  " + ln)
        if extra:
            note("  (%d more in the full output)" % extra)
    if tail:
        note("factory verify: the last lines of its output:")
        for ln in tail:
            note("  " + ln)


# The running verifies (#860): while `factory verify <P>` runs, it keeps a marker file under
# ~/.factory/verify-running/<owner>__<name>/ (the repository in lower case; one folder per repository, on this machine
# only) named <P>-<pid>.json, holding the pull request, its head, the start time and the pid. The run holds an exclusive
# flock on that file from before it appears under its name (it is written as .new-<pid>, locked, then renamed) until
# it ends, and removes it on every way out (pass, fail, a stop signal). A run that died without that (SIGKILL, a crash
# of the machine) leaves the file with no lock on it: a reader that can take the lock knows that run is gone, ignores
# the marker and removes it. So a dead run never blocks a gate, and a reused pid never makes one look alive.
# factory gate reads the markers: merging another pull request moves the default branch under a running verify and
# voids its evidence (merge-gate.md rule 1), so `factory gate <P> --record` refuses while one runs, unless
# --override-running names it.
RUNNING_DIR = "verify-running"
RUNNING_NAME = re.compile(r"([1-9][0-9]{0,9})-([1-9][0-9]{0,9})\.json")
RUNNING_MAX = 4096        # bytes of a marker read at most; a longer one is unreadable (its pull request still counts)


def _running_key(repo):
    return repo.lower().replace("/", "__")


def _running_folder(paths, repo, create):
    """~/.factory/verify-running/<owner>__<name>/ as a folder descriptor, every folder from ~/.factory down opened and
    checked by factory-safe-paths.py's rule (created 0700 when missing and `create`); None when missing otherwise."""
    key = _running_key(repo)
    fds = [paths.open_home("the running verifies (~/.factory/%s/)" % RUNNING_DIR)]
    try:
        for name, where in ((".factory", "~/.factory"), (RUNNING_DIR, "~/.factory/" + RUNNING_DIR),
                            (key, "~/.factory/%s/%s" % (RUNNING_DIR, key))):
            fd = paths.open_at(fds[-1], name, where, True, create)
            if fd is None:
                return None
            fds.append(fd)
        return fds.pop()
    finally:
        for fd in fds:
            os.close(fd)


def _same_file(name, fd, folder):
    try:
        a, b = os.stat(name, dir_fd=folder, follow_symlinks=False), os.fstat(fd)
    except OSError:
        return False
    return (a.st_dev, a.st_ino) == (b.st_dev, b.st_ino)


class RunningMarker:
    """This run's marker (the comment above): write() makes it, remove() takes it away; both are safe to call when the
    other failed."""

    def __init__(self, repo, n, head):
        self.repo, self.n, self.head = repo, n, head
        self.fd = self.folder = self.name = None

    def write(self):
        paths = _load_paths()
        pid = os.getpid()
        self.folder = _running_folder(paths, self.repo, True)
        where = "~/.factory/%s/%s/" % (RUNNING_DIR, _running_key(self.repo))
        new, name = ".new-%d" % pid, "%d-%d.json" % (self.n, pid)
        for old in (new, name):       # left by an earlier run with this pid, which is over: this process is the pid now
            try:
                os.unlink(old, dir_fd=self.folder)
            except FileNotFoundError:
                pass
        self.fd = paths.open_at(self.folder, new, where + new, False, True, write=True, exclusive=True)
        fcntl.flock(self.fd, fcntl.LOCK_EX)       # held until remove() closes it, or the process ends
        data = json.dumps({"repo": self.repo.lower(), "pr": self.n, "head": self.head, "start": int(time.time()),
                           "pid": pid}).encode() + b"\n"
        while data:
            data = data[os.write(self.fd, data):]
        os.rename(new, name, src_dir_fd=self.folder, dst_dir_fd=self.folder)
        self.name = name

    def remove(self):
        try:
            for name in (self.name, ".new-%d" % os.getpid()):
                if name and self.fd is not None and _same_file(name, self.fd, self.folder):
                    try:
                        os.unlink(name, dir_fd=self.folder)
                    except OSError:
                        pass
        finally:
            for fd in (self.fd, self.folder):
                if fd is not None:
                    os.close(fd)
            self.fd = self.folder = self.name = None


def _running_fields(fd, n, pid):
    """(head, start) from a marker's bytes, each None when it cannot be read as written (decoded totally: a wrong
    type, size or value of any field, or a pull request or pid that is not its name's, makes both None)."""
    try:
        raw = os.pread(fd, RUNNING_MAX + 1, 0)
        doc = json.loads(raw.decode("utf-8")) if len(raw) <= RUNNING_MAX else None
    except (OSError, ValueError):
        return None, None
    if not isinstance(doc, dict) or doc.get("pr") != n or doc.get("pid") != pid or \
            not (isinstance(doc.get("pr"), int) and not isinstance(doc.get("pr"), bool)):
        return None, None
    head, start = doc.get("head"), doc.get("start")
    if not isinstance(head, str) or not SHA.fullmatch(head) or not isinstance(start, int) or \
            isinstance(start, bool) or not 0 < start < 2 ** 40:
        return None, None
    return head, start


def running_verifies(repo):
    """[{n, pid, head, start, why}] for each factory verify of `repo` running on this machine, in pull request order
    (the comment above RUNNING_DIR). head and start are None when its marker cannot be read; a marker that cannot even
    be opened safely still counts, with `why` saying so (fail closed: it may be a live run). A marker with no lock on
    it is a dead run's: ignored, and removed. Unsafe when the folder itself is not safe to use."""
    paths = _load_paths()
    folder = _running_folder(paths, repo, False)
    if folder is None:
        return []
    where = "~/.factory/%s/%s/" % (RUNNING_DIR, _running_key(repo))
    found = []
    try:
        for name in sorted(os.listdir(folder)):
            m = RUNNING_NAME.fullmatch(name)
            if not m:
                continue
            n, pid = int(m.group(1)), int(m.group(2))
            entry = {"n": n, "pid": pid, "head": None, "start": None, "why": None}
            try:
                fd = paths.open_at(folder, name, where + name, False, False)
            except paths.Unsafe as e:
                found.append(dict(entry, why=str(e)))
                continue
            if fd is None:                      # it ended while this read the folder
                continue
            try:
                try:
                    fcntl.flock(fd, fcntl.LOCK_SH | fcntl.LOCK_NB)
                except OSError as e:
                    if e.errno not in (errno.EWOULDBLOCK, errno.EAGAIN):
                        found.append(dict(entry, why="its lock cannot be read (%s)" % e.__class__.__name__))
                        continue
                    entry["head"], entry["start"] = _running_fields(fd, n, pid)
                    found.append(entry)
                    continue
                if _same_file(name, fd, folder):          # no lock: that run is gone
                    try:
                        os.unlink(name, dir_fd=folder)
                    except OSError:
                        pass
            finally:
                os.close(fd)
    finally:
        os.close(folder)
    return sorted(found, key=lambda e: (e["n"], e["pid"]))


def running_line(e):
    """One running verify, as the gate names it."""
    if e["why"]:
        return "#%d (pid %d; its marker cannot be read: %s)" % (e["n"], e["pid"], e["why"])
    if e["head"] is None:
        return "#%d (pid %d; its marker does not say which head or since when)" % (e["n"], e["pid"])
    return "#%d (head %s, pid %d, running since %s)" % (
        e["n"], e["head"][:12], e["pid"], time.strftime("%Y-%m-%d %H:%M UTC", time.gmtime(e["start"])))


def parse_verify_args(args, usage):
    n, why, i, no_heavy = None, None, 0, False
    while i < len(args):
        a = args[i]
        if a in ("-h", "--help"):
            say(usage)
            raise Stop("", 0)
        if a == "--no-heavy" and not no_heavy:
            no_heavy, i = True, i + 1
            continue
        if a == "--why" and i + 1 < len(args) and why is None:
            why, i = args[i + 1].strip(), i + 2
            continue
        if n is None and re.fullmatch(r"#?[1-9][0-9]{0,9}", a):
            n, i = int(a.lstrip("#")), i + 1
            continue
        raise Stop("unknown argument (not shown); usage: %s" % usage, 64)
    if why is not None:
        if n is None:
            raise Stop("--why goes with a pull request number; usage: %s" % usage, 64)
        if not why or len(why) > 300 or re.search(r"[\x00-\x1f\x7f]", why) or "<!--" in why or holds_marker(why):
            raise Stop("--why takes one line of plain text, at most 300 characters, with no record marker", 64)
    if no_heavy and n is not None:
        raise Stop("--no-heavy runs without a pull request number only: a run that leaves a heavy check out is never "
                   "evidence, so nothing is posted from one; usage: %s" % usage, 64)
    return n, why, no_heavy


def verify_steps(cfg, needed):
    """The commands in the order they run: commands.setup, verify, then each needed check (never its own setup, which
    is for the CI runner only)."""
    steps = []
    if cfg["setup"]:
        steps.append({"kind": "setup", "label": "setup", "cmd": cfg["setup"], "heavy": False})
    steps.append({"kind": "test", "label": "verify", "cmd": cfg["verify"], "heavy": False})
    for name, c in needed:
        steps.append({"kind": "test", "label": "check %s%s" % (name, ", heavy" if c["heavy"] else ""), "cmd": c["run"],
                      "heavy": c["heavy"]})
    return steps


# How Actions runs a `run:` step on a Linux or macOS runner (its documented shell commands), as `-c` takes it. Each
# stops at the first command that fails, as the step does.
EXT_SHELLS = {"sh": ["sh", "-e", "-c"], "bash": ["bash", "--noprofile", "--norc", "-eo", "pipefail", "-c"]}


def ext_argv(shell, env):
    """The argv before the command for a ci.external step with `shell` (gate_job_commands): sh and bash as Actions
    runs them, and no shell as Actions does by default, `bash -e`, or `sh -e` where `env`'s PATH has no bash. A step
    that names bash where there is none stops the run before anything runs."""
    if shell == "bash" and not shutil.which("bash", path=env.get("PATH")):
        raise Stop("a ci.external step names shell: bash, and bash is not installed here; nothing ran")
    if shell in EXT_SHELLS:
        return EXT_SHELLS[shell]
    return ["bash", "-e", "-c"] if shutil.which("bash", path=env.get("PATH")) else ["sh", "-e", "-c"]


def ci_not_run(github, e):
    """Whether the check `e` (pr_checks) did not run in CI on the head, as the gate's rule 2 reads it: skipped, or a
    failure that job_refused shows refused."""
    return e["bucket"] == "skipping" or (e["bucket"] == "fail" and e["state"] == "FAILURE" and
                                         github.job_refused(e["link"])[0])


def verify_external(github, checks, root, head, listed, env, cover=lambda w, j: None):
    """(the steps, [why each other job cannot be covered], {(workflow, job): the checks that cover it}) for the jobs of
    `listed` [(workflow, job)] that need local evidence on the pull request whose checks (pr_checks) are `checks`, as
    the gate's rule 2 reads them (merge-gate.md rule 2): the job's workflow has no check on the head (it did not start
    there), or a check of the job did not run (ci_not_run: skipped, or refused). A job that passed, is still running,
    was cancelled or ran and failed needs none: CI decides those, and evidence never overrides a red one. A job whose
    every check that did not run was refused, and that `cover` (gate_covered_by) gives checks for, is covered by those
    checks' entries, which the caller runs: it gives no step. Each other such job gives one step per step of it in the
    workflow file at `head`, each with its own shell, read as the gate reads it (gate_workflow, gate_job_commands),
    labelled GATE_EXT_LABEL; a job no evidence can stand for gets no step at all and is named with the gate's reason."""
    rc = _checker[0]
    ran = {e["workflow"] for e in checks}
    steps, uncovered, files, covered = [], [], {}, {}
    for w, j in listed:
        mine = [e for e in checks if e["workflow"] == w and gate_job_of(e["name"], j)]
        idle = [e for e in mine if ci_not_run(github, e)]
        if w in ran and not idle:
            continue
        names = cover(w, j) if w in ran and all(e["bucket"] == "fail" for e in idle) else None
        if names is not None:
            covered[(w, j)] = names
            continue
        shown = "%s / %s" % (rc.escape(w), rc.escape(j))
        try:
            if w not in files:
                files[w] = gate_workflow(root, head, w)
            if files[w] is None:
                uncovered.append("%s: the head has no workflow named %s in %s" % (shown, rc.escape(w), GATE_WORKFLOWS))
                continue
            cmds, why = gate_job_commands(files[w][0], files[w][1], j, shells=True)
        except GateUnknown as e:
            uncovered.append("%s: %s" % (shown, e))
            continue
        if cmds is None:
            uncovered.append("%s: %s" % (shown, why))
            continue
        steps += [{"kind": "test", "label": GATE_EXT_LABEL % (w, j), "cmd": c, "heavy": False,
                   "argv": ext_argv(sh, env)} for c, sh in cmds]
    return steps, uncovered, covered


def refuse_fork(project, pr):
    """Refuse a head from another repository, as GitHub's answer says (plain gh and the broker's pr-view give it; when
    an older broker does not, the branch check in cmd_verify decides alone)."""
    n = pr["number"]
    if pr["fork"]:
        raise Stop("refused: the head of #%d is in another repository (%s); code from a fork never runs here; nothing "
                   "ran" % (n, pr["head_repo"] or "a fork"), 3)
    if pr["head_repo"] is not None and pr["head_repo"].lower() != project.repo().lower():
        raise Stop("refused: the head of #%d is in %s, not %s; nothing ran" % (n, pr["head_repo"] or "an unknown "
                                                                                "repository", project.repo()), 3)


def require_fetched_head(root, pr, again):
    """Refuse when the head fetched as origin/pr/<n> is not the one GitHub's answer gives; `again`: what to do."""
    n = pr["number"]
    fetched = git(root, "rev-parse", "--verify", "-q", "refs/remotes/origin/pr/%d^{commit}" % n,
                  what="the fetched head of #%d cannot be read" % n)
    if fetched != pr["head"]:
        raise Stop("the head fetched for #%d (%s) is not the head GitHub gives (%s): the pull request moved; %s"
                   % (n, fetched[:12], pr["head"][:12], again))


def require_branch_tip(pr, remote):
    """Refuse a head that is not the tip of its branch among origin's branches `remote` (name -> SHA): the check that
    does not rest on what the answer says about forks."""
    if remote.get(pr["branch"]) != pr["head"]:
        where = ("its branch %s is not in this repository" % pr["branch"] if pr["branch"] not in remote else
                 "its branch %s is at %s here" % (pr["branch"], remote[pr["branch"]][:12]))
        raise Stop("refused: the head of #%d is not the tip of a branch of this repository (%s): a head from a fork "
                   "never runs here, and a branch that moved needs a new run; nothing ran" % (pr["number"], where), 3)


def cmd_verify(args):
    usage = COMMANDS["verify"][1]
    n, why, no_heavy = parse_verify_args(args, usage)
    if n is not None and why is None:
        raise Stop("factory verify %d posts evidence only with the reason local evidence stands in for CI "
                   "(merge-gate.md rule 2): pass --why \"<reason>\", for example --why \"CI refused: billing "
                   "annotation on run <run>\", --why \"not in ci.pr\" or --why \"skip_paths only\"; nothing ran, nothing "
                   "was posted (without a pull request number, factory verify runs as a diagnostic and posts nothing)"
                   % n, 64)
    with run_cleanup("verify") as run:
        started("verify", "verifying pull request #%d" % n if n is not None else "verifying the HEAD of this checkout",
                run)
        return _verify(n, why, no_heavy)


def _verify(n, why, no_heavy):
    project = Project()
    root = project.root
    github = GateGitHub(project)     # GitHub, with the gate's reads of a pull request's checks (ci.external)
    require_not_paused(project, github)
    workers = _verify_workers(machine_limits()["test_workers"])
    heavy_limit = _limit_reader("heavy")

    # The head and the base it is compared with. With a pull request: its head as GitHub gives it, from this
    # repository only (a fork's head is refused before anything is fetched or run), fetched, and the same commit as
    # the tip of its branch on origin. Without: the checkout's HEAD commit (uncommitted changes are not part of the
    # run). Either way the base is fetched and must be origin's own tip of it, so a stale base never hides a change.
    if n is not None:
        PROGRESS.step("reading pull request #%d and fetching its head" % n)
        pr = github.pr(n, draft=True)
        if pr["state"] != "OPEN":
            raise Stop("pull request #%d is %s: evidence is only for an open pull request; nothing ran"
                       % (n, pr["state"].lower()), 3)
        if pr["draft"]:
            raise Stop("pull request #%d is a draft: a draft's checks don't count yet (merge-gate.md rule 2), so no "
                       "evidence is posted on it; mark it ready (gh pr ready %d) and run factory verify again; nothing "
                       "ran" % (n, n), 3)
        refuse_fork(project, pr)
        github.fetch_pr(n)
        require_fetched_head(root, pr, "run factory verify again")
        head, base_name = pr["head"], pr["base"]
    else:
        head = git(root, "rev-parse", "--verify", "-q", "HEAD^{commit}", what="this checkout has no commit to verify")
        PROGRESS.step("fetching the default branch")
        base_name = github.default_branch()
        github.fetch_branch(base_name)
        if git(root, "status", "--porcelain", what="git status failed"):
            note("factory verify: this checkout has uncommitted changes; they are not part of the run (it tests the "
                 "committed HEAD)")
    remote = github.heads()
    if n is not None:
        require_branch_tip(pr, remote)
    base = git(root, "rev-parse", "--verify", "-q", "origin/%s^{commit}" % base_name,
               what="origin/%s cannot be read" % base_name)
    if remote.get(base_name) != base:
        raise Stop("origin/%s here (%s) is not origin's own %s (%s) after the fetch: the checkout's fetch settings "
                   "(remote.origin.fetch) leave it out, or it just moved; nothing ran"
                   % (base_name, base[:12], base_name, (remote.get(base_name) or "missing")[:12]))
    fork_point = git(root, "merge-base", base, head, what="the head has no common history with origin/%s" % base_name)
    # The changed files: a pull request's own list, as merge-gate.md rule 2 › "Which checks" reads it (complete, or
    # refused in github.pr). Without a pull request there is no such list: the local diff from the fork point to HEAD,
    # without renames (a renamed file counts under both paths, so it may select more checks than the gate would).
    if n is not None:
        changed = pr["files"]
    else:
        changed = [os.fsdecode(p) for p in git(root, "diff", "-z", "--no-renames", "--name-only", fork_point, head,
                                               what="the changed files cannot be read", raw=True).split(b"\0") if p]
    tree = git(root, "rev-parse", "--verify", "-q", "%s^{tree}" % head, what="the head's tree cannot be read")

    env = {k: v for k, v in os.environ.items() if k not in ("GIT_DIR", "GIT_WORK_TREE", "GIT_INDEX_FILE",
                                                             "GIT_OBJECT_DIRECTORY", "GIT_COMMON_DIR",
                                                             "FACTORY_LOCK_HEAVY_CLAIM")}
    env["FACTORY_TEST_WORKERS"] = str(workers)
    folder = _private_temp()
    wt = os.path.join(folder, "tree")
    lines, added, slot, marker = [], False, None, None
    old = on_signals(_raise_on)
    try:
        # With a pull request, the running-marker (above RUNNING_DIR) lets factory gate see this run until it ends: a
        # merge of another pull request meanwhile moves the base and voids it. One that cannot be written is named and
        # the run goes on; only that warning is lost.
        if n is not None:
            try:
                marker = RunningMarker(project.repo(), n, head)
                marker.write()
            except Signalled:
                raise
            except Exception as e:  # Unsafe, OSError, Stop (no project.repo), a broken helper
                note("factory verify: its running-marker could not be written (%s), so factory gate cannot see this "
                     "run" % (getattr(e, "message", None) or str(e) or e.__class__.__name__))
        git(root, "-c", "core.hooksPath=/dev/null", "worktree", "add", "--detach", "--quiet", wt, head,
            what="the clean tree of %s cannot be made" % head[:12])
        added = True
        if git(wt, "rev-parse", "HEAD", what="the clean tree cannot be read") != head or \
                git(wt, "status", "--porcelain", "--untracked-files=all", what="the clean tree cannot be read"):
            raise Stop("the temporary worktree of %s is not a clean tree of it; nothing ran" % head[:12])
        # The head's own commands and `when` lists; only the repository the evidence goes to is the caller's. The
        # checks are those the gate's rule 2 requires (gate_required): the head's factory.yaml selects them, or the
        # base's does and the head's does not, which still run with the head's own command; one the head no longer
        # has cannot run here, and is named.
        cfg = verify_config(wt)
        holds_marker("")
        try:
            base_cfg = gate_config(root, base)
        except GateUnknown as e:
            base_cfg = None
            note("factory verify: %s's factory.yaml cannot be used (%s), so only the head's selects the checks and the "
                 "ci.external jobs; the gate's rule 1 cannot tell until it can" % (base_name, e))
        names = gate_required(cfg, base_cfg, changed)
        gone = [name for name in names if name not in cfg["checks"]]
        others = [name for name in cfg["checks"] if name not in names]
        listed, uncovered, checks, unrun = gate_external(cfg, base_cfg), [], None, []
        if n is not None and (listed or others):
            try:
                checks = github.pr_checks(n)
            except GitHubError as e:
                if listed:          # the ci.external jobs cannot be judged without them
                    raise
                note("factory verify: %s, so no check that is not required runs for it; factory gate %d says if one "
                     "still needs evidence" % (e, n))
        # A check that is not required (gate: false, or its `when` selects no changed file) and that CI refused or
        # skipped on the head still needs evidence (merge-gate.md rule 2, Checks with gate: false), so it runs too,
        # labelled as every check; one cancelled there needs a re-run in CI, which no evidence replaces.
        workflows = {w for w, _ in listed}
        for e in checks or []:
            if e["name"] in others and e["name"] not in unrun and e["workflow"] not in workflows:
                if ci_not_run(github, e):
                    unrun.append(e["name"])
                elif e["bucket"] == "cancel":
                    note("factory verify: the check %s was cancelled on this head: re-run it in CI, since no evidence "
                         "covers a cancelled check (merge-gate.md rule 2)" % e["name"])
        unrun = [name for name in others if name in unrun]                     # in factory.yaml's order
        # ci.external (the head's list and the base's, as rule 2 reads them): with a pull request, each listed job
        # its checks show needs local evidence, by the commands its steps run in the workflow file at the head, or,
        # for a job GitHub refused that covered_by covers (gate_covered_by), by the checks it names, which run here
        # as every check does (one the head's factory.yaml does not have cannot run, and is named).
        ext, covered = [], {}
        if listed and n is not None:
            ext, uncovered, covered = verify_external(github, checks, root, head, listed, env,
                                                      lambda w, j: gate_covered_by(cfg, base_cfg, w, j))
        covering = list(dict.fromkeys(x for v in covered.values() for x in v))
        cover_run = [name for name in others if name in covering and name not in unrun]
        cover_gone = [x for x in covering if x != "verify" and x not in cfg["checks"]]
        needed = [(name, c) for name, c in cfg["checks"].items() if name in names or name in unrun or
                  name in cover_run]
        not_gating = [name for name, c in cfg["checks"].items() if not c["gate"] and name in others and
                      name not in unrun and name not in cover_run]
        skipped = [name for name in others if name not in unrun and name not in not_gating and name not in cover_run]
        # --no-heavy (no pull request, so no evidence): a heavy check does not run in full; the gate runs it under the
        # machine's heavy lock (factory-implement § 5.2). The output says so, and the summary line is not a full run's.
        left = [name for name, c in needed if c["heavy"]] if no_heavy else []
        steps = verify_steps(cfg, [(name, c) for name, c in needed if name not in left]) + ext
        named = ["%s / %s" % x for x in listed]
        cover_lines = ["%s / %s: %s" % (w, j, ", ".join(v)) for (w, j), v in covered.items()]
        shown = "\n".join([step["cmd"] for step in steps] + [step["label"] for step in steps] + skipped + not_gating +
                          unrun + gone + uncovered + named + left + cover_lines)
        if holds_marker(shown):
            raise Stop("a command in the head's factory.yaml or workflows reads as a record marker (factory:gate, "
                       ":evidence or :review), which would contradict the record; nothing ran")
        if redact(shown) != shown:
            raise Stop("a command in the head's factory.yaml or workflows looks like it holds a credential; nothing "
                       "ran")
        for name in gone:
            note("factory verify: %s's factory.yaml requires the check %s for this diff, and the head's has no such "
                 "check, so nothing can run for it (a pull request that changes commands.checks is gated by hand)"
                 % (base_name, name))
        for why in uncovered:
            note("factory verify: no local evidence can stand for the ci.external job %s; it must run in CI" % why)
        for name in cover_gone:
            note("factory verify: ci.external's covered_by names the check %s, and the head's factory.yaml has no such "
                 "check, so nothing can run for it (a pull request that changes commands.checks is gated by hand)"
                 % name)
        for name in left:
            note("factory verify: --no-heavy: the heavy check %s is not run; it is left to the gate" % name)
        # A selected heavy check: the run takes one heavy slot before its first step (setup) and holds it until it
        # ends, so no other heavy run takes the machine between steps and the light steps run under it too (#571).
        # Taken inside the try, as cmd_lock does: a signal while waiting in line gives the ticket back at once, and
        # the finally gives it back once on every exit. Under factory lock heavy, take() reuses the inherited slot.
        heavy = [name for name, c in needed if c["heavy"] and name not in left]
        if any(step["heavy"] for step in steps):
            note("factory verify: the heavy check %s runs, so this run holds a heavy slot from before setup until it "
                 "ends" % ", ".join(heavy))
            slot = Slot("heavy", heavy_limit)
            slot.take("factory verify")
        elif os.environ.get("FACTORY_LOCK_HEAVY_CLAIM") is not None:
            # A held ticket (lock heavy --wait-only) that this run, with no heavy step, does not need: give it back now.
            unused = Slot("heavy", heavy_limit)
            try:
                unused.drop_claim("factory verify", os.environ.pop("FACTORY_LOCK_HEAVY_CLAIM"))
            finally:
                unused.give_back()
        for i, step in enumerate(steps):
            note("factory verify: %s: %s" % (step["label"], step["cmd"].splitlines()[0] if step["cmd"] else ""))
            log = os.path.join(folder, "step-%d.log" % i)
            rc = run_step(step, wt, env, log, slot)
            output = read_log(log)
            counts = test_counts(output) if step["kind"] == "test" else None
            why_failed = None
            if rc != 0:
                why_failed = "exit %d" % rc if rc > 0 else "ended by signal %d" % -rc
            elif counts and counts[2] > 0:
                why_failed = "exit 0, but its output reports %d failed" % counts[2]
            if why_failed:
                report_failure(step, why_failed, output, head, log)
                note("factory verify: nothing was posted")
                return 2
            lines.append(evidence_line(step, counts))
    except Signalled as e:
        raise Stop("stopped by signal %d; nothing was posted" % e.signum, 128 + e.signum)
    finally:
        restore_signals(old)
        if marker:
            marker.remove()
        if slot:
            slot.give_back()
        if added:
            try:
                git(root, "worktree", "remove", "--force", wt, what="the temporary worktree could not be removed")
            except Stop as e:
                note("factory verify: %s; run git worktree prune" % e.message)
        shutil.rmtree(folder, ignore_errors=True)

    status = ("up to date with %s at %s" % (base_name, base) if fork_point == base else
              "not up to date with %s at %s; evidence for this head never passes merge-gate rule 1: the updated "
              "head needs its own" % (base_name, base))
    kind = (" --no-heavy", "a partial local run, never evidence,") if no_heavy else ("", "local evidence")
    rest = ["🤖 factory verify%s: %s for head %s, tree %s (%s)" % (kind + (head, tree, status)),
            "FACTORY_TEST_WORKERS=%d" % workers] + lines
    if unrun:
        rest.append("Not required for this diff, and run because CI refused or skipped them on this head: %s"
                    % ", ".join(unrun))
    if skipped:
        rest.append("Not needed for this diff (no changed file matches their `when`): %s" % ", ".join(skipped))
    if not_gating:
        rest.append("Left out, not gating (`gate: false`): %s" % ", ".join(not_gating))
    if gone:
        rest.append("Required by %s's factory.yaml for this diff, and not a check of the head's, so no entry can name "
                    "its command (a pull request that changes commands.checks is gated by hand): %s"
                    % (base_name, ", ".join(gone)))
    if uncovered:
        rest.append("ci.external jobs no local evidence can stand for (they must run in CI): %s" % "; ".join(uncovered))
    if cover_lines:
        rest.append("ci.external jobs GitHub refused on this head, covered by the checks covered_by names: %s"
                    % "; ".join(cover_lines))
    if cover_gone:
        rest.append("Named by covered_by, and not a check of the head's factory.yaml, so no entry can name its command "
                    "(a pull request that changes commands.checks is gated by hand): %s" % ", ".join(cover_gone))
    if listed and n is None:
        rest.append("ci.external jobs, run only with a pull request (its checks show which need local evidence): %s"
                    % ", ".join(named))
    if no_heavy:
        rest.append("Left to the gate (heavy, not run with --no-heavy, so this is not a full run): %s"
                    % (", ".join(left) or "none selected for this diff"))
    rest.append("Why local: %s" % (why or "none: a run without a pull request is a diagnostic and posts nothing"))
    # The record is the comment's first line and goes nowhere else: everything after it, and everything printed
    # here, holds no marker the release checker would read.
    if holds_marker("\n".join(rest)):
        raise Stop("the comment would hold a record marker after its first line, which would contradict the record; "
                   "nothing was posted")
    text = "\n".join([EVIDENCE % (head, tree)] + rest) + "\n"
    if redact(text) != text:
        raise Stop("the comment looks like it holds a credential; nothing was posted")
    summary = "All %d commands passed on head %s, tree %s." % (len(lines), head, tree)
    if no_heavy:
        # Never the full run's line: that one ends at the tree, this one goes on with the option.
        summary = ("All %d commands passed on head %s, tree %s, with --no-heavy: not a full run (heavy checks left to "
                   "the gate: %s)." % (len(lines), head, tree, ", ".join(left) or "none selected for this diff"))
        say(summary + " Not posted, and never evidence. Its lines:")
        for ln in rest:
            say(ln)
        return 0
    if n is None:
        say(summary + " Not posted (no pull request given). The comment would be the evidence record for this head "
                      "and tree, then:")
        for ln in rest:
            say(ln)
        return 0
    require_not_paused(project, github)
    PROGRESS.step("posting the evidence comment on #%d" % n)
    answer = github.pr_comment(n, text)
    say(summary)
    url = re.search(r"https://\S+#issuecomment-([0-9]+)", answer)
    say("Posted the evidence comment on #%d%s" % (n, ": %s (evidence comment id %s)" % (url.group(0), url.group(1))
                                                 if url else ": %s" % issue_link(project, n, pull=True)))
    return 0


# --- gate --------------------------------------------------------------------------------------------------------------
# factory gate <P> [--record]
# The merge gate of reference/merge-gate.md, rules 1-5, on the pull request's current head <H> against origin's own tip
# <B> of the default branch; with --record, step 6's gate record (reference/deploy-contract.md, rule 2, link 2). Each
# rule is checked as that page states it, and where the hand gate stops, this stops too: a fact it cannot establish
# (who wrote a record, a time order, a result) fails the rule or leaves it "cannot tell", and never passes it. This
# comment says only how the tool reads each rule.
#   - Records and markers are read by factory-release-check's own code, from beside this file, run only once its raw
#     bytes proved to be <B>'s copy (verified_checker; a mismatch refuses, exit 3, before any of it runs): Trust for what proves (the comment's first line, a User with write access, never edited), its loose
#     markers and contradicted() for what contradicts, carried_review() for a review carried over merges of the
#     default branch, and prove() for the gate chain of the default branch's tip.
#   - Who wrote a record is judged the same in both agent-token modes: mode off reads GitHub's comments and the
#     collaborator permission with gh; mode on reads the broker's pr-reviews (each item's author, author_type and
#     updated_at, checked and rebuilt by the broker) and its permission verb. An answer without those fields (an older
#     broker) is a failed read, never a comment that proves nothing. The tip's gate chain (rule 1 between nightlies)
#     is proved by the same prove() in both modes: mode off, its reads are gh's (GhReads); mode on, GateTipReads gives
#     it the broker's commit-pulls, commit-tree, commit-check-runs, commit-statuses, job-view and fetch, whose fields
#     the broker checks and rebuilds, and a failed read is the release checker's GhError, as gh's is in mode off.
#   - Rule 1: the base is the default branch and <B> (origin's tip by ls-remote, and the fetched ref) is an ancestor of
#     <H>. The default branch is green when the latest finished nightly (ci.nightly in <B>'s factory.yaml; the core's
#     factory-nightly.yml) passed on a commit, or skipped on a commit an earlier nightly passed on (nothing changed),
#     and that commit is <B> or only ci.skip_paths changed since (in agent-token mode on, the commit must be <B>
#     itself). Any other latest finished nightly (red, cancelled, unknown, or a skip it cannot back) is the default
#     branch red: the rule fails, and the tip's merge is not read (factory-lead › Default branch red; the fix for it
#     merges through the hand gate, merge-gate.md rule 1). Between
#     nightlies (none finished, ci.nightly empty, or a green one older than <B> with more than ci.skip_paths since, or
#     in mode on any older one: there the ci.skip_paths shortcut is not taken), it is green when <B>'s own merge proves
#     under factory-release-check's prove(): the gate record in force at its merge, the checks and evidence it relied
#     on and the review in force then, with nothing later contradicting them ("the latest merge's gate evidence on the
#     tip").
#     A nightly or a factory.yaml it cannot read leaves the rule "cannot tell".
#   - Rule 2: the required checks are verify and every commands.checks entry with gate not false whose `when` selects a
#     file of the pull request's own changed-file list, in <H>'s factory.yaml or in <B>'s (gate_required, as factory
#     verify reads them): a pull request that takes an entry out, narrows its `when` or sets `gate: false` is still
#     held to it, and one whose <H> no longer has the entry fails the rule (no evidence can name its command; such a
#     pull request is gated by hand). When <B>'s file cannot be used, <H>'s alone counts and rule 1 cannot tell. Every
#     entry of the pull request's checks is judged: pending or cancelled has not finished; a failure counts
#     as refused only on the page's signature (mode off: a job with no steps and no runner and an annotation saying it
#     was not started; mode on, the column of github-access.md: run-view lists the job with no steps), and any other
#     failure is red. A red or unfinished check fails the rule whatever the evidence. A required check that did not
#     pass in CI, and every check refused or skipped, required or not (step 6.2), need the evidence record for exactly
#     <H> and its tree. Evidence for that tree from another head (a batch gate) is refused: the records carry no batch
#     order, so the gate cannot check what voids a batch (merge-gate.md › The batch gate), and a batch merges by hand.
#     The evidence comment must hold, for each such check, factory verify's entry (evidence_line) for its exact command,
#     saying passed with 0 failed, and no other entry for it; factory verify <P> writes it for a check that is not
#     required (gate: false, or its `when` selects no changed file) too, when the checks show it refused or skipped
#     (merge-gate.md rule 2, Checks with gate: false). factory-ci.yml's jobs that run no command (its selector,
#     and its check job skipped with nothing to run) need none.
#   - ci.external (a project's own workflows; merge-gate.md rules 1 and 2): a listed job is a workflow name and a job
#     name, and a check or job is that job when its name is the job's, or the job's followed by " (" (a matrix variant).
#     Rule 1 reads the lists of <B>'s factory.yaml and of <H>'s (when it can be used: a pull request that adds an entry
#     is held to it too); rule 2 reads <H>'s and <B>'s (when <B>'s cannot be used, rule 1 cannot tell), so a pull
#     request that takes an entry out is still held to it, and one that changes the list is gated by hand.
#   - ci.external in rule 1: per listed workflow, its latest finished run on the default branch (board.md › CI on the
#     default branch; mode off: gh run list --workflow <name> --status completed and every page of the run's jobs; mode
#     on: run-list takes a file, not a name, so the latest GATE_EXT_RUNS runs on the branch, kept by workflowName, and
#     run-view). A listed job missing from that run, or a job of it with any conclusion but success, is red, except a
#     failure that job_refused shows refused (an answer it cannot read leaves the job red, board.md), a skip by the
#     job's own if: alone (external_own_if: the job has an if: in the workflow file at the run's head, and every job it
#     needs, directly or not, succeeded in that run) and a skip only because GitHub refused jobs it needs
#     (external_refused_needs: of every job it needs, directly or not, each one that did not succeed was refused,
#     job_refused, or was skipped while a job it needs did not succeed, and at least one was refused; a refusal there
#     that cannot be read, or a needs: chain the file does not resolve, a cycle included, is "cannot tell", and every
#     branch is read, so a red one wins whatever the order), which are not run and not red; cancelled, timed_out,
#     neutral and any other skip are red. A red one makes the default branch red whatever the nightly or the tip's merge says, so
#     these jobs are read first; a workflow with no finished run on the default branch, a run that cannot be read, or a
#     skip whose cause cannot be told makes rule 1 "cannot tell" unless something else is red: never green. Jobs the
#     list leaves out are not read. A red one's fix merges through the hand gate, as a red nightly's does (merge-gate.md
#     rule 1, The fix for a red ci.external job), and the reason says so.
#   - ci.external in rule 2: a check of a listed workflow never counts as verify or a commands.checks entry. A listed
#     workflow with any check on <H> ran there, and each listed job must have a check in it (else the list no longer
#     matches: the rule fails); its checks are judged like every other. A listed workflow with no check on <H> did not
#     start there. A listed job whose workflow did not start, or whose check was skipped or refused, needs the evidence
#     record for <H> to hold, for each step of the job in the workflow file at <H> (directly in GATE_WORKFLOWS, the
#     file whose name:, or path when it has none, is the listed workflow, read with factory doctor's YAML reader; the
#     job whose name:, or id when it has none, is the listed job), factory verify's entry shape (evidence_line) for
#     that step's exact `run:` with the label GATE_EXT_LABEL, passed with 0 failed: one entry per step, in the steps'
#     order and nothing else under the label (gate_job_entries), so evidence for part of a job never counts (factory
#     verify <P> writes these for each listed job the checks show needs one, verify_external). Evidence stands only for
#     a job whose every step it reproduces exactly (gate_job_commands, a strict subset: each step a `run:` in sh or
#     bash with no env: anywhere, no working directory, no expression and no other action; the one exemption is a
#     leading prefix of steps that are exactly actions/checkout pinned to a commit SHA, before the first run: step,
#     since the evidence runs in a checked-out tree; a checkout after it leaves the job uncovered). For any other job,
#     the rule fails and says why. covered_by: a listed job whose check GitHub refused (job_refused; never one that
#     failed, timed out or was cancelled, nor one skipped or whose workflow did not start) is covered instead by the
#     evidence record for <H> holding factory verify's entry (gate_covers) for every check covered_by names, when the
#     head's factory.yaml and <B>'s both list the job in entries that all give covered_by (gate_covered_by: the names
#     of both, so a pull request that adds or changes covered_by is never covered by its own list alone; <B>'s file
#     unusable means no covered_by). A job of a listed workflow that the list leaves out is not read by either rule:
#     one skipped on <H> needs no evidence. One refused there still fails the rule (step 6.2 needs evidence for it, and
#     no entry can name it), and one that ran and failed, is pending or was cancelled fails it as every other check
#     does (step 6.3; the release judges every check). A skipped check of a workflow no list names (not factory-ci.yml)
#     needs no evidence either when the workflow is one file directly in GATE_WORKFLOWS at <H> and the pull request's
#     changed files leave that file unchanged (unlisted_file); otherwise it needs evidence by its name, as every check
#     that did not run. A workflow file it cannot read, two files with the name, or a job name that is an expression
#     and may be the listed job, leave the rule "cannot tell" for a listed job that needs its steps.
#   - Rule 4: each issue the pull request closes in this repository is read for its "Acceptance contract" section
#     (gate_contract, a strict subset). When the words appear nowhere in its body, or exactly once, as one exact
#     "## Acceptance contract" heading whose section reads `none (<reason>)`, the rule is not applicable and says so;
#     any other spelling, place or count of the words, an empty section, several issues with a contract, or no closed
#     issue fail. With a contract, the latest trusted validation record (Trust, as reviews are read) must pass on <H>
#     itself (gate_validation: verdict=pass, failed=0, unchecked=0, passed=contract>=1, holdouts pass or none, counts
#     that add up), and every later loose validation marker must say the same. A validation never carries over to a new
#     head.
#   - Rule 5: neither the pull request nor an issue it closes in this repository (closingIssuesReferences) carries
#     agent:human or status:needs-human (human-gates.md › H1: a linked approval cannot be read here, so a person
#     decides), the latest review says human=0, and the description's one "Acceptance criteria" list (the core's pull
#     request template) has every task ticked, or unticked with a link to another open issue created after the pull
#     request was opened (gate_acceptance, gap_for_this_pr), or to the criterion's planned exit ticket: an open
#     agent:human issue that the same line, word for word, names alone in an issue the pull request closes
#     (planned_exit, gate_planned_ref).
#   - Step 6, "Leave the records alone": a gate marker that counts as later than any record (in the description, or in
#     a comment without a readable time) fails the gate, since no gate record could stand.
#   - --record: the emergency stop is checked as its own subprocess first, and again right before the post. Before the
#     post, the pull request and origin's default tip are read again and every rule is judged again from fresh reads;
#     anything that moved, or a judgement that differs (another head, base or evidence, or a rule that no longer
#     passes), refuses. The record is the comment's first line; nothing after it, and nothing printed, reads as a
#     marker. Then the record is read back (its address from the post's answer, on this pull request of this
#     repository; the latest trusted gate record, with exactly the fields written) and the commit status
#     GATE_STATUS_CONTEXT is set on <H>, linking it (GateRun.status_flow). The release checker is the one judge of its
#     history: its own check_problems, cut to that context (GateStatusReads), must find nothing before the first write,
#     after the pending (set two seconds past the record's time, since GitHub's times are whole seconds) and after the
#     success, each read back from GitHub first; mode on sets them through the broker's gate-status, and the checker
#     judges the history it left. A failed status write or judgement exits 1 and says the record is there and the
#     status does not back it, and what to do (factory gate <P> --status, or a new head when the history can no longer
#     back any record of this head). When GitHub fails before or at the post, or the record does not read back, the run
#     exits 1 with "pass, but the gate record was NOT posted": do not merge, rerun (GateRun.not_posted). Only a record
#     that read back is reported as posted.
#   - --status: the status alone, for the latest trusted gate record when it passes for <H> on <B> as read now and no
#     gate marker stands after it (exit 2 otherwise), set and judged as above (exit 2 when the history cannot back the
#     record before any write); rules 1-5 are not judged again. Safe to run again.
# Exit codes: 0 pass (and the record posted and the status set, with --record; the status set, with --status); 2 a rule
# fails (with --status: no gate record that holds); 1 a rule cannot be judged (a failed read), the post failed, the
# record does not read back, or the record is posted but its status is not; 3 refused (paused, the pull request is not
# open, something moved or changed before the post); 64 bad usage.

GATE_RECORD = "<!-- factory:gate head=%s base=%s result=pass checks=%s evidence=%s -->"
# The commit status a branch rule on the default branch can require (merge-gate.md step 6; factory-init proposes the
# rule). Set on <H> only after the gate record for <H> is posted and read back: `pending`, then `success`, both linking
# the record comment. The release checker accepts a status context first set after the gate record only when its
# history starts with pending (factory-release-check, check_problems), so success alone would leave the merge unproved.
# Mode off posts both with plain gh; mode on, the broker's gate-status, which checks the comment and the head itself.
GATE_STATUS_CONTEXT = "factory/gate"
GATE_STATUS_DESCRIPTION = "Merge gate record written for this head"     # the broker's own, word for word
GATE_STATUS_LEAD = 2     # seconds past the record's time before the first write: GitHub's times are whole seconds,
#                          and the checker reads a status of the record's own second as in force at the record
GATE_STATUS_WAIT = 10    # the most seconds to wait for that, and for GitHub to list each status set
GATE_STATUS_NEW_HEAD = ("that history stays on this head for good, so no gate record of this head can prove: push a new "
                        "commit or update the branch, and gate the new head")
GATE_COMMENT_URL = re.compile(r"https://github\.com/([A-Za-z0-9_.-]{1,100}/[A-Za-z0-9_.-]{1,100})/pull/"
                              r"([1-9][0-9]{0,9})#issuecomment-([1-9][0-9]{0,19})")
GATE_PR_FIELDS = ("number,state,isDraft,headRefOid,headRefName,baseRefName,body,closingIssuesReferences,labels,"
                  "createdAt")
# Rule 5: an issue that holds the gap of an unticked criterion (gate_gap_issue): it counts when it was created after
# the pull request was opened (its body is not read: a reference in it can be hidden from the page in ways no reader
# here can follow, and an older issue that names the pull request is still not new), or when it is the criterion's
# planned exit ticket: open, labelled agent:human, and named on the criterion's own line in an issue the pull request
# closes (Gate.planned_exit; that issue's body is read as it is at the gate, not as it was when the pull request opened).
GATE_GAP_FIELDS = "number,state,createdAt,labels"
GATE_CHECK_FIELDS = "name,state,bucket,link,workflow"
GATE_BUCKETS = ("pass", "fail", "pending", "skipping", "cancel")
GATE_NIGHTLY = "factory-nightly.yml"    # the core's nightly workflow (templates/workflows), as factory-init names it
GATE_CI = "Factory CI"                   # factory-ci.yml's workflow name (core/templates/README.md › Fixed names)
GATE_SELECTOR = "select checks"          # factory-ci.yml's first job when verify is not in ci.pr: it runs no command
# factory-ci.yml's check job when no check is needed: skipped before its matrix expands, so GitHub names it by its job
# id (checks), by its unexpanded name (${{ matrix.check.name }}) or by that name's bare expression (matrix.check.name,
# what GitHub reports when ci.pr is just [verify]). Exempt only in Factory CI and only skipped: it runs no command, and
# no check may be named so (templates README › Fixed names).
GATE_EMPTY_MATRIX = ("checks", "${{ matrix.check.name }}", "matrix.check.name")
# factory-ci.yml's first job skipped by its own if: (a draft's run): GitHub names it by its name expression, with the
# ci.pr verify placeholder filled in ('true' or 'false'), bare (what GitHub reports) or wrapped in ${{ }}. Exempt only
# in Factory CI and only skipped, like the idle matrix job: a skip runs no command, and verify stays required on its
# own name. Never its job id (verify): a skipped verify is a check that did not run.
GATE_SELECTOR_EXPR = ("'true' == 'true' && 'verify' || 'select checks'",
                      "'false' == 'true' && 'verify' || 'select checks'",
                      "${{ 'true' == 'true' && 'verify' || 'select checks' }}",
                      "${{ 'false' == 'true' && 'verify' || 'select checks' }}")
GATE_HUMAN = ("agent:human", "status:needs-human")      # human-gates.md › H1, on the pull request or on its issue
GATE_REVIEW_KEYS = {"reviews": ("submitted_at",), "inline": ("created_at", "updated_at"),
                    "conversation": ("created_at", "updated_at")}  # mode on: what pr-reviews gives beside the author
GATE_EXT_RUNS = 200                      # mode on: the runs on the default branch read to find a workflow's latest
GATE_EXT_LABEL = "ci.external %s / %s"   # the evidence label of a ci.external job's commands: workflow, job
GATE_WORKFLOWS = ".github/workflows"     # where Actions reads a repository's workflows (top level only)
GATE_CHECKOUT = re.compile(r"actions/checkout@[0-9a-f]{40}")   # the one action a job's evidence may skip (a prefix)
GATE_CHECKOUT_KEYS = {"name", "id", "uses"}   # all a step of that action may hold (no with:, env: or if:)
GATE_RUN_KEYS = {"name", "id", "run", "shell"}  # all a run: step may hold for its evidence to reproduce it
GATE_JOB_LINK = re.compile(r"https://github\.com/([A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+)/actions/runs/([1-9][0-9]{0,18})"
                           r"/job/([1-9][0-9]{0,18})")     # ids of up to 19 digits, as the broker takes them
GATE_NOT_STARTED = re.compile(r"\bjob was not started\b", re.IGNORECASE)
GATE_LOGIN = re.compile(r"[A-Za-z0-9][A-Za-z0-9-]{0,38}")
GATE_PAGES = 50
# The description's "Acceptance criteria" list (core/templates/pull_request_template.md). A strict subset: the heading
# is `#`..`######` or a bold line with exactly those words (an optional colon), at column 0; the list ends at the next
# heading at column 0 (a bold line ends it only after a blank line: right after a line, Markdown reads it as that
# line's continuation); HTML comments and fenced code are not read. A heading or a code fence indented inside the list,
# or a fence never closed, may hide criteria, so it refuses the list. Every task box in the list is a criterion, at any
# depth, and must read `- [ ] text` or `- [x] text` (also `*`, `+`, `X`; one space after the marker, so a task's text
# starts in column 2). Any other line is unreadable at the top level (no indentation, or a list item indented by less
# than 2 columns, which is a sibling of the tasks without a box) and is the explanation of the item above when indented
# further.
GATE_AC_HEADING = re.compile(r" {0,3}(?:#{1,6}[ \t]+acceptance criteria[ \t]*:?(?:[ \t]+#+)?|"
                             r"\*\*acceptance criteria:?\*\*:?)[ \t]*", re.IGNORECASE)
GATE_HEADING = re.compile(r" {0,3}(?:#{1,6}(?:[ \t]|$)|\*\*[^*]+\*\*:?[ \t]*$)")
GATE_TASK = re.compile(r"[-*+] \[([ xX])\][ \t]+(\S.*)")
GATE_BOXED = re.compile(r"(?:[-*+]|[0-9]{1,9}[.)])[ \t]+\[[^\]]?\](?:[ \t]|\Z)")
GATE_ITEM = re.compile(r"(?:[-*+]|[0-9]{1,9}[.)])(?:[ \t]|\Z)")
GATE_FENCE = re.compile(r" {0,3}(`{3,}|~{3,})")
GATE_ISSUE_REF = re.compile(r"(?<![\w/&#])#([1-9][0-9]{0,9})\b")
# Rule 5: a criterion line of an issue the pull request closes that names its planned exit ticket (gate_planned_ref),
# read as a strict subset, each occurrence on its own: the line holds exactly one `#`, also as a person reads it (the
# release checker's loose(): look-alike and full-width characters folded, invisible ones dropped, HTML entities
# decoded), and that `#` starts the one `#N` reference, outside inline code, that every view reads alike. Anything
# else on the line names no planned exit ticket: an invisible (format) character, an HTML entity, raw HTML, an unpaired
# backtick, a square bracket (every Markdown link form, reference links included), a URL or `www.`, `owner/repo#N`,
# `GH-N`, an escaped `\#`. A body that holds a Markdown link reference definition anywhere names none either.
GATE_OTHER_REF = re.compile(r"[\w.-]/[\w.-]+#[0-9]|\bGH-[0-9]|\\#|://|\bwww\.|[\[\]]", re.IGNORECASE)
GATE_LINK_DEF = re.compile(r"^[ \t>*+\-0-9.)]*\[[^\]\n]*\]:", re.MULTILINE)
# Rule 4: an issue's "Acceptance contract" section (core/templates/ticket.md), read as a strict subset (gate_contract):
# only no section or `none (<reason>)` leaves the rule out, so a body the gate cannot read for sure fails it, since a
# false "unreadable" costs one rewording and a false "absent" skips validation.
# - The words. The whole body is normalised at once, across line breaks (gate_contract_views): HTML entities decoded
#   until none is left, the release checker's loose() view (look-alike letters folded, invisible characters dropped),
#   emphasis, code-span backticks, link brackets and backslashes removed, case folded, a letter whose Unicode name
#   ends in a Latin letter (a small capital) read as that letter, and every run of non-letters made one separator. It
#   is read eight ways: before and after decoding, each as it is, without HTML tags, without HTML comments (multiline
#   ones too), and without both (and link destinations). The body is "absent" only when none of them holds
#   "acceptance contract" (the words also run together, or inside longer words).
# - The heading. A section exists only when the words appear exactly once, on a raw line that is exactly the ticket
#   template's "## Acceptance contract" (trailing spaces allowed), outside a code fence, with nothing before it that
#   may make it code or HTML. Before it, a code fence counts only when it opens at column 0, up to the first raw HTML
#   or unpaired backtick; from there on, a line that may open or close a fence or a math block refuses the heading. Raw
#   HTML before it (entities decoded) refuses it as well, since where an element ends cannot be proved without an HTML
#   parser, except an autolink and an HTML comment closed before it by `-->`, with no `--!>` in it, that opens at
#   column 0 or closes on the line it opens on; such an inline (mid-line) one only when no unpaired or escaped
#   backtick comes before either of its markers on its line or on a line before it, since such a backtick may put a
#   marker in a code span and the markup between them outside it. Markup in a code span is not raw HTML when the span
#   pairs on its line within one table cell, on a line no comment opens or closes on, with no unpaired or escaped
#   backtick on that line or before it (such a backtick may open a span that runs across lines).
# - Every other case is unreadable: rule 4 fails and says why. The section runs to the next `#` heading at column 0;
#   one line `none (<reason>)` with a reason, no HTML and no other line break in it reads none, anything else is a
#   contract.
GATE_CONTRACT_HEADING = re.compile(r"## Acceptance contract[ \t]*")      # the template's heading, on the raw line
GATE_CONTRACT_LINE = re.compile(r"\r\n|\r|\n")                           # CommonMark's line endings
GATE_CONTRACT_WORDS = re.compile(r"acceptance ?contract")                 # in gate_contract_views' normal form
GATE_CONTRACT_SEP = re.compile(r"[\W\d_]+")                              # a run of non-letters
GATE_CONTRACT_DROP = re.compile(r"[*_~`\\\[\]]")                         # emphasis, backticks, brackets, escapes
GATE_CONTRACT_LINK = re.compile(r"\]\([^()]*\)")                         # a link's destination, after its text
GATE_CONTRACT_COMMENT = re.compile(r"<!--.*?(?:-->|--!>|\Z)", re.DOTALL)   # an unclosed one runs to the end
GATE_CONTRACT_TAG = re.compile(r"<[A-Za-z/!?](?:[^<>\"']|\"[^\"]*\"|'[^']*')*>")   # quoted values may hold < and >
GATE_CONTRACT_OPEN = re.compile(r"(`{3,}|~{3,})(.*)")                    # a fence opener at column 0, and its info
GATE_CONTRACT_FENCY = re.compile(r"[ \t>*+0-9.)-]*(?:`{3}|~{3}|\$\$)")   # may open or close a fence or math block
GATE_CONTRACT_CODE = re.compile(r"(?<!`)(`+)(?!`)[^|]+?(?<!`)\1(?!`)")   # a code span on one line, in one cell
GATE_CONTRACT_HTML = re.compile(r"<[A-Za-z/!?]")                        # what HTML may read as markup
GATE_CONTRACT_AUTOLINK = re.compile(r"<[A-Za-z][A-Za-z0-9+.-]{1,31}:[^\s<>]*>")
GATE_CONTRACT_LETTER = re.compile(r" LETTER (?:SMALL CAPITAL )?([A-Z])$")   # a Unicode name: a Latin letter
GATE_CONTRACT_DEPTH = 10                                                # rounds of entity decoding, at most
GATE_CONTRACT_END = re.compile(r"#{1,6}(?:[ \t]|$)")                     # the next `#` heading at column 0
GATE_CONTRACT_NONE = re.compile(r"(?:[-*+][ \t]+)?[`*_]*none[ \t]*\((.*)\)[`*_]*\.?", re.IGNORECASE)   # a reason
# The fields of a passing validation (validator.md › Comment format): the counts, then the rest.
GATE_VALIDATION_COUNTS = ("contract", "passed", "failed", "unchecked")


# The fields of GitHub's answers that the tip's gate chain reads (prove() and its reads, in both agent-token modes):
# a missing one is named, so the answer that broke the read can be found. Nothing else of an error is shown.
GATE_SHAPE_KEYS = frozenset(("app", "base", "body", "check_runs", "check_suite", "combined", "completed_at",
                             "conclusion", "context", "created_at", "head", "history", "id", "login", "merge_commit_sha",
                             "merged_at", "number", "ref", "runner", "runner_id", "runner_name", "sha", "slug",
                             "started_at", "state", "status", "statuses", "steps", "total_count", "tree", "type",
                             "updated_at", "user"))


def gate_shape_error(e):
    """What may be said of an error that an answer of an unexpected shape caused: its kind alone, never its text, which
    can hold the answer's own content; for a KeyError, also the key when it is one of GATE_SHAPE_KEYS."""
    kind = type(e).__name__
    if isinstance(e, KeyError) and len(e.args) == 1 and isinstance(e.args[0], str) and e.args[0] in GATE_SHAPE_KEYS:
        return "%s: '%s'" % (kind, e.args[0])
    return kind


class GateUnknown(Exception):
    """A rule cannot be judged: its input is missing or unreadable. Counts as not passed."""


class GateTipReads:
    """factory-release-check's GhReads in agent-token mode on (reference/github-access.md, the broker's column): the
    same reads of the default branch's tip for prove(), through the broker's verbs, which check and rebuild every
    field. A failed read is the release checker's GhError, as a failed gh read is in mode off, so prove() treats it
    the same way in both modes (a job that cannot be read is not shown never started; anything else cannot tell). The
    `repo` each method is given is not used: the broker reads the repository it registered for the checkout."""

    def __init__(self, github, rc, keep):
        self.github, self.rc, self.keep = github, rc, keep
        self._statuses = {}

    def _read(self, on, what, shape):
        try:
            data = self.github._json([], on, what)
        except GitHubError as e:
            raise self.rc.GhError(0, str(e))
        if not isinstance(data, shape):
            raise self.rc.GhError(0, "%s: the answer has an unexpected shape" % what)
        return data

    def commit_tree(self, repo, sha):
        data = self._read(["commit-tree", sha], "reading the tree of %s" % sha[:12], dict)
        if data.get("sha") != sha or not isinstance(data.get("tree"), str) or not SHA.fullmatch(data["tree"]):
            raise self.rc.GhError(0, "reading the tree of %s: the answer is not that commit's tree" % sha[:12])
        return data["tree"]

    def check_runs(self, repo, sha):
        what = "reading the check runs on %s" % sha[:12]
        data = self._read(["commit-check-runs", sha], what, dict)
        runs, total = data.get("check_runs"), data.get("total_count")
        if not isinstance(runs, list) or not all(isinstance(r, dict) for r in runs) or not _int(total):
            raise self.rc.GhError(0, "%s: the answer has an unexpected shape" % what)
        if len(runs) < total:
            raise self.rc.Unverifiable("%s: the answer lists %d of the %d check runs" % (what, len(runs), total))
        return runs

    def job_ran(self, repo, job):
        data = self._read(["job-view", str(job)], "reading job %s" % job, dict)
        if str(data.get("id")) != str(job) or not _int(data.get("steps")) or not isinstance(data.get("runner"), bool):
            raise self.rc.GhError(0, "reading job %s: the answer is not that job" % job)
        return data["steps"] > 0 or data["runner"]

    def _commit_statuses(self, sha):
        """The broker's commit-statuses for `sha`, read once for both of prove()'s status reads."""
        if sha not in self._statuses:
            what = "reading the commit statuses of %s" % sha[:12]
            data = self._read(["commit-statuses", sha], what, dict)
            history, combined = data.get("history"), data.get("combined")
            statuses = combined.get("statuses") if isinstance(combined, dict) else None
            if not isinstance(history, list) or not all(isinstance(x, dict) for x in history) or \
                    not isinstance(statuses, list) or not all(isinstance(x, dict) for x in statuses) or \
                    not _int(combined.get("total_count")):
                raise self.rc.GhError(0, "%s: the answer has an unexpected shape" % what)
            if len(statuses) < combined["total_count"]:
                raise self.rc.Unverifiable("%s: the answer lists %d of the %d statuses" % (
                    what, len(statuses), combined["total_count"]))
            self._statuses[sha] = (history, combined, statuses)
        return self._statuses[sha]

    def status_history(self, repo, sha):
        return self._commit_statuses(sha)[0]

    def combined_status(self, repo, sha):
        _, combined, statuses = self._commit_statuses(sha)
        return combined, statuses

    def fetch_pull_head(self, remote, number, head):
        """As the release checker's fetch_pull_head: True only when `head` is in the clone afterwards. Through the
        broker's fetch, which brings pull request `number`'s head as origin/pr/<number> (and keeps the gated pull
        request's, `keep`); a fetch that fails proves nothing."""
        if self.rc.has_commit(head):
            return True
        prs = [str(n) for n in dict.fromkeys((self.keep, number))]
        try:
            self.github._run([], ["fetch"] + [x for n in prs for x in ("--pr", n)],
                             "fetching pull request #%s" % number)
        except GitHubError:
            return False
        return self.rc.has_commit(head)


def gate_checker(source=None):
    """factory-release-check's module, loaded by load_checker() (from `source` when given): the one parser of records
    and markers, their trust and time order, the review carry-over and the proof of a merge."""
    mod = load_checker(source)
    for name in ("Trust", "contradicted", "carried_review", "prove", "has_commit", "escape", "FULL_SHA", "COUNT",
                 "FOREVER", "LINE_BREAK", "WRITE_PERMISSIONS", "WRITE_ROLES", "Unverifiable", "GhError", "GhReads"):
        if not hasattr(mod, name):
            raise Stop("factory-release-check next to factory lacks %s, which the gate reads records with; restore the "
                       "core files with factory update" % name)
    if "validation" not in (getattr(mod, "RECORD_KEYS", None) or {}):
        raise Stop("factory-release-check next to factory does not know the validation record, which rule 4 reads; "
                   "restore the core files with factory update")
    return mod


def verified_checker(root, base, default, done, path=CHECKER_PATH):
    """The gate's checker module, run only after its bytes proved to be the default branch's own: the raw bytes next
    to this file (or, when this run already loaded the checker, the bytes it ran from) are compared byte for byte with
    the blob at `path` (CHECKER_PATH) in <base>, read from git, and only those verified bytes are compiled and run. Otherwise a
    refusal (exit 3) with `done` (what was not done), before any of the checker runs. The gate and factory markers judge
    records with the default branch's checker (merge-gate.md step 6, "Which checker judges"); run from another checkout
    (a pull request's worktree, a home that is behind), the checker beside the tool may read records otherwise, or not
    load at all. Replace refs are not followed: they could show other bytes for <base>'s copy."""
    listing = git(root, "--no-replace-objects", "ls-tree", "-z", base, "--", path, raw=True,
                  what="%s at %s cannot be read" % (default, base[:12]))
    m = re.fullmatch(rb"(100644|100755) blob ([0-9a-f]{40}|[0-9a-f]{64})\t[^\0]*\0", listing)
    if not listing:
        why = "%s at %s has no %s to compare the release checker beside this tool with" % (default, base[:12], path)
    elif not m:
        why = "%s at %s holds %s as something other than one regular file" % (default, base[:12], path)
    else:
        theirs = git(root, "--no-replace-objects", "cat-file", "blob", m.group(2).decode(), raw=True,
                     what="%s's %s cannot be read" % (default, path))
        mine = _checker_source[0] if _checker else checker_bytes()
        if mine == theirs:
            return gate_checker(mine)
        why = ("the release checker beside this tool (%s) is not %s's copy at %s (%s), so none of it was run: run the "
               "tool from your home checkout of %s, up to date with origin (merge-gate.md step 6, Which checker "
               "judges)" % (os.path.join(HERE, "factory-release-check"), default, base[:12], path, default))
    raise Stop("refused: %s; %s" % (why, done), 3)


class GateGitHub(GitHub):
    """The gate's reads, in both columns of reference/github-access.md (Pull requests, Workflow runs, Issues)."""

    def __init__(self, project):
        GitHub.__init__(self, project)
        self._writers = {}

    def forget(self):
        """Drop what this run remembered (repository permissions), so a second judgement reads everything again."""
        self._writers = {}

    def post_gate_status(self, head, state, url):
        """Mode off: one GATE_STATUS_CONTEXT status on `head`, with plain gh, linking `url` (the gate record comment);
        GitHub's id for it."""
        what = "setting the commit status %s to %s on %s" % (GATE_STATUS_CONTEXT, state, head[:12])
        data = self._json(self._gh("api", "--method", "POST", "repos/%s/statuses/%s" % (self.repo, head),
                                   "-f", "state=" + state, "-f", "context=" + GATE_STATUS_CONTEXT,
                                   "-f", "target_url=" + url, "-f", "description=" + GATE_STATUS_DESCRIPTION), [], what)
        sid = data.get("id") if isinstance(data, dict) else None
        if not _int(sid):
            raise GitHubError("%s: GitHub's answer has no status id" % what)
        return sid

    def broker_gate_status(self, n, head, url):
        """Mode on: the broker's gate-status, which reads the pull request's head and the comment itself, refuses
        unless the comment is the gate record for `head` by an author with write access, and sets pending, then
        success, judging the history after each (github-access.md)."""
        self._run([], ["gate-status", str(n), "--head", head, "--target", url],
                  "setting the commit status %s on %s" % (GATE_STATUS_CONTEXT, head[:12]))

    def _attempt(self, off, on, what):
        """(exit code, stdout, stderr) of one step whose exit code means more than failed or not."""
        argv = off if self.mode == "off" else [self.broker] + on
        tool = argv[0] if self.mode == "off" else "factory-github"
        try:
            p = subprocess.run(argv, cwd=self.project.root, stdin=subprocess.DEVNULL, stdout=subprocess.PIPE,
                               stderr=subprocess.PIPE, timeout=GH_TIMEOUT)
        except FileNotFoundError:
            raise GitHubError("%s: %s is not installed" % (what, tool))
        except (OSError, subprocess.SubprocessError):
            raise GitHubError("%s: the command did not finish" % what)
        return p.returncode, p.stdout.decode("utf-8", "replace"), p.stderr.decode("utf-8", "replace")

    def _api(self, path, what):
        """One `gh api` GET; mode off only (mode on has a verb for every read the gate makes in that mode)."""
        return self._json(self._gh("api", "-H", "Accept: application/vnd.github+json", path), [], what)

    def _api_pages(self, path, what):
        items = []
        for page in range(1, GATE_PAGES + 1):
            batch = self._api("%s?per_page=100&page=%d" % (path, page), what)
            if not isinstance(batch, list) or not all(isinstance(x, dict) for x in batch):
                raise GitHubError("%s: the answer is not a list" % what)
            items += batch
            if len(batch) < 100:
                return items
        raise GitHubError("%s: more than %d pages, which cannot be read whole" % (what, GATE_PAGES))

    def gate_pr(self, n):
        """number, state, draft, head, branch, base, body, labels, and `closes`: the issues of this repository it
        closes."""
        what = "reading pull request #%d" % n
        data = self._json(self._gh("pr", "view", str(n), "-R", self.repo or "", "--json", GATE_PR_FIELDS),
                          ["pr-view", str(n)], what)
        if not isinstance(data, dict) or data.get("number") != n:
            raise GitHubError("%s: the answer is not that pull request" % what)
        state, head, draft, body = data.get("state"), data.get("headRefOid"), data.get("isDraft"), data.get("body")
        if not isinstance(state, str) or state.upper() not in ("OPEN", "CLOSED", "MERGED"):
            raise GitHubError("%s: no open, closed or merged state in the answer" % what)
        if not isinstance(head, str) or not SHA.fullmatch(head):
            raise GitHubError("%s: the head is not a full commit SHA" % what)
        if not isinstance(draft, bool):
            raise GitHubError("%s: isDraft is not true or false" % what)
        if body is not None and not isinstance(body, str):
            raise GitHubError("%s: the description is not text" % what)
        if not isinstance(data.get("labels"), list):
            raise GitHubError("%s: the answer has no list of labels" % what)
        labels = _labels(data)
        for key in ("baseRefName", "headRefName"):
            if not branch_name(data.get(key)):
                raise GitHubError("%s: %s is not a branch name" % (what, key))
        refs = data.get("closingIssuesReferences")
        if not isinstance(refs, list):
            raise GitHubError("%s: closingIssuesReferences is not a list" % what)
        here, closes = self.project.repo().lower(), []
        for ref in refs:
            if not isinstance(ref, dict) or not _int(ref.get("number")):
                raise GitHubError("%s: a closing issue reference has an unexpected shape" % what)
            m = ISSUE_URL.fullmatch(ref.get("url") or "")
            if m:
                where = "%s/%s" % (m.group(1), m.group(2))
            else:
                repo = ref.get("repository") if isinstance(ref.get("repository"), dict) else {}
                own = repo.get("owner") if isinstance(repo.get("owner"), dict) else {}
                if not isinstance(repo.get("name"), str) or not isinstance(own.get("login"), str):
                    raise GitHubError("%s: a closing issue reference names no repository" % what)
                where = "%s/%s" % (own["login"], repo["name"])
            if where.lower() == here and ref["number"] not in closes:
                closes.append(ref["number"])
        created = data.get("createdAt")
        return {"number": n, "state": state.upper(), "draft": draft, "head": head, "branch": data["headRefName"],
                "base": data["baseRefName"], "body": body or "", "labels": labels, "closes": closes,
                "created": created if isinstance(created, str) else None}

    def gate_gap_issue(self, n):
        """Rule 5: an issue an unticked criterion links: state, created (createdAt as given, None when the answer has
        none) and labels (None when the answer has no list of labels: unknown, never no labels)."""
        what = "reading issue #%d" % n
        data = self._json(self._gh("issue", "view", str(n), "-R", self.repo or "", "--json", GATE_GAP_FIELDS),
                          ["issue-view", str(n)], what)
        issue = _issue(data)
        if issue["number"] != n:
            raise GitHubError("%s gave issue #%d" % (what, issue["number"]))
        created = data.get("createdAt")
        return {"number": n, "state": issue["state"],
                "created": created if isinstance(created, str) else None,
                "labels": issue["labels"] if isinstance(data.get("labels"), list) else None}

    def open_prs(self):
        """The numbers of the open pull requests, lowest first (factory markers). PR_LIMIT or more is refused: the list
        is never read in part."""
        what = "reading the open pull requests"
        data = self._json(self._gh("pr", "list", "-R", self.repo or "", "--state", "open", "--limit", str(PR_LIMIT),
                                   "--json", "number"), ["pr-list", "--state", "open", "--limit", str(PR_LIMIT)], what)
        if not isinstance(data, list) or not all(isinstance(p, dict) and _int(p.get("number")) for p in data):
            raise GitHubError("%s: the answer is not a list of pull requests" % what)
        if len(data) >= PR_LIMIT:
            raise GitHubError("%s: %d or more, which cannot be read whole" % (what, PR_LIMIT))
        return sorted({p["number"] for p in data})

    def pr_checks(self, n):
        """Every check run and commit status on the pull request's head, as `gh pr checks` lists them: name, bucket,
        state (upper case), link and workflow. No checks at all is an empty list in both modes: gh says "no checks
        reported" and exits 1, and in mode on the broker hands that message and exit code back unchanged (as it does
        every failure of gh). Any other failure cannot tell."""
        what = "reading the checks of pull request #%d" % n
        code, out, err = self._attempt(self._gh("pr", "checks", str(n), "-R", self.repo or "", "--json",
                                                GATE_CHECK_FIELDS), ["pr-checks", str(n)], what)
        if code == 1 and "no checks reported" in err:
            return []
        if code != 0 and not (self.mode == "off" and code == 8):     # gh exits 8 while checks are pending
            raise GitHubError("%s failed (exit %d: %s)" % (what, code, short(err)))
        try:
            data = json_total(out)
        except ValueError:
            raise GitHubError("%s: the answer is not JSON" % what)
        if not isinstance(data, list):
            raise GitHubError("%s: the answer is not a list" % what)
        entries = []
        for e in data:
            if not isinstance(e, dict) or not isinstance(e.get("name"), str) or e.get("bucket") not in GATE_BUCKETS \
                    or not isinstance(e.get("state"), str):
                raise GitHubError("%s: a check has an unexpected shape" % what)
            link, workflow = e.get("link"), e.get("workflow")
            entries.append({"name": e["name"], "bucket": e["bucket"], "state": e["state"].upper(),
                            "link": link if isinstance(link, str) else "",
                            "workflow": workflow if isinstance(workflow, str) else ""})
        return entries

    def job_refused(self, link):
        """(True, why) when the job behind a failed check is one GitHub Actions refused to start, on merge-gate.md
        rule 2's signature; (False, why) otherwise: when unsure, it is red."""
        m = GATE_JOB_LINK.fullmatch(link)
        if not m or m.group(1).lower() != self.project.repo().lower():
            return False, "not a job of this repository's Actions, so it cannot be shown refused"
        run, job = m.group(2), m.group(3)
        if self.mode == "off":
            data = self._api("repos/%s/actions/jobs/%s" % (self.repo, job), "reading job %s" % job)
            if not isinstance(data, dict) or not isinstance(data.get("steps"), list):
                raise GitHubError("reading job %s: the answer has no list of steps" % job)
            if data["steps"] or data.get("runner_name") or data.get("runner_id"):
                return False, "job %s ran: it has steps or a runner" % job
            notes = self._api_pages("repos/%s/check-runs/%s/annotations" % (self.repo, job),
                                    "reading the annotations of job %s" % job)
            if any(isinstance(a.get("message"), str) and GATE_NOT_STARTED.search(a["message"]) for a in notes):
                return True, "job %s has no steps, no runner and an annotation saying it was not started" % job
            return False, "job %s has no steps and no runner, but no annotation says it was not started" % job
        data = self._json([], ["run-view", run], "reading workflow run %s" % run)
        jobs = data.get("jobs") if isinstance(data, dict) else None
        if not isinstance(jobs, list):
            raise GitHubError("reading workflow run %s: the answer has no list of jobs" % run)
        for j in jobs:
            if isinstance(j, dict) and str(j.get("databaseId")) == job:
                steps = j.get("steps")
                if isinstance(steps, list) and not steps and str(j.get("conclusion")).lower() == "failure":
                    return True, "job %s has no steps (run-view)" % job
                return False, "job %s ran: run-view lists its steps" % job
        return False, "run-view of run %s does not list job %s" % (run, job)

    def conversation(self, n, body):
        """(comments, others) of a pull request, shaped as factory-release-check reads them: the conversation's
        comments, where records live, and the formal reviews, inline review comments and the description (`body`,
        unless None), where only contradicting markers can sit. The description has no time: a marker in it always
        counts as later. Mode on: pr-reviews gives the same in fixed fields (author, author_type, the times; a formal
        review's only time is its submission, as in mode off), and every item must carry them: an older broker's
        answer, without them, is a failed read."""
        what = "reading the comments of pull request #%d" % n
        # `where` names the place for factory markers; the release checker's code reads no such key.
        others = [] if body is None else [{"body": body, "user": {"type": "User"}, "where": "the description"}]
        if self.mode == "off":
            comments = self._api_pages("repos/%s/issues/%d/comments" % (self.repo, n), what)
            for r in self._api_pages("repos/%s/pulls/%d/reviews" % (self.repo, n), what):
                others.append({"body": r.get("body"), "user": r.get("user"), "created_at": r.get("submitted_at"),
                               "updated_at": r.get("submitted_at"), "where": "formal review %s" % _where_id(r)})
            for c in self._api_pages("repos/%s/pulls/%d/comments" % (self.repo, n), what):
                others.append({"body": c.get("body"), "user": c.get("user"), "created_at": c.get("created_at"),
                               "updated_at": c.get("updated_at"), "where": "inline review comment %s" % _where_id(c)})
            return comments, others
        data = self._json([], ["pr-reviews", str(n)], what)
        if not isinstance(data, dict) or not all(isinstance(data.get(k), list) and
                                                 all(isinstance(x, dict) for x in data[k])
                                                 for k in GATE_REVIEW_KEYS):
            raise GitHubError("%s: the answer has an unexpected shape" % what)
        for kind, keys in GATE_REVIEW_KEYS.items():
            if not all(k in x for x in data[kind] for k in ("id", "body", "author", "author_type") + keys):
                raise GitHubError("%s: the broker's pr-reviews gives no account type or edit time (an older broker); "
                                  "install the current factory-github" % what)

        def item(c, created, updated, where=None):
            x = {"id": c["id"], "body": c["body"], "user": {"login": c["author"], "type": c["author_type"]},
                 "created_at": c[created], "updated_at": c[updated]}
            if where:
                x["where"] = "%s %s" % (where, _where_id(c))
            return x
        comments = [item(c, "created_at", "updated_at") for c in data["conversation"]]
        others += [item(r, "submitted_at", "submitted_at", "formal review") for r in data["reviews"]]
        others += [item(c, "created_at", "updated_at", "inline review comment") for c in data["inline"]]
        return comments, others

    def writer(self, login):
        """Whether `login` has write, maintain or admin permission on the repository now (the release checker's rule).
        Not a collaborator (404; the broker's permission says none) is False; any other failed lookup is an error."""
        if not isinstance(login, str) or not GATE_LOGIN.fullmatch(login):
            return False
        if login not in self._writers:
            what = "reading the repository permission of %s" % login
            code, out, err = self._attempt(self._gh("api", "repos/%s/collaborators/%s/permission" % (self.repo, login)),
                                           ["permission", login], what)
            if code != 0 and self.mode == "off" and "HTTP 404" in err:
                answer = {}
            elif code != 0:
                raise GitHubError("%s failed (%s)" % (what, short(err)))
            else:
                try:
                    answer = json_total(out)
                except ValueError:
                    raise GitHubError("%s: the answer is not JSON" % what)
            if self.mode != "off" and (not isinstance(answer, dict) or answer.get("login") != login):
                raise GitHubError("%s: the broker's answer is not that login's permission" % what)
            rc = _checker[0]
            answer = answer if isinstance(answer, dict) else {}
            self._writers[login] = (answer.get("permission") in rc.WRITE_PERMISSIONS
                                    or answer.get("role_name") in rc.WRITE_ROLES)
        return self._writers[login]

    def merged_as(self, sha, branch):
        """The pull requests merged into `branch` as exactly `sha`, as GitHub's REST API gives them (what
        factory-release-check's prove() reads). Mode on: the broker's commit-pulls, the same fields checked and
        rebuilt."""
        what = "reading the pull request merged as %s" % sha[:12]
        if self.mode == "off":
            pulls = self._api_pages("repos/%s/commits/%s/pulls" % (self.repo, sha), what)
        else:
            pulls = self._json([], ["commit-pulls", sha], what)
            if not isinstance(pulls, list) or not all(isinstance(p, dict) for p in pulls):
                raise GitHubError("%s: the answer is not a list" % what)
        found = []
        for p in pulls:
            head = (p.get("head") or {}).get("sha") if isinstance(p.get("head"), dict) else None
            if p.get("merged_at") and p.get("merge_commit_sha") == sha and _int(p.get("number")) and \
                    isinstance(p.get("base"), dict) and p["base"].get("ref") == branch and \
                    isinstance(head, str) and SHA.fullmatch(head):
                found.append(p)
        return found

    def tip_reads(self, rc, keep):
        """What prove() reads GitHub with: None in mode off (its own GhReads, plain gh); mode on, GateTipReads, which
        keeps the fetched head of pull request `keep` (the one being gated) when it fetches."""
        return None if self.mode == "off" else GateTipReads(self, rc, keep)

    def nightly_runs(self, branch):
        """The latest runs of the core's nightly workflow on `branch`, newest first: id, status, conclusion, head."""
        what = "reading the nightly runs on %s" % branch
        data = self._json(self._gh("run", "list", "-R", self.repo or "", "--workflow", GATE_NIGHTLY, "--branch",
                                   branch, "--limit", "20", "--json", "databaseId,status,conclusion,headSha"),
                          ["run-list", "--workflow", GATE_NIGHTLY, "--branch", branch, "--limit", "20"], what)
        if not isinstance(data, list):
            raise GitHubError("%s: the answer is not a list" % what)
        runs = []
        for r in data:
            if not isinstance(r, dict) or not _int(r.get("databaseId")) or not isinstance(r.get("status"), str) or \
                    not isinstance(r.get("headSha"), str) or not SHA.fullmatch(r["headSha"]):
                raise GitHubError("%s: a run has an unexpected shape" % what)
            runs.append({"id": r["databaseId"], "status": r["status"].lower(), "head": r["headSha"],
                         "conclusion": str(r.get("conclusion") or "").lower()})
        return runs

    def external_run(self, workflow, branch):
        """The latest finished run (id, head, conclusion) of the workflow named `workflow` on `branch`, or None when it
        has none (board.md › CI on the default branch). Mode on: run-list takes a workflow file, not a name, so the
        latest GATE_EXT_RUNS runs on the branch are read and kept by their workflowName; when none of a full list is a
        finished run of it, its latest one cannot be found."""
        what = "reading the latest finished run of %s on %s" % (_checker[0].escape(workflow), branch)
        data = self._json(self._gh("run", "list", "-R", self.repo or "", "--workflow", workflow, "--branch", branch,
                                   "--status", "completed", "--limit", "1", "--json",
                                   "databaseId,status,conclusion,headSha,workflowName"),
                          ["run-list", "--branch", branch, "--limit", str(GATE_EXT_RUNS)], what)
        if not isinstance(data, list):
            raise GitHubError("%s: the answer is not a list" % what)
        for r in data:
            if not isinstance(r, dict) or not _int(r.get("databaseId")) or not isinstance(r.get("status"), str) or \
                    not isinstance(r.get("headSha"), str) or not SHA.fullmatch(r["headSha"]) or \
                    not isinstance(r.get("workflowName"), str):
                raise GitHubError("%s: a run has an unexpected shape" % what)
            if r["workflowName"] == workflow and r["status"].lower() == "completed":
                return {"id": r["databaseId"], "head": r["headSha"], "conclusion": str(r.get("conclusion") or "").lower()}
            if self.mode == "off":
                raise GitHubError("%s: gh gave a run that is not a finished run of that workflow" % what)
        if self.mode != "off" and len(data) >= GATE_EXT_RUNS:
            raise GitHubError("%s: none of the latest %d runs on %s is a finished run of it" % (what, GATE_EXT_RUNS,
                                                                                               branch))
        return None

    def run_jobs(self, run):
        """Every job of workflow run `run` (its latest attempt), every page: id, name and conclusion."""
        what = "reading the jobs of workflow run %d" % run
        jobs = []
        if self.mode == "off":
            for page in range(1, GATE_PAGES + 1):
                data = self._api("repos/%s/actions/runs/%d/jobs?per_page=100&page=%d" % (self.repo, run, page), what)
                batch = data.get("jobs") if isinstance(data, dict) else None
                if not isinstance(batch, list) or not _int(data.get("total_count")):
                    raise GitHubError("%s: the answer has no list of jobs and their count" % what)
                jobs += batch
                if len(batch) < 100:
                    break
            else:
                raise GitHubError("%s: more than %d pages, which cannot be read whole" % (what, GATE_PAGES))
            if len(jobs) != data["total_count"]:
                raise GitHubError("%s: %d jobs read, but the run counts %d" % (what, len(jobs), data["total_count"]))
            key = "id"
        else:
            data = self._json([], ["run-view", str(run)], what)
            jobs = data.get("jobs") if isinstance(data, dict) else None
            if not isinstance(jobs, list):
                raise GitHubError("%s: the answer has no list of jobs" % what)
            key = "databaseId"
        out = []
        for j in jobs:
            if not isinstance(j, dict) or not _int(j.get(key)) or not isinstance(j.get("name"), str):
                raise GitHubError("%s: a job has an unexpected shape" % what)
            out.append({"id": j[key], "name": j["name"], "conclusion": str(j.get("conclusion") or "").lower()})
        return out


def gate_args(args, usage):
    """(n, record, overrides, status): the pull request, --record, the pull requests each --override-running names,
    and --status (alone with the number)."""
    n, record, overrides, status, i = None, False, [], False, 0
    while i < len(args):
        a = args[i]
        if a in ("-h", "--help"):
            say(usage)
            raise Stop("", 0)
        if a == "--record" and not record:
            record = True
        elif a == "--status" and not status:
            status = True
        elif a == "--override-running" and i + 1 < len(args) and re.fullmatch(r"#?[1-9][0-9]{0,9}", args[i + 1]) \
                and int(args[i + 1].lstrip("#")) not in overrides:
            overrides.append(int(args[i + 1].lstrip("#")))
            i += 1
        elif n is None and re.fullmatch(r"#?[1-9][0-9]{0,9}", a):
            n = int(a.lstrip("#"))
        else:
            raise Stop("unknown argument (not shown); usage: %s" % usage, 64)
        i += 1
    if n is None:
        raise Stop("give one pull request number; usage: %s" % usage, 64)
    if n in overrides:
        raise Stop("--override-running names another pull request whose factory verify runs, not #%d itself; usage: %s"
                   % (n, usage), 64)
    if status and (record or overrides):
        raise Stop("--status takes the pull request number alone; usage: %s" % usage, 64)
    return n, record, overrides, status


def gate_running(project, n, record, overrides):
    """The other pull requests of this repository whose factory verify runs on this machine (RUNNING_DIR): a merge of
    #n now moves the default branch under them and voids each run. Named on every gate; with --record, a refusal
    unless --override-running names each one. A folder that cannot be read safely refuses a record too (it cannot
    tell)."""
    try:
        running = [e for e in running_verifies(project.repo()) if e["n"] != n]
    except Signalled:
        raise
    except Exception as e:  # Unsafe, OSError, a broken helper
        why = str(e) or e.__class__.__name__
        if record:
            raise Stop("refused: the running verifies of this repository cannot be read (%s), so the gate cannot tell "
                       "whether merging #%d voids one; nothing was posted" % (why, n), 3)
        gate_say("factory gate: warning: the running verifies of this repository cannot be read (%s); --record "
                 "refuses until they can" % why)
        return
    open_ = [e for e in running if e["n"] not in overrides]
    for e in running:
        if e["n"] in overrides:
            gate_say("factory gate: --override-running %d: factory verify of %s runs, and merging #%d voids it"
                     % (e["n"], running_line(e), n))
    if not open_:
        return
    names = "; ".join(running_line(e) for e in open_)
    flags = " ".join("--override-running %d" % e["n"] for e in open_)
    if record:
        raise Stop("refused: factory verify runs for %s on this machine; merging #%d now moves the default branch under "
                   "it and voids that run. Merge in the order the gate runs finish: wait for it to end, or pass %s to "
                   "record anyway; nothing was posted" % (names, n, flags), 3)
    gate_say("factory gate: warning: factory verify runs for %s on this machine; merging #%d now moves the default "
             "branch under it and voids that run, so --record refuses unless %s" % (names, n, flags))


def gate_manifests(root, commit, text, folder):
    """Writes into `folder` each deploy target's recipe manifest (.factory/recipes/<recipe>/recipe.yaml) as `commit`
    holds it, read from git's objects, never from a working tree, so factory-doctor judges the target against the
    manifest of the commit it judges. Each part of the path is looked up in that commit's tree: a part that is a link
    there becomes a link here (to a name that does not exist), so the doctor's link refusal holds; a missing part, or
    a manifest that is not a regular file, writes nothing (the doctor then cannot tell). A factory.yaml the reader
    refuses writes nothing: the doctor fails it anyway. GateUnknown when git cannot read the tree."""
    try:
        doc = _doctor.Reader(text.decode("utf-8")).parse()
    except (UnicodeDecodeError, _doctor.Refused):
        return
    deploy = doc.get("deploy") if isinstance(doc, dict) else None
    recipes = sorted({t["recipe"] for t in (deploy.values() if isinstance(deploy, dict) else [])
                      if isinstance(t, dict) and isinstance(t.get("recipe"), str)
                      and _doctor.RECIPE_NAME.fullmatch(t["recipe"])})
    for recipe in recipes:
        parts = [".factory", "recipes", recipe, "recipe.yaml"]
        for i in range(1, len(parts) + 1):
            rel = "/".join(parts[:i])
            p = subprocess.run(["git", "--literal-pathspecs", "ls-tree", "-z", commit, "--", rel], cwd=root,
                               stdin=subprocess.DEVNULL, stdout=subprocess.PIPE, stderr=subprocess.DEVNULL, timeout=60)
            if p.returncode != 0:
                raise GateUnknown("git cannot read the tree of %s" % commit[:12])
            entry = p.stdout.split(b"\0")[0].decode("utf-8", "replace")
            meta, _, name = entry.partition("\t")
            if name != rel:
                break                                       # not in that commit: the doctor cannot tell
            mode, kind, sha = (meta.split(" ") + ["", "", ""])[:3]
            dest = os.path.join(folder, *parts[:i])
            if mode == "120000":
                # Recipes share the path's first parts: a link one recipe already wrote is never written again, and
                # nothing below it is touched (makedirs of the folders above it only, which are real folders here).
                if not os.path.lexists(dest):
                    os.makedirs(os.path.dirname(dest), exist_ok=True)
                    os.symlink("factory-gate-link-not-followed", dest)
                break
            if i < len(parts):
                if kind != "tree":
                    break
                continue
            if kind == "blob" and mode in ("100644", "100755"):
                b = subprocess.run(["git", "cat-file", "blob", sha], cwd=root, stdin=subprocess.DEVNULL,
                                   stdout=subprocess.PIPE, stderr=subprocess.DEVNULL, timeout=60)
                if b.returncode != 0:
                    raise GateUnknown("git cannot read a recipe manifest of %s" % commit[:12])
                os.makedirs(os.path.dirname(dest), exist_ok=True)
                with open(dest, "wb") as f:
                    f.write(b.stdout)


def gate_packs(root, commit, text, folder):
    """Makes in `folder` the folder .factory/packs/<pack>/ of each pack the factory.yaml in `text` lists, when that
    commit's tree holds it as a real folder, so factory-doctor's "the listed pack is installed" check (pack_shipped,
    which looks only for the folder) judges the commit and not the temporary folder. Read from git's objects, never
    from a working tree. Each part of the path is looked up in that commit's tree: a part that is a link there, a
    missing part, or a part that is not a folder makes nothing (the doctor then says the pack is not installed). The
    folder made is empty: the doctor's checks of factory.yaml read nothing inside it. A factory.yaml the reader refuses
    makes nothing: the doctor fails it anyway. GateUnknown when git cannot read the tree."""
    try:
        doc = _doctor.Reader(text.decode("utf-8")).parse()
    except (UnicodeDecodeError, _doctor.Refused):
        return
    packs = doc.get("packs") if isinstance(doc, dict) else None
    if not isinstance(packs, list):
        return
    for pack in sorted({p for p in packs if isinstance(p, str) and _doctor.SLUG.fullmatch(p)}):
        parts = [".factory", "packs", pack]
        for i in range(1, len(parts) + 1):
            rel = "/".join(parts[:i])
            p = subprocess.run(["git", "--literal-pathspecs", "ls-tree", "-z", commit, "--", rel], cwd=root,
                               stdin=subprocess.DEVNULL, stdout=subprocess.PIPE, stderr=subprocess.DEVNULL, timeout=60)
            if p.returncode != 0:
                raise GateUnknown("git cannot read the tree of %s" % commit[:12])
            entry = p.stdout.split(b"\0")[0].decode("utf-8", "replace")
            meta, _, name = entry.partition("\t")
            if name != rel:
                break                                       # not in that commit: the doctor says not installed
            mode, kind = (meta.split(" ") + ["", ""])[:2]
            if mode == "120000" or kind != "tree":
                break                                       # a link or a file: never followed, never made
            if i == len(parts):
                os.makedirs(os.path.join(folder, *parts), exist_ok=True)


def gate_config(root, commit):
    """factory.yaml as it is at `commit`, with its deploy targets' recipe manifests (gate_manifests) and its listed
    packs' folders (gate_packs) from the same commit, after factory-doctor's check of the whole file (verify_config's rule: a file it fails is never
    used): verify, each check's run, when, gate and heavy (with the core's entry defaults), ci.nightly
    and ci.skip_paths, ci.external as the file has it (the empty list when it has none), the packs it lists and its
    screens globs."""
    p = subprocess.run(["git", "cat-file", "blob", "%s:factory.yaml" % commit], cwd=root, stdin=subprocess.DEVNULL,
                       stdout=subprocess.PIPE, stderr=subprocess.DEVNULL, timeout=60)
    if p.returncode != 0:
        raise GateUnknown("%s has no factory.yaml" % commit[:12])
    defaults = core_defaults()
    folder = _private_temp()
    try:
        with open(os.path.join(folder, "factory.yaml"), "wb") as f:
            f.write(p.stdout)
        gate_manifests(root, commit, p.stdout, folder)
        gate_packs(root, commit, p.stdout, folder)
        del _doctor.OUT[:]
        doc = _doctor.check_factory_yaml(folder, defaults)
        failed = any(ln.startswith("R\tfactory.yaml\tfail\t") for ln in _doctor.OUT)
        del _doctor.OUT[:]
    finally:
        shutil.rmtree(folder, ignore_errors=True)
    if not isinstance(doc, dict) or failed:
        raise GateUnknown("the factory.yaml of %s does not pass factory doctor's check (run factory doctor on that "
                          "commit)" % commit[:12])
    commands = doc["commands"]
    entry = (defaults.get("entry_defaults") or {}).get("commands.checks.<name>") or {}
    checks = {}
    for name, c in (commands.get("checks") or {}).items():
        full = dict(entry, **c)
        checks[name] = {"run": full["run"], "when": full.get("when"), "gate": full.get("gate") is not False,
                        "heavy": full.get("heavy") is True}
    ci = doc.get("ci") if isinstance(doc.get("ci"), dict) else {}
    return {"verify": commands["verify"], "checks": checks, "nightly": list(ci.get("nightly") or []),
            "skip_paths": list(ci.get("skip_paths") or []), "external": ci.get("external", []),
            "packs": [x for x in (doc.get("packs") or []) if isinstance(x, str)],
            "screens": [x for x in (doc.get("screens") or []) if isinstance(x, str)]}


def gate_ancestor(root, older, newer):
    """True when `older` is an ancestor of (or is) `newer`, False when not; GateUnknown when git cannot tell."""
    try:
        code = subprocess.run(["git", "merge-base", "--is-ancestor", older, newer], cwd=root, stdin=subprocess.DEVNULL,
                              stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, timeout=60).returncode
    except (OSError, subprocess.SubprocessError):
        code = -1
    if code not in (0, 1):
        raise GateUnknown("git cannot tell whether %s is an ancestor of %s" % (older[:12], newer[:12]))
    return code == 0


def gate_acceptance(body):
    """([(ticked, text)], None) from the description's one "Acceptance criteria" list, or (None, why not)."""
    text = re.sub(r"<!--.*?-->", "", body or "", flags=re.DOTALL)
    sections, current, fence, after_blank = [], None, None, True
    hides = "so it may belong to an item and hide the criteria after it"
    for ln in re.split(r"\r\n|\r|\n", text):
        m = GATE_FENCE.match(ln)
        lead = len(ln) - len(ln.lstrip(" "))
        if fence:
            marker, indented, listed = fence
            if m and m.group(1)[0] == marker[0] and len(m.group(1)) >= len(marker) and not ln.strip()[len(m.group(1)):]:
                fence, after_blank = None, False
                continue
            if not (indented and ln.strip() and not ln[:1].isspace()):
                continue
            fence = None                   # an indented fence sits in a list item, which a line at column 0 ends
        if m:
            if current is not None and lead:
                return None, "a code fence in the \"Acceptance criteria\" list is indented, %s" % hides
            fence = (m.group(1), lead > 0, current is not None)
            continue
        if GATE_AC_HEADING.fullmatch(ln):
            if lead:
                return None, ("the \"Acceptance criteria\" heading is indented, so it may belong to a list item rather "
                              "than start the list")
            current = []
            sections.append(current)
        elif current is not None and GATE_HEADING.match(ln):
            if lead:
                return None, "a heading in the \"Acceptance criteria\" list is indented, %s: %s" % (
                    hides, _quote(ln.strip()))
            if ln.startswith("**") and not after_blank:
                return None, ("a bold line right after a line of the \"Acceptance criteria\" list continues that line "
                              "in Markdown, so it does not end the list: put a blank line before it, or use a heading")
            current = None                 # a heading at column 0 ends the list
        elif current is not None:
            current.append(ln)
        after_blank = not ln.strip()
    if fence and fence[2]:
        return None, ("a code fence in the \"Acceptance criteria\" list is never closed, so it hides the rest of the "
                      "list")
    if not sections:
        return None, "the description has no \"Acceptance criteria\" list (the pull request template's heading)"
    if len(sections) > 1:
        return None, "the description has several \"Acceptance criteria\" lists"
    items = []
    for ln in sections[0]:
        flat = ln.expandtabs(4).rstrip()
        line = flat.lstrip(" ")
        indent = len(flat) - len(line)
        if not line:
            continue
        if GATE_BOXED.match(line):         # a task box: a criterion, nested or not
            m = GATE_TASK.fullmatch(line)
            if not m:
                return None, "a task of the \"Acceptance criteria\" list is not \"- [ ] ...\" or \"- [x] ...\": %s" % \
                    _quote(line)
            items.append((m.group(1) != " ", m.group(2).strip()))
        elif indent == 0 or (indent < 2 and GATE_ITEM.match(line)):
            return None, "a line of the \"Acceptance criteria\" list is not \"- [ ] ...\" or \"- [x] ...\": %s" % \
                _quote(line)
        # anything else is indented under the item above: its explanation
    if not items:
        return None, "the \"Acceptance criteria\" list has no item"
    return items, None


def gate_planned_ref(text, loose):
    """(N, None) when a criterion's text names exactly one issue, #N, as rule 5 reads a planned exit ticket (the comment
    above GATE_OTHER_REF); (None, why not) otherwise. Every occurrence counts on its own, never a set of numbers."""
    seen = loose(html.unescape(text))
    if GATE_OTHER_REF.search(text) or GATE_OTHER_REF.search(seen):
        return None, "it holds a link, a square bracket, a URL or an issue reference in another form than #N"
    if any(unicodedata.category(ch) == "Cf" for ch in text):
        return None, "it holds an invisible character"
    if html.unescape(text) != text:
        return None, "it holds an HTML entity"
    if gate_contract_html(text):
        return None, "it holds raw HTML"
    bare = GATE_CONTRACT_CODE.sub("", text)
    if "`" in bare:
        return None, "it holds an unpaired backtick"
    counts = (text.count("#"), seen.count("#"), bare.count("#"))
    if counts != (1, 1, 1):
        return None, ("it holds no #" if max(counts) == 0 else "its # is in inline code" if counts[:2] == (1, 1) else
                      "it holds more than one #, counting inline code and look-alike characters")
    views = [GATE_ISSUE_REF.findall(v) for v in (text, bare, seen)]
    if len(views[0]) != 1 or any(v != views[0] for v in views):
        return None, "its # does not start one #N that reads the same as a person reads it"
    return int(views[0][0]), None


def gate_contract_views(text, loose):
    """The normal forms of `text` that rule 4 looks for the words in, with GATE_CONTRACT_WORDS (the comment above
    GATE_CONTRACT_HEADING says which), or None when its HTML entities still decode after GATE_CONTRACT_DEPTH rounds."""
    plain = decoded = loose(text)
    for _ in range(GATE_CONTRACT_DEPTH):
        again = loose(html.unescape(decoded))
        if again == decoded:
            break
        decoded = again
    else:
        return None
    views = []
    for v in (plain, decoded):
        bare = GATE_CONTRACT_COMMENT.sub("", v)
        views += [v, GATE_CONTRACT_TAG.sub("", v), bare, GATE_CONTRACT_LINK.sub("", GATE_CONTRACT_TAG.sub("", bare))]
    views = [GATE_CONTRACT_DROP.sub("", v).casefold() for v in views]
    fold = {}
    for ch in set("".join(views)):
        m = GATE_CONTRACT_LETTER.search(unicodedata.name(ch, "")) if ord(ch) > 127 and ch.isalpha() else None
        if m:
            fold[ord(ch)] = m.group(1).lower()
    return [GATE_CONTRACT_SEP.sub(" ", v.translate(fold)) for v in views]


def gate_contract_html(text):
    """Whether `text` (one line, or part of one) holds anything HTML may read as markup, its entities decoded: a tag,
    a comment, a declaration or an instruction, but not an autolink. Entities that still decode after
    GATE_CONTRACT_DEPTH rounds count as markup."""
    for _ in range(GATE_CONTRACT_DEPTH):
        again = html.unescape(text)
        if again == text:
            return bool(GATE_CONTRACT_HTML.search(GATE_CONTRACT_AUTOLINK.sub("", text)))
        text = again
    return True


def gate_contract_markup(lines):
    """(index, what) of the first raw HTML in `lines`, the raw lines before the heading from the first that held raw
    HTML or an unpaired backtick, that the heading after them may sit in; None when there is none. Only an HTML
    comment closed by `-->` before the heading, with no `--!>` in it (a browser ends a comment there, and CommonMark
    does not), that opens at column 0 or closes on its own line (an inline one cannot run across blocks), is left out,
    and so are code spans (GATE_CONTRACT_CODE) on a line no comment opens or closes on, up to the first unpaired or
    escaped backtick, from where a span may run across lines; everything else that gate_contract_html reads as markup
    counts. A comment that opens mid-line counts as a marker that may sit in inline code when an unpaired or escaped
    backtick comes before its opener or its closer on its line, or on a line before it."""
    text = "\n".join(lines)
    at, code = 0, True                                  # code: no unpaired or escaped backtick yet
    while True:
        start = text.find("<!--", at)
        parts = (text[at:] if start < 0 else text[at:start]).split("\n")
        for k, part in enumerate(parts):
            bare = GATE_CONTRACT_CODE.sub("", part)
            if "`" in bare or "\\`" in part:
                code = False
            whole = (k or not at) and (k < len(parts) - 1 or start < 0)   # a line with no comment on it
            if gate_contract_html(bare if code and whole else part):
                return text.count("\n", 0, at) + k, "raw HTML"
        if start < 0:
            return None
        end = text.find("-->", start + 2)               # from the opener's dashes: `<!-->` and `<!--->` are closed
        inline = start and text[start - 1] != "\n"      # mid-line: an inline comment, not an HTML block
        if end < 0 or "--!>" in text[start:end + 3] or (inline and "\n" in text[start:end]):
            return text.count("\n", 0, start), "an HTML comment the gate cannot prove closed"
        head = text[max(at, text.rfind("\n", 0, start) + 1):end]   # its line, from the last comment, to the closer
        if inline and (not code or "`" in GATE_CONTRACT_CODE.sub("", head) or "\\`" in head):
            return text.count("\n", 0, start), "an HTML comment marker that may sit in inline code"
        at = end + 3


def gate_contract(body, loose):
    """(kind, detail) of an issue's acceptance contract for rule 4, read as the strict subset the comment above
    GATE_CONTRACT_HEADING sets out: ("absent", None) when the words are nowhere in its body, in any of
    gate_contract_views; ("none", reason) or ("contract", None) when they appear exactly once, on the one heading the
    gate reads, and its section is one line `none (<reason>)` or anything else; ("unreadable", why) in every other
    case, and for an empty section."""
    def words(text):
        views = gate_contract_views(text, loose)
        return views is None or any(GATE_CONTRACT_WORDS.search(v) for v in views)

    def where(*chunks):
        hits = [first + i + 1 for first, chunk in chunks for i, ln in enumerate(chunk) if words(ln)]
        if not hits:
            return "split across lines"
        return "line%s %s" % ("s" if len(hits) > 1 else "", ", ".join(str(x) for x in hits[:5]) +
                              (", ..." if len(hits) > 5 else ""))

    cannot = "its acceptance contract cannot be read: "
    views = gate_contract_views(body, loose)
    if views is None:
        return "unreadable", cannot + ("its body nests HTML entities more than %d deep, so the words cannot be looked "
                                       "for" % GATE_CONTRACT_DEPTH)
    if not any(GATE_CONTRACT_WORDS.search(v) for v in views):
        return "absent", None
    lines = GATE_CONTRACT_LINE.split(body)
    heads, fence, doubt, literal = [], None, None, None
    for i, ln in enumerate(lines):
        if fence:                                       # inside a fence that opened at column 0: its closer
            m = GATE_FENCE.match(ln)
            if m and m.group(1)[0] == fence[0] and len(m.group(1)) >= len(fence) and not ln[m.end():].strip(" \t"):
                fence = None
            continue
        if GATE_CONTRACT_HEADING.fullmatch(ln):
            heads.append((i, doubt, literal))
            continue
        if doubt is None and literal is None:
            m = GATE_CONTRACT_OPEN.fullmatch(ln)
            if m and not (m.group(1)[0] == "`" and "`" in m.group(2)):
                fence = m.group(1)
                continue
        if doubt is None and GATE_CONTRACT_FENCY.match(ln):
            doubt = i                                   # from here on, which line is code cannot be told
        if literal is None:
            bare = GATE_CONTRACT_CODE.sub("", ln)
            if "`" in bare or "\\`" in ln or gate_contract_html(bare):
                literal = i                             # from here on, nothing is code to the HTML check
    if len(heads) > 1:
        return "unreadable", cannot + ("it has %d lines that are exactly \"## Acceptance contract\", so which section "
                                       "the validator read cannot be told: keep one" % len(heads))
    if not heads:
        return "unreadable", cannot + ("the words \"Acceptance contract\" appear (%s), but not as the one heading the "
                                       "gate reads, a line that is exactly \"## Acceptance contract\": write the "
                                       "heading in that form, once, and the words nowhere else" % where((0, lines)))
    h, doubt, literal = heads[0]
    if words("\n".join(lines[:h])) or words("\n".join(lines[h + 1:])):
        return "unreadable", cannot + ("the words \"Acceptance contract\" appear again (%s), outside its heading on "
                                       "line %d, so a section could hide there: keep the words on the heading only" %
                                       (where((0, lines[:h]), (h + 1, lines[h + 1:])), h + 1))
    if doubt is not None:
        return "unreadable", cannot + ("its heading on line %d comes after a line that may open or close a code fence "
                                       "or a math block (line %d), where the gate cannot tell code from text, so the "
                                       "heading may sit in code: put the heading first, or open fences at column 0 "
                                       "before any raw HTML or unpaired backtick" % (h + 1, doubt + 1))
    bad = gate_contract_markup(lines[literal:h]) if literal is not None else None
    if bad:
        return "unreadable", cannot + ("its heading on line %d comes after %s (line %d), so an HTML block or element "
                                       "may hide it: put the heading before it, or remove it (before the heading, "
                                       "only an HTML comment closed with --> may stand)" %
                                       (h + 1, bad[1], literal + bad[0] + 1))
    section = []
    for ln in lines[h + 1:]:
        if GATE_CONTRACT_END.match(ln):
            break
        section.append(ln.strip())
    text = [ln for ln in section if ln]
    if not text:
        return "unreadable", cannot + ("its section is empty: write its assertions, or none (<reason>) when nothing is "
                                       "observable from outside")
    m = GATE_CONTRACT_NONE.fullmatch(text[0]) if len(text) == 1 else None
    if m and m.group(1).strip() and "<" not in text[0] and "\n" not in loose(text[0]):
        return "none", m.group(1).strip()
    return "contract", None


def gate_validation(fields, head):
    """What keeps validation fields (a strict record's, or a loose marker's) from passing rule 4 on `head`, each
    naming its field; [] when they pass: for exactly this head, verdict=pass, the counts ASCII digits that add up,
    failed=0, unchecked=0, passed=contract of at least 1, holdouts pass or none. A missing field fails."""
    rc, why = _checker[0], []

    def show(key):
        v = fields.get(key)
        return "(missing)" if v is None else rc.escape(v if len(v) <= 40 else v[:40] + "...")
    if fields.get("head") != head:
        why.append("head=%s is not this head %s: a validation does not carry over, not even clean merges of the default "
                   "branch, so validate this head" % (show("head"), head))
    if fields.get("verdict") != "pass":
        why.append("verdict=%s, not pass" % show("verdict"))
    counts = {k: fields.get(k) or "" for k in GATE_VALIDATION_COUNTS}
    bad = [k for k, v in counts.items() if not rc.COUNT.fullmatch(v)]
    for k in bad:
        why.append("%s=%s is not a count" % (k, show(k)))
    if not bad:
        n = {k: int(v) for k, v in counts.items()}
        if n["failed"]:
            why.append("failed=%d: an assertion failed" % n["failed"])
        if n["unchecked"]:
            why.append("unchecked=%d: an assertion was not checked" % n["unchecked"])
        if n["contract"] < 1:
            why.append("contract=%d: no assertion was checked" % n["contract"])
        if n["passed"] != n["contract"]:
            why.append("passed=%d is not contract=%d" % (n["passed"], n["contract"]))
        if n["passed"] + n["failed"] + n["unchecked"] != n["contract"]:
            why.append("passed, failed and unchecked do not add up to contract=%d" % n["contract"])
    if fields.get("holdouts") not in ("pass", "none"):
        why.append("holdouts=%s, not pass or none" % show("holdouts"))
    return why


def gate_step(name, cfg):
    """The step factory verify runs for check `name` (verify_steps' shape: its label and exact command), or None when
    `name` is not a check of `cfg`."""
    if name == "verify":
        return {"kind": "test", "label": "verify", "cmd": cfg["verify"], "heavy": False}
    if name in cfg["checks"]:
        c = cfg["checks"][name]
        return {"kind": "test", "label": "check %s%s" % (name, ", heavy" if c["heavy"] else ""), "cmd": c["run"],
                "heavy": c["heavy"]}
    return None


def gate_covers(body, name, cfg):
    """(True, None) when the evidence comment `body` holds factory verify's entry (evidence_line) for check `name`:
    its exact command and label, saying passed with 0 failed, and every other entry for that label is such an entry
    too; else (False, why)."""
    shown = _checker[0].escape(name)
    step = gate_step(name, cfg)
    if step is None:
        return False, "%s is not a check of the head's factory.yaml, so no evidence can name its command" % shown
    return gate_entries(body, shown, step["label"], [step["cmd"]])


def gate_entries(body, shown, label, cmds):
    """(True, None) when `body` holds, for every command of `cmds`, factory verify's entry shape (evidence_line) for
    that exact command with `label`, saying passed with 0 failed, and every entry for `label` is such an entry for one
    of them; else (False, why). `shown` names what is covered in the reasons."""
    rc = _checker[0]
    counted = re.compile(r"passed, ([0-9]+) passed, ([0-9]+) skipped, ([0-9]+) failed \(%s\):?\Z" % re.escape(label))
    lines, found = rc.LINE_BREAK.split(body or ""), set()
    for i, ln in enumerate(lines):
        if not ln.startswith("- ") or not ln.endswith(("(%s)" % label, "(%s):" % label)):
            continue
        m = counted.search(ln)
        counts = tuple(int(x) for x in m.groups()) if m else None
        hit = None
        for cmd in cmds:
            want = evidence_line({"kind": "test", "label": label, "cmd": cmd}, counts).split("\n")
            if lines[i:i + len(want)] == want:
                hit = cmd
                break
        if hit is None:
            return False, "%s: an entry for it is not factory verify's entry for its exact command" % shown
        if counts and counts[2]:
            return False, "%s: its entry reports %d failed" % (shown, counts[2])
        found.add(hit)
    left = [c for c in cmds if c not in found]
    if len(cmds) == 1 and left:
        return False, "%s: no entry with its exact command, as factory verify writes it" % shown
    if left:
        return False, "%s: no entry, as factory verify writes it with the label (%s), for its command %s" % (
            shown, rc.escape(label), _quote(rc.escape(left[0]), 80))
    return True, None


def gate_external(*cfgs):
    """[(workflow, job)]: every job listed in ci.external of each gate_config given (None is skipped), in order, once."""
    out = []
    for cfg in cfgs:
        for e in (cfg or {}).get("external") or []:
            out += [(e["workflow"], j) for j in e["jobs"] if (e["workflow"], j) not in out]
    return out


def gate_covered_by(cfg, base, workflow, job):
    """The checks whose evidence covers listed job `job` of `workflow` when GitHub refused it (merge-gate.md rule 2,
    covered_by), by name, in order, once: those the head's factory.yaml (`cfg`) and the default branch's (`base`) give
    it with covered_by. None when `base` cannot be used, or when either file does not list the job, or lists it in an
    entry without covered_by: so a pull request that adds covered_by, or a job to an entry that has it, is never
    covered by it (it changes the list, and is gated by hand), and one that changes the names is held to both lists."""
    if base is None:
        return None
    names = []
    for c in (cfg, base):
        entries = [e for e in c.get("external") or [] if e["workflow"] == workflow and job in e["jobs"]]
        if not entries or not all(e.get("covered_by") for e in entries):
            return None
        for e in entries:
            names += [x for x in e["covered_by"] if x not in names]
    return names


def gate_required(cfg, base, files):
    """The commands.checks entries rule 2 requires for `files` (merge-gate.md › Which checks), by name, in order:
    those the head's factory.yaml (`cfg`) selects, then those the default branch's (`base`; None when it cannot be
    used, and rule 1 then cannot tell) selects that the head's does not. So a pull request that takes an entry out,
    narrows its `when` or sets its `gate: false` is still held to it, as rule 2 holds it to ci.external's entries."""
    names = [name for name, _ in needed_checks(cfg["checks"], files)]
    if base is not None:
        names += [name for name, _ in needed_checks(base["checks"], files) if name not in names]
    return names


def gate_job_of(name, job):
    """Whether a check or a job named `name` is listed job `job`: the job itself, or a variant of a matrix job."""
    return name == job or name.startswith(job + " (")


def external_own_if(found, job, jobs):
    """(True, "") when listed job `job`, skipped in a run on the default branch, was skipped by its own if: alone; (False,
    why) when it cannot be so (merge-gate.md rule 1: such a skip is red); (None, why) when that cannot be told. `found`
    is external_file's answer for the workflow at the run's head, `jobs` the run's jobs (run_jobs). Its own if: alone
    means: the job (name:, else id, is `job`) has an if: of its own, and every job it needs, directly or through
    another, ran in that run with success, so no failed, cancelled or skipped need can have skipped it (Actions skips
    a job whose need did not succeed unless its if: says otherwise, and then its own if: decided after all)."""
    rc = _checker[0]
    path, doc = found
    if path is None:
        return None, doc
    defs = doc.get("jobs")
    if not isinstance(defs, dict) or not all(isinstance(j, dict) for j in defs.values()):
        return None, "%s has no map of jobs" % path
    named = [k for k, j in defs.items() if j.get("name", k) == job]
    if len(named) != 1:
        if not named and any(isinstance(j.get("name"), str) and "${{" in j["name"] for j in defs.values()):
            return None, "%s names a job with an expression, which may be %s" % (path, rc.escape(job))
        return False, "%s %s" % (path, "has no job %s" % rc.escape(job) if not named else
                                 "has several jobs named %s" % rc.escape(job))
    if "if" not in defs[named[0]]:
        return False, "the job %s of %s has no if: of its own" % (rc.escape(job), path)
    todo, done = [named[0]], set()
    while todo:
        needs = defs[todo.pop()].get("needs", [])
        needs = [needs] if isinstance(needs, str) else needs
        if not isinstance(needs, list) or not all(isinstance(x, str) for x in needs):
            return None, "a needs: in %s is not a job id or a list of them" % path
        for k in needs:
            if k in done:
                continue
            done.add(k)
            if k not in defs:
                return None, "%s has no job %s, which the job %s needs" % (path, rc.escape(k), rc.escape(job))
            name = defs[k].get("name", k)
            if not isinstance(name, str) or "${{" in name:
                return None, "the name of the job %s of %s, which %s needs, is not plain text" % (
                    rc.escape(k), path, rc.escape(job))
            ran = [x for x in jobs if gate_job_of(x["name"], name)]
            if not ran:
                return False, "it needs %s, which is not in that run" % rc.escape(name)
            for x in ran:
                if x["conclusion"] != "success":
                    return False, "it needs %s, which is %s" % (rc.escape(x["name"]),
                                                               rc.escape(x["conclusion"] or "unknown"))
            todo.append(k)
    return True, ""


def external_refused_needs(found, job, jobs, read_refusal):
    """(True, why) when listed job `job`, skipped in a run on the default branch, was skipped only because GitHub
    refused jobs it needs (merge-gate.md rule 1: not run, not red); (False, why) when it cannot be so (red); (None, why)
    when that cannot be told. `found` and `jobs` are as for external_own_if; `read_refusal` gives job_refused's answer
    for a job of `jobs` (None when it cannot be read). Only because GitHub refused them means: of every job it needs,
    directly or through another, each one that did not succeed in that run was refused by GitHub, or was skipped while
    a job it needs did not succeed (so that skip qualifies by the same rule, recursively), and at least one was
    refused. A need that ran and failed, was cancelled, timed out, is missing from the run, or was skipped though every
    job it needs succeeded (its own if:) keeps the skip red. A refusal that cannot be read, or a needs: chain the file
    does not resolve (a job it does not define, a name that is an expression, a cycle), cannot be told. Every branch of
    the chain is read whatever the order, and a red one wins over one that cannot be told."""
    rc = _checker[0]
    path, doc = found
    if path is None:
        return None, doc
    defs = doc.get("jobs")
    if not isinstance(defs, dict) or not all(isinstance(j, dict) for j in defs.values()):
        return None, "%s has no map of jobs" % path
    named = [k for k, j in defs.items() if j.get("name", k) == job]
    if len(named) != 1:
        if not named and any(isinstance(j.get("name"), str) and "${{" in j["name"] for j in defs.values()):
            return None, "%s names a job with an expression, which may be %s" % (path, rc.escape(job))
        return False, "%s %s" % (path, "has no job %s" % rc.escape(job) if not named else
                                 "has several jobs named %s" % rc.escape(job))
    start = named[0]
    reds, unsure, gone, judged, skipped = [], [], [], set(), {start: rc.escape(job)}

    def expand(k):
        """Judge the jobs `k` needs directly, once each, and give their ids to walk next."""
        needs = defs[k].get("needs", [])
        needs = [needs] if isinstance(needs, str) else needs
        if not isinstance(needs, list) or not all(isinstance(x, str) for x in needs):
            unsure.append("a needs: in %s is not a job id or a list of them" % path)
            return []
        out, failed_need, blind = [], False, False
        for n in needs:
            if n not in defs:
                unsure.append("%s has no job %s, which the job %s needs" % (path, rc.escape(n), rc.escape(job)))
                blind = True
                continue
            name = defs[n].get("name", n)
            if not isinstance(name, str) or "${{" in name:
                unsure.append("the name of the job %s of %s, which %s needs, is not plain text" % (
                    rc.escape(n), path, rc.escape(job)))
                blind = True
                continue
            ran = [x for x in jobs if gate_job_of(x["name"], name)]
            if not ran:
                reds.append("it needs %s, which is not in that run" % rc.escape(name))
                continue
            for x in ran:
                if x["conclusion"] == "success":
                    continue
                failed_need = True
                if n in judged:
                    continue
                if x["conclusion"] == "failure":
                    ok, why = read_refusal(x)
                    if ok:
                        gone.append(rc.escape(x["name"]))
                    elif ok is None:
                        unsure.append("whether GitHub refused %s cannot be read (%s)" % (rc.escape(x["name"]), why))
                    else:
                        reds.append("it needs %s, which failed and was not refused by GitHub (%s)" % (
                            rc.escape(x["name"]), why))
                elif x["conclusion"] == "skipped":
                    skipped.setdefault(n, rc.escape(x["name"]))
                else:
                    reds.append("it needs %s, which is %s" % (rc.escape(x["name"]),
                                                             rc.escape(x["conclusion"] or "unknown")))
            judged.add(n)
            out.append(n)
        if k in skipped and not failed_need and not blind:
            reds.append("every job it needs succeeded" if k == start else
                        "it needs %s, which was skipped though every job that one needs succeeded" % skipped[k])
        return out

    # Depth first, without recursion: `state` is 1 for a job on the current path, 2 for one whose needs are all walked,
    # so meeting a job on the path is a cycle (Actions refuses such a file: it cannot be what ran), never a pass.
    state, stack = {start: 1}, [(start, iter(expand(start)))]
    while stack:
        k, rest = stack[-1]
        n = next(rest, None)
        if n is None:
            state[k] = 2
            stack.pop()
        elif state.get(n) == 1:
            unsure.append("the needs: of %s form a cycle through the job %s" % (path, rc.escape(n)))
        elif n not in state:
            state[n] = 1
            stack.append((n, iter(expand(n))))
    if reds:
        return False, reds[0]
    if unsure:
        return None, "; ".join(dict.fromkeys(unsure))
    if not gone:
        return False, "no job it needs was refused by GitHub"
    return True, "GitHub refused %s" % ", ".join(dict.fromkeys(gone))


def gate_workflow(root, commit, workflow):
    """(path, the parsed file) of the workflow named `workflow` at `commit`: the file directly in GATE_WORKFLOWS whose
    name: (its path when it has none, as Actions shows it) is `workflow`, or None when no file there is named so.
    GateUnknown when a file there cannot be read with factory doctor's YAML reader, or two are named so."""
    shown = _checker[0].escape(workflow)
    raw = git(root, "ls-tree", "-z", "--name-only", commit, GATE_WORKFLOWS + "/", raw=True,
              what="the workflows of %s cannot be listed" % commit[:12])
    found = []
    for p in (os.fsdecode(x) for x in raw.split(b"\0") if x):
        if not p.endswith((".yml", ".yaml")):
            continue
        blob = git(root, "cat-file", "blob", "%s:%s" % (commit, p), raw=True,
                   what="%s at %s cannot be read" % (p, commit[:12]))
        try:
            doc = _doctor.Reader(blob.decode("utf-8")).parse()
        except (UnicodeDecodeError, _doctor.Refused) as e:
            raise GateUnknown("%s at %s cannot be read with factory doctor's YAML reader (%s), so whether it is the "
                              "workflow %s cannot be told" % (p, commit[:12], e, shown))
        if not isinstance(doc, dict):
            raise GateUnknown("%s at %s is not a workflow (not a map)" % (p, commit[:12]))
        name = doc.get("name", p)
        if not isinstance(name, str):
            raise GateUnknown("the name: of %s at %s is not text" % (p, commit[:12]))
        if name == workflow:
            found.append((p, doc))
    if len(found) > 1:
        raise GateUnknown("%s at %s are each named %s, so which one ran cannot be told" % (
            " and ".join(p for p, _ in found), commit[:12], shown))
    return found[0] if found else None


def gate_job_commands(path, doc, job, shells=False):
    """(the commands listed job `job` runs: each step's `run:`, one per step, in order, or None, why). The job is the
    one whose name: (its id when it has none) is `job`. Local evidence stands for a job only when every step is
    reproduced exactly (a strict subset; anything else is None, with the reason):
      - no env: at the workflow, the job or a step (nothing the commands alone do not carry), no container: or
        services:, and runs-on: a label or list of labels with no expression and no Windows runner, so the default
        shell is the one Linux and macOS runners use;
      - defaults.run (the workflow's, then the job's) sets at most shell:, sh or bash;
      - each step is a `run:` with only name:, id: and shell: (sh or bash) beside it, and a command with no expression;
      - the one exemption is a leading prefix of the job: zero or more steps, before its first `run:` step, that are
        exactly actions/checkout pinned to a full commit SHA (40 lowercase hex digits), with only name: and id: beside
        it. The evidence already runs in a checked-out tree of the head, so such a step adds nothing to reproduce. A
        checkout anywhere after the first `run:` step leaves the whole job uncovered: Actions' checkout cleans the tree
        there (git clean, git reset), which the evidence, running every step in one tree, would not do, so it would
        pass what Actions fails. Any other action (a local one included) runs code the evidence never runs.
    No step is merged with another: the same command in two steps is two commands, each with its own shell. None too
    for no such job, a reusable workflow, or a job with no `run:` step. GateUnknown when a job's name is an expression,
    which may name it. With `shells`, each command comes as (command, shell): the step's shell:, else the job's
    defaults, else the workflow's, else None (Actions' default), which is how factory verify runs it (ext_argv)."""
    rc = _checker[0]
    shown = "the job %s of %s" % (rc.escape(job), path)
    jobs = doc.get("jobs")
    if not isinstance(jobs, dict) or not all(isinstance(j, dict) for j in jobs.values()):
        raise GateUnknown("%s has no map of jobs" % path)
    named = [k for k, j in jobs.items() if j.get("name", k) == job]
    if len(named) != 1:
        hidden = [k for k, j in jobs.items() if isinstance(j.get("name"), str) and "${{" in j["name"]]
        if not named and hidden:
            raise GateUnknown("%s: the name of the job %s is an expression, so whether it is %s cannot be told" % (
                path, rc.escape(hidden[0]), rc.escape(job)))
        return None, ("%s %s, so the list no longer matches the workflow: fix factory.yaml" %
                      (path, "has no job %s" % rc.escape(job) if not named else "has several jobs named %s" %
                       rc.escape(job)))
    j = jobs[named[0]]
    if "uses" in j:
        return None, "%s calls a reusable workflow, whose commands the gate does not read" % shown
    for where, level in ((doc, "the workflow"), (j, "the job")):
        if "env" in where:
            return None, "%s has env: at %s level, which its commands alone do not carry" % (shown, level)
    for key in ("container", "services"):
        if key in j:
            return None, "%s runs with %s:, which the commands alone do not carry" % (shown, key)
    labels = j.get("runs-on")
    labels = [labels] if isinstance(labels, str) else labels
    if not isinstance(labels, list) or not labels or not all(isinstance(x, str) for x in labels) or \
            any("${{" in x or "windows" in x.lower() for x in labels):
        return None, ("%s has a runs-on: that is not plain labels of a Linux or macOS runner, so its default shell "
                      "cannot be told" % shown)
    steps = j.get("steps")
    if not isinstance(steps, list) or not all(isinstance(x, dict) for x in steps):
        return None, "%s has no list of steps" % shown
    if not steps:
        return None, "%s has no steps, so it runs no command and must run in CI" % shown
    default = None
    for where in (doc, j):
        d = where.get("defaults", {})
        run = d.get("run", {}) if isinstance(d, dict) else None
        if not isinstance(run, dict) or set(run) - {"shell"} or run.get("shell", "bash") not in ("bash", "sh"):
            return None, ("%s runs its commands with defaults (a working directory, or a shell other than sh or "
                          "bash) that the commands alone do not carry" % shown)
        default = run.get("shell", default)
    cmds = []
    for x in steps:
        if "env" in x:
            return None, "%s has a step with env:, which its command alone does not carry" % shown
        if "run" in x and "uses" in x:
            return None, "%s has a step with both run: and uses:" % shown
        if "run" not in x:
            uses = x.get("uses")
            if not isinstance(uses, str):
                return None, "%s has a step with neither run: nor uses:" % shown
            if not GATE_CHECKOUT.fullmatch(uses):
                return None, ("%s has a step that uses %s, which the evidence does not run (only actions/checkout "
                              "pinned to a commit SHA, with nothing beside it, before the first run: step, is exempt)"
                              % (shown, _quote(rc.escape(uses), 80)))
            extra = sorted(set(x) - GATE_CHECKOUT_KEYS)
            if extra:
                return None, ("%s has a checkout step with %s:, which the exemption does not allow (only name: and id: "
                              "beside it)" % (shown, rc.escape(extra[0])))
            if cmds:
                return None, ("%s has a checkout step after its first run: step; in Actions it cleans the tree there, "
                              "which the evidence does not reproduce (the exemption holds only before the first run: "
                              "step)" % shown)
            continue        # the checkout exemption: a leading prefix of exact pinned checkouts (see above)
        cmd = x["run"].rstrip("\n") if isinstance(x["run"], str) else None
        if not cmd or not cmd.strip():
            return None, "%s has a step whose run is not a command" % shown
        if "${{" in cmd:
            return None, "%s has a command with an expression (${{ … }}), which does not run as written" % shown
        if "working-directory" in x or x.get("shell", "bash") not in ("bash", "sh"):
            return None, "%s has a command with its own working directory or shell" % shown
        extra = sorted(set(x) - GATE_RUN_KEYS)
        if extra:
            return None, "%s has a step with %s:, which the gate does not model" % (shown, rc.escape(extra[0]))
        cmds.append((cmd, x.get("shell", default)))
    if not cmds:
        return None, "%s runs no command (its steps only check out the tree), so it must run in CI" % shown
    return (cmds if shells else [c for c, _ in cmds]), None


def gate_job_entries(body, shown, label, cmds):
    """(True, None) when the entries of `body` with `label` are factory verify's entries (evidence_line) for exactly the
    commands `cmds`, one per step, in the steps' order, each passed with 0 failed; else (False, why). A job's evidence
    is whole or it is none: a missing, extra or reordered entry fails, so evidence for part of a job never counts."""
    rc = _checker[0]
    counted = re.compile(r"passed, ([0-9]+) passed, ([0-9]+) skipped, ([0-9]+) failed \(%s\):?\Z" % re.escape(label))
    lines, seq = rc.LINE_BREAK.split(body or ""), []
    for i, ln in enumerate(lines):
        if not ln.startswith("- ") or not ln.endswith(("(%s)" % label, "(%s):" % label)):
            continue
        m = counted.search(ln)
        counts = tuple(int(x) for x in m.groups()) if m else None
        hit = None
        for cmd in dict.fromkeys(cmds):
            want = evidence_line({"kind": "test", "label": label, "cmd": cmd}, counts).split("\n")
            if lines[i:i + len(want)] == want:
                hit = cmd
                break
        if hit is None:
            return False, ("%s: an entry for it is not factory verify's entry for the exact command of one of its "
                           "steps" % shown)
        if counts and counts[2]:
            return False, "%s: its entry reports %d failed" % (shown, counts[2])
        seq.append(hit)
    if seq == cmds:
        return True, None
    short_of = [c for c in dict.fromkeys(cmds) if seq.count(c) < cmds.count(c)]
    if short_of and len(cmds) == 1:
        return False, "%s: no entry with its exact command, as factory verify writes it" % shown
    if short_of:
        c = short_of[0]
        return False, "%s: no entry, as factory verify writes it with the label (%s), for its command %s%s" % (
            shown, rc.escape(label), _quote(rc.escape(c), 80),
            "" if cmds.count(c) == 1 else " (%d steps run it, so it needs %d entries, one per step)" % (
                cmds.count(c), cmds.count(c)))
    return False, ("%s: its entries are not one per step in the order of its steps (%d entries for %d steps)" %
                   (shown, len(seq), len(cmds)))


def review_clean(marker, heads):
    """Whether a review marker agrees with the review record in force (rule 3): a clean merge review of one of
    `heads` (the pull request's head, or the head the record reviewed)."""
    return (marker.get("head") in heads and marker.get("verdict") == "merge"
            and all(marker.get(k) == "0" for k in ("p0", "p1", "p2", "human")))


def screens_clean(marker, heads):
    """Whether a screens marker agrees with the screens record in force (rule 3, Rendered evidence): every screen of the
    standard capture set taken, for one of `heads` (the pull request's head, or the head the record captured)."""
    passed = marker.get("passed") or ""
    return (marker.get("head") in heads and marker.get("unchecked") == "0" and re.fullmatch(r"[0-9]+", passed)
            is not None and int(passed) > 0)


# Rule 3, Rendered evidence (merge-gate.md › 3): what makes a pull request a screen PR besides the `screens` globs, and
# the owner's waiver. Each is read on the release checker's loose() view of a text, one line at a time, by the grammar
# merge-gate.md › Rendered evidence › The screen-line grammar states, and only by it:
# 1. A line's prefix (screen_prefix): an indent, then any run of `>` quote marks, list marks (LIST_MARK: a bullet `-`
#    `*` `+` `•` `–` `—` `☐`, a number with `.` or `)`, `(n)`, one letter with `.` or `)`, or a roman numeral of any
#    length in i v x l c d m with `.` or `)`; each followed by a space, and `#` never is one) and task boxes, with
#    spaces, then optional emphasis, inline-code or inline-HTML markup around the words. The words
#    `ui unchecked:`, `design pass:`, `design: screen PR` and `ui-evidence waived:` (SCREEN_WORDS) count only right
#    after such a prefix, so a mention in prose does not.
# 2. A bare label (nothing but markup after the words) has as its items the lines after it, at its quote level, that are
#    indented deeper than the label (quote marks are part of the prefix, not indent); under a label that is no list
#    item, list items at its own indent are its items too. The first other line ends them: a heading, a quote at
#    another level, another screen line, any line at the label's indent or less that is no such item, or the end of
#    the text. Blank lines end them only when the next line that is not blank is no list item at the items' quote
#    level and at the indent of the items already read or deeper (a loose list goes on) (screen_items).
# 3. A value or item that says there is nothing (screen_nothing: none, n/a, not applicable, in markup, with a full
#    stop) counts for nothing. A bare label with no item counts once; with items, each other item counts once, and
#    items that all say nothing count nothing. `design: screen PR` counts whatever follows it.
# Such lines are written only on a screen PR (the ui checklist, the design pack's build.md and review.md), so they are
# read from anyone, anywhere on the pull request: they can only make the gate stricter. The waiver itself is read only
# strictly (ui_waiver). Every pattern below is a single match with no nested repetition, so a line is read in linear time.
_GAP = r"(?:[\s*_`~\\-]|<[^<>\n]{0,40}>|&#?[0-9a-z]{1,8};)*"          # spaces and markup between two words
_COLON = r"(?::|&#0*58;|&colon;)"
SCREEN_WORDS = {
    "ui unchecked": r"ui" + _GAP + r"unchecked" + _GAP + _COLON,
    "design pass": r"design" + _GAP + r"pass" + _GAP + _COLON,
    "design: screen PR": r"design" + _GAP + _COLON + _GAP + r"screen" + _GAP + r"pr(?![0-9a-z])",
    "ui-evidence waived": r"ui" + _GAP + r"evidence" + _GAP + r"waived?" + _GAP + _COLON,
}
SCREEN_WORD = re.compile(r"(?:%s)(?P<value>.*)$" % "|".join(
    "(?P<w%d>%s)" % (i, w) for i, w in enumerate(SCREEN_WORDS.values())), re.IGNORECASE)
LIST_MARK = re.compile(r"(?:[-*+•–—☐]|[0-9]{1,9}[.)]|\([0-9]{1,9}\)|[a-z][.)]|[ivxlcdm]+[.)])"
                       r"(?: +|$)", re.IGNORECASE)
TASK_BOX = re.compile(r"\[[ x]\](?: +|$)", re.IGNORECASE)
WORD_MARKUP = re.compile(r"(?:[*_~`]|<[^<>\n]{0,40}>)*")
HEADING = re.compile(r"#{1,6}(?: |$)")
SCREEN_MARKUP = re.compile(r"[\s*_`~>\\.]|<[^<>\n]{0,40}>|&#?[0-9a-z]{1,8};", re.IGNORECASE)
SCREEN_NOTHING = ("none", "n/a", "notapplicable")
ATX_LINE = re.compile(r"^ {0,3}(#{1,6})(?:[ \t]+(.*?))?(?:[ \t]+#+)?[ \t]*$")


def screen_prefix(line):
    """Rule 1's prefix of one line, as a dict: quotes (the number of `>` marks before the first other mark, the line's
    quote level), indent (the spaces before the first quote mark, or inside the last one: one space after a `>`
    belongs to the mark), listed (a list mark was read),
    blank (nothing after the quote marks), heading (an ATX heading follows), words (where the words may start, after a
    task box and markup) and text (the line, tabs as four spaces)."""
    s = line.expandtabs(4)
    n, i = len(s), 0
    while i < n and s[i] == " ":
        i += 1
    outer, quotes = i, 0
    while True:
        j = i
        while j < n and s[j] == " ":
            j += 1
        if j < n and s[j] == ">":
            quotes, i = quotes + 1, j + 1
            if i < n and s[i] == " ":
                i += 1
            continue
        break
    j = i
    while j < n and s[j] == " ":
        j += 1
    out = {"quotes": quotes, "indent": outer if not quotes else j - i, "blank": j == n,
           "heading": HEADING.match(s, j) is not None, "text": s, "listed": False}
    while True:                 # quote marks, list marks and task boxes, in any order (`- 1.`, `- > - [ ]`)
        if j < n and s[j] == ">":
            j += 1
        elif LIST_MARK.match(s, j):
            j, out["listed"] = LIST_MARK.match(s, j).end(), True
        elif TASK_BOX.match(s, j):
            j = TASK_BOX.match(s, j).end()
        else:
            break
        while j < n and s[j] == " ":
            j += 1
    out["words"] = WORD_MARKUP.match(s, j).end()
    return out


def screen_nothing(value):
    """Rule 3: whether a value or an item says there is nothing: none, n/a or not applicable, once spaces, emphasis,
    inline code, quote marks, inline HTML, entities and full stops are taken out. An empty value is no such word."""
    return SCREEN_MARKUP.sub("", value).lower() in SCREEN_NOTHING


def screen_bare(value):
    """Whether the rest of a screen line holds nothing but markup: a bare label, whose items are on the lines below."""
    return SCREEN_MARKUP.sub("", value) == ""


def screen_word(p):
    """The SCREEN_WORD match right after the prefix `p` (screen_prefix), or None."""
    return SCREEN_WORD.match(p["text"], p["words"])


def screen_items(lines, i, label):
    """Rule 2: (the item lines that do not say nothing, whether any item said nothing, the index after the items) of
    the bare label on lines[i], whose prefix is `label`."""
    items, nothing, j, least = [], False, i + 1, None      # least: the smallest indent of the items read
    while j < len(lines):
        p = screen_prefix(lines[j])
        if p["blank"]:
            k = j + 1                   # a blank run: the list goes on only with a list item at the items' indent
            while k < len(lines) and screen_prefix(lines[k])["blank"]:
                k += 1
            q = screen_prefix(lines[k]) if k < len(lines) else None
            if least is None or q is None or not q["listed"] or q["quotes"] != label["quotes"] or q["indent"] < least:
                break
            j, p = k, q
        if p["heading"] or p["quotes"] != label["quotes"] or screen_word(p):
            break
        if not (p["indent"] > label["indent"] or (p["indent"] == label["indent"] and p["listed"]
                                                  and not label["listed"])):
            break
        least = p["indent"] if least is None else min(least, p["indent"])
        value = p["text"][p["words"]:]
        if screen_nothing(value):
            nothing = True
        else:
            items.append(lines[j])
        j += 1
    return items, nothing, j


def screen_lines(text, words=None):
    """[(the words, the line)] for each screen line of loose() `text` (rule 1), only for the words named in `words`
    when given: none for a value that says there is nothing (rule 3; that test is not made for `design: screen PR`,
    which says there is a screen whatever follows it), and for a bare label one per item below it (rule 2), none when
    its items all say nothing, and one for the label when it has no item."""
    names, found = list(SCREEN_WORDS), []
    lines, i = (text or "").split("\n"), 0
    while i < len(lines):
        line, i = lines[i], i + 1
        p = screen_prefix(line)
        m = screen_word(p)
        if not m:
            continue
        name = next(names[k] for k in range(len(names)) if m.group("w%d" % k) is not None)
        rows = [line]
        if name != "design: screen PR":         # `design: screen PR` says there is one, whatever follows
            if screen_nothing(m.group("value")):
                continue
            if screen_bare(m.group("value")):
                items, nothing, after = screen_items(lines, i - 1, p)
                if items or nothing:
                    rows, i = [line.strip() + " " + item.strip() for item in items], after
        if words is None or name in words:
            found.extend((name, " ".join(r.split())) for r in rows)
    return found


def needs_human(text):
    """The text of loose() `text`'s Needs human section: from an ATX heading whose words are "Needs human" (any level,
    any case, emphasis or a trailing colon around them) to the next ATX heading. None when it has no such heading, so
    the caller reads the whole text then, which is the stricter side."""
    out, inside, seen = [], False, False
    for line in (text or "").split("\n"):
        m = ATX_LINE.match(line)
        if m:
            words = SCREEN_MARKUP.sub("", (m.group(2) or "")).lower().rstrip(":")
            inside = words == "needshuman"
            seen = seen or inside
            continue
        if inside:
            out.append(line)
    return "\n".join(out) if seen else None


# The waiver itself: exactly this, as the comment's very first line: the screens up to the first comma, then the
# reason. Below it, at least one approval line: the owner's words in double quotes (straight or curly) or as a `>`
# quote, or a link to a comment on this repository (WAIVER_LINK, with the repository filled in).
WAIVER_LINE = re.compile(r"ui-evidence waived: ([^,\s][^,]*?) *, +(\S.*)")
WAIVER_QUOTE = re.compile(r'"[^"]*[^"\s][^"]*"|\u201c[^\u201d]*[^\u201d\s][^\u201d]*\u201d|^ {0,3}>[ \t]*\S')
WAIVER_LINK = r"https://github\.com/%s/(?:issues|pull)/[1-9][0-9]*#issuecomment-[1-9][0-9]*"


def evidence_agrees(marker, head, tree):
    """Whether an evidence marker agrees with the evidence record for `head` (rule 2): result=pass, for that head or
    for its tree."""
    return marker.get("result") == "pass" and (marker.get("head") == head or marker.get("tree") == tree)


class GateRun:
    """One judgement of a pull request: prepare() reads what every rule shares, evaluate() runs every rule and keeps
    the results, report() prints them, write_record() is step 6."""

    TITLES = {"1": "rule 1 (up to date, default branch green)", "2": "rule 2 (checks on the head)",
              "3": "rule 3 (the latest review)", "3d": "rule 3 (the designer review)",
              "3s": "rule 3 (rendered evidence)", "4": "rule 4 (the validator)",
              "5": "rule 5 (human gates and acceptance)", "6": "step 6 (records)"}

    def __init__(self, project, github, pr):
        self.project, self.github, self.pr = project, github, pr
        self.root, self.n, self.head = project.root, pr["number"], pr["head"]
        self.results, self.notes = [], []
        self.kind = self.evidence_id = self.review = self.rc = None
        self.files = self.screen = None

    def git(self, *args, **kw):
        return git(self.root, *args, **kw)

    def prepare(self):
        """Fetch; then <H> as fetched, <B> as origin lists it and as fetched, the release checker verified against
        <B>'s copy and only then run (verified_checker), <H>'s tree, and the conversation."""
        gh, n = self.github, self.n
        PROGRESS.step("fetching #%d and the default branch" % n)
        self.default = gh.default_branch()
        gh.fetch_pr(n)
        fetched = self.git("rev-parse", "--verify", "-q", "refs/remotes/origin/pr/%d^{commit}" % n,
                           what="the fetched head of #%d cannot be read" % n)
        if fetched != self.head:
            raise Stop("the head fetched for #%d (%s) is not the head GitHub gives (%s): the pull request moved; run "
                       "factory gate again" % (n, fetched[:12], self.head[:12]))
        self.base = self.git("rev-parse", "--verify", "-q", "origin/%s^{commit}" % self.default,
                             what="origin/%s cannot be read" % self.default)
        remote = gh.heads().get(self.default)
        if remote != self.base:
            raise Stop("origin/%s here (%s) is not origin's own %s (%s) after the fetch: it just moved, or the "
                       "checkout's fetch settings leave it out; run factory gate again"
                       % (self.default, self.base[:12], self.default, (remote or "missing")[:12]))
        rc = self.rc = verified_checker(self.root, self.base, self.default, "nothing was judged")
        self.unknown = (GitHubError, GateUnknown, rc.Unverifiable, rc.GhError, subprocess.CalledProcessError)
        self.tree = self.git("rev-parse", "--verify", "-q", "%s^{tree}" % self.head,
                             what="the head's tree cannot be read")
        PROGRESS.step("reading the conversation of #%d" % n)
        self.comments, self.others = gh.conversation(n, self.pr["body"])
        self.everywhere = self.comments + self.others
        self.trust = self.rc.Trust(self.project.repo())
        self.trust.writer = gh.writer

    def judge(self, rule, fn):
        try:
            status, lines = fn()
        except self.unknown as e:
            status, lines = "cannot tell", [str(e) or e.__class__.__name__]
        except Stop as e:
            if e.code != 1:
                raise
            status, lines = "cannot tell", [e.message]
        self.results.append((rule, status, lines))
        return status

    # --- rule 1 ---

    def rule1(self):
        fails, info = [], []
        if self.pr["base"] != self.default:
            fails.append("its base is %s, not the default branch %s" % (self.pr["base"], self.default))
        elif not gate_ancestor(self.root, self.base, self.head):
            fails.append("head %s is not up to date with %s at %s: update the branch with a merge (gh pr "
                         "update-branch, never a rebase or a force-push), then the new head is judged again" %
                         (self.head, self.default, self.base))
        else:
            info.append("head %s contains %s at %s" % (self.head, self.default, self.base))
        try:
            green, why = self.default_green()
        except self.unknown as e:
            if fails:
                return "fail", fails + ["whether %s is green cannot be told either: %s" % (self.default, e)]
            return "cannot tell", ["whether %s at %s is green cannot be told: %s" % (self.default, self.base, e)]
        (info if green else fails).append(why)
        return ("ok" if not fails else "fail"), (fails or info)

    def default_green(self):
        """(True, why) when the default branch's tip is green, (False, why) when it is not shown green; GateUnknown
        when that cannot be told. A job that ci.external lists (in the tip's factory.yaml, or in the head's: a pull
        request that adds an entry is held to it too) red in the latest finished run of its workflow on the default
        branch makes it red whatever the nightly or the tip's merge says (merge-gate.md rule 1), so those jobs are read
        first; otherwise tip_green decides. A listed job that cannot be told turns a green tip into GateUnknown; when
        the tip is not shown green, it is still said in the failure, since a hand gate must stop on it too (merge-gate.md
        rule 1, Rule 1 by hand where no tip can show the default branch green)."""
        b = self.base
        tip = "%s at %s" % (self.default, b)
        try:
            cfg = gate_config(self.root, b)
        except GateUnknown as e:
            raise GateUnknown("whether %s has a nightly cannot be read: %s" % (self.default, e))
        try:
            ours = gate_config(self.root, self.head)
        except GateUnknown:
            ours = None         # rule 2 reads this file and says why it cannot be used; nothing else here rests on it
        listed, unknown, seen = gate_external(cfg, ours), [], []
        if listed:
            reds, seen, unknown = self.external_red(listed)
            if reds:
                return False, ("%s is red: %s; until a later run of that workflow on %s has it green, the default "
                               "branch counts as red: stop merging (factory-lead › Default branch red); the fix "
                               "for it merges through the hand gate (merge-gate.md rule 1, The fix for a red "
                               "ci.external job)" % (tip, "; ".join(reds), self.default))
        green, why = self.tip_green(cfg)
        if green and unknown:
            raise GateUnknown("whether a job ci.external lists is red on %s cannot be told: %s" % (self.default,
                                                                                                  "; ".join(unknown)))
        if not green and unknown:
            why += ("; besides, whether a job ci.external lists is red on %s cannot be told either: %s; no hand gate "
                    "passes rule 1 until it can (merge-gate.md rule 1)" % (self.default, "; ".join(unknown)))
        return green, "; ".join([why] + (seen if green else []))

    def external_red(self, listed):
        """([why each listed job is red on the default branch], [what was read], [what cannot be told]) from the latest
        finished run of each listed workflow there (board.md › CI on the default branch). A listed job missing from
        that run is red. Of its jobs, success is green; a failure Actions refused is not red (rule 2's signature; when
        that cannot be read, it is red); skipped is not run, and not red, only when its own if: skipped it
        (external_own_if) or it was skipped only because GitHub refused jobs it needs (external_refused_needs; when a
        refusal there cannot be read, or the file does not resolve its needs, and nothing there is red, it cannot be
        told); any other conclusion (cancelled, timed_out, neutral, a skip it cannot show so) is red. A workflow with no
        finished run on the default branch, or whose run cannot be read, cannot be told: never green.
        Each workflow is read on its own, so a red job in one is never hidden by another that cannot be read."""
        rc, reds, seen, unknown = self.rc, [], [], []
        for w in dict.fromkeys(w for w, _ in listed):
            bad = len(reds)
            try:
                run = self.github.external_run(w, self.default)
                if run is None:
                    unknown.append("%s has no finished run on %s, so whether the jobs ci.external lists are red there "
                                   "cannot be told" % (rc.escape(w), self.default))
                    continue
                at = "in run %d of %s on %s (%s)" % (run["id"], rc.escape(w), self.default, run["head"])
                jobs, doc, unsure, asked = self.github.run_jobs(run["id"]), [], 0, {}

                def read_refusal(x, run=run, asked=asked):
                    """job_refused's answer for job `x` of this run, read once; None when it cannot be read."""
                    if x["id"] not in asked:
                        try:
                            asked[x["id"]] = self.github.job_refused("https://github.com/%s/actions/runs/%d/job/%d" % (
                                self.project.repo(), run["id"], x["id"]))
                        except GitHubError as e:
                            asked[x["id"]] = None, str(e)
                    return asked[x["id"]]
                for job in [j for x, j in listed if x == w]:
                    mine = [x for x in jobs if gate_job_of(x["name"], job)]
                    if not mine:
                        reds.append("the job %s that ci.external lists is not %s, so the list no longer matches the "
                                    "workflow: fix factory.yaml" % (rc.escape(job), at))
                    for x in mine:
                        if x["conclusion"] == "success":
                            continue
                        if x["conclusion"] == "failure":
                            was_refused, why = read_refusal(x)
                            if was_refused is None:         # a listed job whose refusal cannot be read is red
                                why = "whether Actions refused it cannot be read (%s)" % why
                            if was_refused:
                                seen.append("%s was refused %s (%s): not red" % (rc.escape(x["name"]), at, why))
                                continue
                            reds.append("%s ran and failed %s (%s)" % (rc.escape(x["name"]), at, why))
                        elif x["conclusion"] == "skipped":
                            if not doc:
                                doc.append(self.external_file(w, run))
                            own, why = external_own_if(doc[0], job, jobs)
                            if own is None:
                                unknown.append("%s was skipped %s, and whether its own if: skipped it cannot be told: "
                                               "%s" % (rc.escape(x["name"]), at, why))
                                unsure += 1
                            elif own:
                                seen.append("%s was skipped by its own if: %s: not run, not red" % (
                                    rc.escape(x["name"]), at))
                            else:
                                by, how = external_refused_needs(doc[0], job, jobs, read_refusal)
                                if by is None:
                                    unknown.append("%s was skipped %s, not by its own if: alone (%s), and whether only "
                                                   "because GitHub refused jobs it needs cannot be told: %s" % (
                                                       rc.escape(x["name"]), at, why, how))
                                    unsure += 1
                                elif by:
                                    seen.append("%s was skipped only because GitHub refused jobs it needs %s (%s): "
                                                "not run, not red" % (rc.escape(x["name"]), at, how))
                                else:
                                    reds.append("%s is skipped %s, and not by its own if: alone (%s)%s" % (
                                        rc.escape(x["name"]), at, why, "" if how == why else
                                        ", nor only because GitHub refused jobs it needs (%s)" % how))
                        else:
                            reds.append("%s is %s %s" % (rc.escape(x["name"]), rc.escape(x["conclusion"] or "unknown"),
                                                        at))
            except (GitHubError, GateUnknown) as e:
                unknown.append(str(e))
                continue
            if len(reds) == bad and not unsure:
                seen.append("every job ci.external lists of %s is green, refused, or skipped by its own if: or by "
                            "refused needs %s" % (rc.escape(w), at))
        return reds, seen, unknown

    def external_file(self, workflow, run):
        """(path, the parsed file) of the workflow named `workflow` at the head of its run `run` on the default branch,
        or (None, why) when that commit is not here or has no such file; GateUnknown when it cannot be read."""
        if not self.rc.has_commit(run["head"]):
            return None, "the commit %s that run %d ran on is not in this checkout" % (run["head"], run["id"])
        found = gate_workflow(self.root, run["head"], workflow)
        if found is None:
            return None, "%s has no workflow named %s at %s" % (GATE_WORKFLOWS, self.rc.escape(workflow),
                                                                run["head"][:12])
        return found

    def tip_green(self, cfg):
        """The default branch's state without ci.external, from `cfg` (gate_config of the tip). A red latest nightly is
        the default branch red (factory-lead › Default branch red): only a later nightly that passed (or skipped with
        proof) makes it green again, so the tip's own merge, gated before that nightly ran, is never read then. The
        tip's merge is the green signal only between nightlies: no finished nightly, ci.nightly empty, or a green
        nightly older than the tip with more than ci.skip_paths since."""
        b, rc = self.base, self.rc
        tip = "%s at %s" % (self.default, b)
        if cfg["nightly"]:
            try:
                done = [r for r in self.github.nightly_runs(self.default) if r["status"] == "completed"]
            except GitHubError as e:
                raise GateUnknown("the nightly runs cannot be read, so whether the latest one is red cannot be told "
                                  "(%s)" % e)
            if done:
                at, why = self.nightly_green(done)
                if at is None:
                    return False, ("%s is not shown green: %s; until a later nightly passes on the tip, the default "
                                   "branch counts as red: stop merging (factory-lead › Default branch red); the fix "
                                   "for it merges through the hand gate (merge-gate.md rule 1, The fix for a red "
                                   "nightly)" % (tip, why))
                if at == b or (self.github.mode == "off" and self.only_skip_paths(at, cfg["skip_paths"])):
                    return True, "%s is green: %s%s" % (self.default, why, "" if at == b else
                                                        ", and only ci.skip_paths changed since")
                # Mode on: only a nightly on the tip itself shows it green. A nightly on an older commit with only
                # ci.skip_paths since leaves the tip's own merge to prove, as between nightlies.
                self.notes.append(why + ("; the tip is newer, and not only ci.skip_paths changed since"
                                         if self.github.mode == "off" else
                                         "; the tip is newer, and in agent-token mode on only a nightly that passed "
                                         "on the tip itself shows it green"))
        prs = self.github.merged_as(b, self.default)
        if len(prs) != 1:
            return False, ("%s is not shown green: no nightly passed on it, and %s pull request was merged as it, so "
                           "no gate record shows it (merge-gate.md rule 1; a new repository's first commit: The "
                           "install and plan pull requests)" % (tip, "no" if not prs else "more than one"))
        m = prs[0]
        comments, others = self.github.conversation(m["number"], m.get("body") if isinstance(m.get("body"), str)
                                                    else None)
        try:
            reads = self.github.tip_reads(rc, self.n)
            why = rc.prove(self.project.repo(), b, m, comments, others, frozenset(), self.trust,
                           **({"reads": reads} if reads is not None else {}))
        except (KeyError, TypeError, AttributeError, IndexError, ValueError) as e:
            raise GateUnknown("the gate chain of #%d, merged as %s, cannot be read: an answer of an unexpected shape "
                              "(%s)" % (m["number"], b[:12], gate_shape_error(e)))
        if why:
            return False, "%s is not shown green: no nightly passed on it, and its own merge does not prove under " \
                          "factory-release-check: %s; records written after a merge never prove it (merge-gate.md " \
                          "rule 1, Merged without the records)" % (tip, why)
        return True, "%s is green: its own merge, #%d, proves under factory-release-check (the gate record in force " \
                     "at the merge, the checks and evidence it relied on and the review in force then; nothing since " \
                     "contradicts them)" % (tip, m["number"])

    def nightly_green(self, done):
        """(the commit the latest finished nightly shows green, why) or (None, why not): a failure, a timeout, a
        cancellation or any conclusion it does not know, or a skip it cannot back. A nightly skipped on a commit counts
        for it when the run before it on that commit (skipped ones aside) passed: nothing changed since."""
        rc, r = self.rc, done[0]
        if r["conclusion"] == "success":
            return r["head"], "the latest finished nightly (run %d) passed on %s" % (r["id"], r["head"])
        if r["conclusion"] == "skipped":
            for x in done[1:]:
                if x["head"] != r["head"] or x["conclusion"] not in ("skipped", "success"):
                    break
                if x["conclusion"] == "success":
                    return r["head"], ("the latest finished nightly (run %d) skipped on %s, which nightly run %d "
                                       "passed on, so nothing changed since" % (r["id"], r["head"], x["id"]))
            return None, ("the latest finished nightly (run %d) skipped on %s, and no earlier nightly passed on that "
                          "commit to show that nothing changed" % (r["id"], r["head"]))
        return None, "the latest finished nightly (run %d) on %s is %s" % (r["id"], r["head"],
                                                                          rc.escape(r["conclusion"] or "unknown"))

    def only_skip_paths(self, sha, skip):
        if sha == self.base:
            return True
        if not skip or not self.rc.has_commit(sha) or not gate_ancestor(self.root, sha, self.base):
            return False
        raw = self.git("diff", "-z", "--no-renames", "--name-only", sha, self.base, raw=True,
                       what="the files changed since the nightly cannot be read")
        return all(path_selected(os.fsdecode(p), skip) for p in raw.split(b"\0") if p)

    # --- rule 2 ---

    def rule2(self):
        rc = self.rc
        self.kind = self.evidence_id = None
        cfg = gate_config(self.root, self.head)
        # The checks and the jobs ci.external lists, in the head's factory.yaml and in the default branch's (a pull
        # request that takes an entry out is still held to it). When the default branch's file cannot be used, rule 1
        # cannot tell.
        try:
            base = gate_config(self.root, self.base)
        except GateUnknown:
            base = None
        ours, ext = gate_external(cfg), gate_external(cfg, base)
        workflows = {w for w, _ in ext}
        # The changed files as merge-gate.md rule 2 › "Which checks" reads them, and as factory verify selected its
        # checks: the pull request's own list (GitHub.pr: complete, or refused), for this same head.
        listed = self.github.pr(self.n)
        if listed["head"] != self.head:
            raise GateUnknown("pull request #%d moved while it was judged (its head is now %s); run factory gate again"
                              % (self.n, listed["head"]))
        self.files = listed["files"]
        required = ["verify"] + gate_required(cfg, base, listed["files"])
        fails, passed, local, idle = [], set(), [], []
        checks = self.github.pr_checks(self.n)
        for e in checks:
            name, shown, bucket = e["name"], rc.escape(e["name"]), e["bucket"]
            # Factory CI's own selector and idle check job, unless ci.external lists a job of that workflow by this
            # name: such a job is the project's, and needs its evidence like every listed job.
            factory_ci = e["workflow"] == GATE_CI and not any(w == GATE_CI and gate_job_of(name, j) for w, j in ext)
            if bucket == "pass":
                if e["workflow"] not in workflows:     # a ci.external job never stands in for a factory check
                    passed.add(name)
            elif bucket == "pending":
                fails.append("%s has not finished on this head: wait until every check has finished (step 6.3)" % shown)
            elif bucket == "cancel":
                fails.append("%s was cancelled on this head: re-run it in CI" % shown)
            elif bucket == "fail":
                ok, why = (self.github.job_refused(e["link"]) if e["state"] == "FAILURE" else
                           (False, "state %s" % rc.escape(e["state"].lower())))
                if not ok:
                    fails.append("%s ran and failed in CI on this head (%s): re-run it in CI (a flaky failure is "
                                 "re-run, not waived) or fix and push; local evidence never overrides it"
                                 % (shown, why))
                elif factory_ci and name == GATE_SELECTOR:
                    idle.append(name)
                else:
                    local.append(e)
            elif (factory_ci and e["state"] == "SKIPPED"
                  and (name == GATE_SELECTOR or name in GATE_EMPTY_MATRIX or name in GATE_SELECTOR_EXPR)):
                idle.append(name)          # skipped (never neutral, which shares the bucket), and it runs no command
            else:
                local.append(e)            # skipped: it did not run, so evidence covers it (step 6.2)
        # ci.external: a listed workflow with a check on this head ran, and must have a check for each listed job; one
        # with none did not start here, so each listed job of it needs evidence for the commands its steps run.
        ran, jobs, need = {e["workflow"] for e in checks}, [], [n for n in required if n not in passed]
        for w, j in ext:
            if w not in ran:
                jobs.append((w, j))
            elif not any(e["workflow"] == w and gate_job_of(e["name"], j) for e in checks):
                fails.append("%s ran on this head, but none of its checks is the job %s that ci.external lists%s: the "
                             "list no longer matches the workflow; fix factory.yaml" % (
                                 rc.escape(w), rc.escape(j), self.tip_only((w, j), ours)))
        unread, unlisted, held, refused, files = [], [], [], [], {}
        for e in local:
            hit = [(w, j) for w, j in ext if w == e["workflow"] and gate_job_of(e["name"], j)]
            shown = "%s of %s" % (rc.escape(e["name"]), rc.escape(e["workflow"]))
            if e["workflow"] in workflows and not hit:
                if e["bucket"] == "skipping":      # a job the list leaves out is read by neither rule
                    unread.append(shown)
                    continue
                fails.append("%s was refused in CI on this head, and ci.external does not list that job, so no "
                             "evidence can name its commands (step 6.2 needs evidence for every check that did not "
                             "run in CI): re-run it in CI" % shown)
            elif e["workflow"] not in workflows and e["bucket"] == "skipping" and e["workflow"] and \
                    e["workflow"] != GATE_CI:
                # A skip in a workflow ci.external does not list needs no evidence while the pull request leaves that
                # workflow's file unchanged; otherwise it needs evidence, as every check that did not run.
                path, why = self.unlisted_file(e["workflow"], listed["files"], files)
                if path is not None:
                    unlisted.append("%s (its file %s)" % (shown, rc.escape(path)))
                    continue
                held.append("%s was skipped in a workflow ci.external does not list, which needs no evidence only "
                            "while the pull request leaves the workflow's one file unchanged, and %s" % (shown, why))
            if e["bucket"] == "fail":
                refused += [x for x in hit if x not in refused]
            else:
                jobs += [x for x in hit if x not in jobs]
            if not hit and e["name"] not in need:
                need.append(e["name"])
        # A listed job GitHub refused (and nothing else: a skip, or a workflow that did not start, needs its steps) is
        # covered by evidence of the checks covered_by names, when both factory.yaml files give it covered_by.
        covered = {}
        for x in refused:
            names = gate_covered_by(cfg, base, *x)
            if x in jobs:
                continue
            if names is None:
                jobs.append(x)
            else:
                covered[x] = names
        if fails:
            return "fail", fails
        quiet = (["%s (factory-ci.yml's %s) runs no command, so no evidence covers it" %
                  (", ".join(rc.escape(x) for x in dict.fromkeys(idle)), "selector or idle check job")] if idle else [])
        quiet += (["%s did not run on this head: ci.external does not list %s, so neither rule reads %s and no "
                   "evidence covers %s" % (", ".join(dict.fromkeys(unread)), "it" if len(unread) == 1 else "them",
                                           "it" if len(unread) == 1 else "them", "it" if len(unread) == 1 else "them")]
                  if unread else [])
        quiet += (["%s did not run on this head: ci.external does not list %s, and this pull request leaves %s "
                   "unchanged, so no evidence covers %s" % ("; ".join(unlisted), "its workflow" if len(unlisted) == 1
                                                            else "their workflows", "that file" if len(unlisted) == 1
                                                            else "those files", "it" if len(unlisted) == 1 else "them")]
                  if unlisted else [])
        named = ["%s / %s" % (rc.escape(w), rc.escape(j)) for w, j in ext]
        if not need and not jobs and not covered:
            self.kind, self.evidence_id = "ci", "-"
            return "ok", ["every required check passed in CI on this head (%s), and every other check ran and passed"
                          % ", ".join(required + named)] + quiet
        shown_need = ", ".join([rc.escape(x) for x in need] + ["%s / %s" % (rc.escape(w), rc.escape(j))
                                                                for w, j in jobs] +
                               ["%s / %s (refused; covered by %s)" % (rc.escape(w), rc.escape(j),
                                                                      ", ".join(rc.escape(x) for x in names))
                                for (w, j), names in covered.items()])
        held = "".join("; %s" % x for x in held)
        # A required check the head's factory.yaml no longer has: no entry can name its command.
        missing = ["%s is required by %s's factory.yaml for this diff, and is not a check of the head's, so no "
                   "evidence can name its command (a pull request that changes commands.checks is gated by hand)" %
                   (rc.escape(x), self.default) for x in need if x in required[1:] and x not in cfg["checks"]]
        # What each such job runs, from the workflow file at the head.
        cmds, unknown = {}, []
        for w, j in jobs:
            try:
                if w not in files:
                    files[w] = gate_workflow(self.root, self.head, w)
                if files[w] is None:
                    missing.append("the head has no workflow named %s in %s, so the commands of its job %s cannot be "
                                   "read%s: the list no longer matches the workflows; fix factory.yaml" % (
                                       rc.escape(w), GATE_WORKFLOWS, rc.escape(j), self.tip_only((w, j), ours)))
                    continue
                c, why = gate_job_commands(files[w][0], files[w][1], j)
            except GateUnknown as e:
                unknown.append(str(e))
                continue
            if c is None:
                missing.append(why + self.tip_only((w, j), ours))
            else:
                cmds[(w, j)] = c
        if missing:
            return "fail", ["%s did not pass in CI on this head, and no local evidence can stand for it: %s%s" % (
                shown_need, "; ".join(missing), held)]
        try:
            evidence, why = self.find_evidence()
        except GateUnknown as e:
            return "cannot tell", ["%s did not pass in CI on this head, and the local evidence cannot be judged: %s%s"
                                   % (shown_need, e, "".join("; nor can the commands it must cover be read: %s" % x
                                                             for x in unknown))]
        # A check that is not required (gate: false, or its `when` selects no changed file) and did not run in CI:
        # factory verify <P> runs it too when the checks show it refused or skipped (merge-gate.md rule 2, Checks with
        # `gate: false`).
        extra = [x for x in need if x not in required and x in cfg["checks"]]
        also = ("factory verify %d also runs %s, which %s not required for this diff, since CI refused or skipped %s "
                "on this head (merge-gate.md rule 2, Checks with gate: false)"
                % (self.n, ", ".join(rc.escape(x) for x in extra), "is" if len(extra) == 1 else "are",
                   "it" if len(extra) == 1 else "them")) if extra else None
        if evidence is None:
            return "fail", ["%s did not pass in CI on this head, and %s%s%s" % (shown_need, why,
                                                                               " (%s)" % also if also else "", held)]
        body, hint = evidence.comment.get("body"), []
        for name in need:
            ok, why = gate_covers(body, name, cfg)
            if not ok:
                missing.append(why)
                tip = also if name in extra else "factory verify %d writes an entry for each check it runs" % self.n
                if tip not in hint:
                    hint.append(tip)
        for (w, j), c in cmds.items():
            ok, why = gate_job_entries(body, "%s / %s" % (rc.escape(w), rc.escape(j)), GATE_EXT_LABEL % (w, j), c)
            if not ok:
                missing.append(why)
                hint.append("a ci.external job needs factory verify's entry for each of its steps, in order, labelled "
                            "(%s), which factory verify %d writes when the job's checks show it needs one"
                            % (rc.escape(GATE_EXT_LABEL % (w, j)), self.n))
        for (w, j), names in covered.items():
            for name in names:
                ok, why = gate_covers(body, name, cfg)
                if not ok:
                    missing.append("%s / %s was refused, and ci.external covers it with %s (covered_by): %s" % (
                        rc.escape(w), rc.escape(j), rc.escape(name), why))
                    tip = ("factory verify %d runs each check covered_by names when the job's checks show it refused"
                           % self.n)
                    if tip not in hint:
                        hint.append(tip)
        if missing:
            return "fail", ["the local evidence (comment %s) does not cover every check that did not run and pass in "
                            "CI: %s%s%s" % (evidence.id, "; ".join(missing), " (%s)" % "; ".join(hint) if hint else "",
                                            held)]
        if unknown:
            return "cannot tell", ["%s did not pass in CI on this head, and the commands local evidence must cover "
                                   "cannot be read: %s" % (shown_need, "; ".join(unknown))]
        self.kind, self.evidence_id = "local", str(evidence.id)
        return "ok", ["%s: local evidence for this head's tree %s (comment %s)%s" % (
            shown_need, self.tree, evidence.id, "; the rest passed in CI" if passed else "")] + quiet

    def tip_only(self, job, ours):
        """The note for a listed job that only the default branch's factory.yaml lists: such a pull request changes the
        list, and is gated by hand."""
        return "" if job in ours else (" (listed in %s's factory.yaml, not the head's: a pull request that changes "
                                       "the list is gated by hand)" % self.default)

    def unlisted_file(self, workflow, changed, files):
        """(the path of the one file at the head named `workflow`, None) when the pull request's changed files
        (`changed`) leave it unchanged, else (None, why not): no file there is named so, two are, one cannot be read,
        or the pull request changes it. `files` caches gate_workflow's answers by workflow name."""
        rc = _checker[0]
        try:
            if workflow not in files:
                files[workflow] = gate_workflow(self.root, self.head, workflow)
        except GateUnknown as e:
            return None, str(e)
        if files[workflow] is None:
            return None, "the head has no workflow named %s in %s" % (rc.escape(workflow), GATE_WORKFLOWS)
        path = files[workflow][0]
        if path in changed:
            return None, "this pull request changes that file, %s" % rc.escape(path)
        return path, None

    def find_evidence(self):
        """(the evidence record that counts for <H>, None) or (None, why not): the latest trusted record with
        result=pass for exactly <H> and its tree (without tree=, for <H>), contradicted by no later evidence marker.
        A record for <H>'s tree from another head is batch evidence, which the gate refuses (see the section's
        comment)."""
        rc = self.rc

        def for_tree(r):
            covers = r.get("tree") == self.tree if "tree" in r.fields else r.get("head") == self.head
            return covers and r.get("result") == "pass"

        def agrees(m):
            return evidence_agrees(m, self.head, self.tree)
        found = [r for r in self.trust.records(self.comments, "evidence") if for_tree(r)]
        if not found:
            return None, ("no evidence record for this head's tree %s, by a person with write access in a comment "
                          "never edited, says result=pass: run factory verify %d" % (self.tree, self.n))
        own = [r for r in found if r.get("head") == self.head]
        if not own:
            return None, ("the evidence for this head's tree %s (comment %s) is for another head, %s: batch evidence, "
                          "which the gate does not accept, since the records carry no batch order and it cannot check "
                          "what voids a batch (merge-gate.md › The batch gate): run factory verify %d on this head, or "
                          "merge the batch by hand" % (self.tree, found[-1].id, rc.escape(found[-1].get("head")),
                                                       self.n))
        if rc.contradicted(self.trust.markers(self.everywhere, "evidence"), own[-1], agrees):
            return None, ("the evidence record in comment %s is contradicted by a later evidence marker that does not "
                          "say result=pass for this head or its tree" % own[-1].id)
        return own[-1], None

    # --- rule 3 ---

    def rule3(self):
        rc = self.rc
        reviews = self.trust.records(self.comments, "review")
        if not reviews:
            return "fail", ["no review record by a person with write access, in a comment never edited: the head needs "
                            "a review"]
        r = self.review = reviews[-1]
        reviewed, fails, info = r.get("head"), [], []
        if reviewed == self.head:
            info.append("the latest review is of this head")
        elif not rc.FULL_SHA.fullmatch(reviewed or ""):
            fails.append("the latest review names no full head SHA")
        else:
            why = rc.carried_review(reviewed, self.head, self.base)
            if why:
                fails.append("the latest review is of %s and does not carry over to this head: %s %s; a re-review of "
                             "the head comes first" % (reviewed, reviewed[:7], why))
            else:
                info.append("the latest review is of %s and carries over clean merges of %s to this head (a version "
                            "raised in them, or in one commit of its own on the reviewed head, counts too)" %
                            (reviewed, self.default))
        if r.get("verdict") != "merge":
            fails.append("the latest review's verdict is %s, not merge" % rc.escape(r.get("verdict")))
        open_ = ["%s=%s" % (k, rc.escape(r.get(k))) for k in ("p0", "p1", "p2") if r.get(k) != "0"]
        if open_:
            fails.append("the latest review has open findings (%s)" % ", ".join(open_))
        hold = r.get("release_hold") or ""
        if not rc.COUNT.fullmatch(hold):
            fails.append("the latest review's release_hold is not a number")
        elif int(hold):
            self.notes.append("the latest review records release_hold=%s: record the hold (the skill's human gates); "
                              "it does not block the merge" % hold)

        def clean(m):
            return review_clean(m, (self.head, reviewed))
        if rc.contradicted(self.trust.markers(self.everywhere, "review"), r, clean):
            fails.append("a review marker later than the latest review record is not a clean merge review of this head "
                         "or the reviewed one (open findings, another head or another verdict): re-review, or clear it "
                         "if it is not a review result")
        return ("fail" if fails else "ok"), (fails or info)

    # --- rule 3, the designer review (the design pack) ---

    def rule3_design(self):
        """merge-gate.md › 3, The designer review. Only when the default branch's factory.yaml lists the design pack: a
        screen PR (screen_pr: a changed file the screens globs select, any design or screens marker, the owner's waiver,
        or a ui unchecked, design pass or design: screen PR line) needs its latest trusted design record to be a clean
        merge review of this head, or of a head it carries over from by the code review's rule, with no later design
        marker saying otherwise. Without the pack nothing is read; on a pull request that is no screen PR nothing is
        printed; the code review's rule 3 is the same either way."""
        rc = self.rc
        try:
            packs = gate_config(self.root, self.base)["packs"]
        except GateUnknown:
            packs = []          # rule 1 reads the same file and cannot tell then, so the gate never passes on this
        if "design" not in packs:
            return "not applicable", []         # nothing printed: without the pack the gate says what it said before
        if "design" not in (getattr(rc, "RECORD_KEYS", None) or {}):
            return "cannot tell", ["the release checker of %s does not read design records (a core older than the "
                                   "designer review): update the core with factory update" % self.default]
        records = self.trust.records(self.comments, "design")
        markers = self.trust.markers(self.everywhere, "design")
        screen = self.screen_pr()
        if not records and not markers and not screen:
            # No sign of a screen: nothing printed, as before the pack.
            return "not applicable", []
        if not records:
            return "fail", ["%s, but no design record by a person with write access, in a comment never edited: the "
                            "head needs a designer review" % (
                                "a design marker is on the pull request" if markers else
                                "it is a screen PR (%s)" % "; ".join(screen))]
        d = records[-1]
        reviewed, fails, info = d.get("head"), [], []
        if reviewed == self.head:
            info.append("the latest designer review (comment %s) is of this head" % d.id)
        elif not rc.FULL_SHA.fullmatch(reviewed or ""):
            fails.append("the latest designer review names no full head SHA")
        else:
            why = rc.carried_review(reviewed, self.head, self.base)
            if why:
                fails.append("the latest designer review is of %s and does not carry over to this head: %s %s; a "
                             "designer re-review of the head comes first" % (reviewed, reviewed[:7], why))
            else:
                info.append("the latest designer review (comment %s) is of %s and carries over to this head, as the "
                            "code review does" % (d.id, reviewed))
        if d.get("verdict") != "merge":
            fails.append("the latest designer review's verdict is %s, not merge" % rc.escape(d.get("verdict")))
        open_ = ["%s=%s" % (k, rc.escape(d.get(k))) for k in ("p0", "p1", "p2", "human") if d.get(k) != "0"]
        if open_:
            fails.append("the latest designer review has open findings or human gates (%s)" % ", ".join(open_))
        if d.get("release_hold") != "0":
            fails.append("the latest designer review records release_hold=%s: a designer review never records a hold "
                         "(the code review does)" % rc.escape(d.get("release_hold")))

        def clean(m):
            return review_clean(m, (self.head, reviewed))
        if rc.contradicted(markers, d, clean):
            fails.append("a design marker later than the latest designer review record is not a clean merge review of "
                         "this head or the reviewed one: re-review, or clear it if it is not a review result")
        return ("fail" if fails else "ok"), (fails or info)

    # --- rule 3, rendered evidence on a screen pull request (the ui and design packs) ---

    def screen_pr(self):
        """Why this pull request changes a screen a person sees, for the gate ([] when nothing says so): a changed file
        the screens globs select (the default branch's factory.yaml, and the head's: a pull request that adds a glob is
        held to it too; each list decides on its own), a design or screens marker anywhere, a waiver line anywhere, or
        a screen line (screen_lines) in any text of
        the pull request. Read once per run."""
        if self.screen is not None:
            return self.screen
        rc, why = self.rc, []
        # Each file's list is judged on its own, in its own order (last match wins within it), and either selecting a
        # path makes it a screen: joined into one list, a `!` glob the head adds would cancel the default branch's match.
        lists = [gate_config(self.root, self.base)["screens"]]
        try:
            lists.append(gate_config(self.root, self.head)["screens"])
        except GateUnknown:
            pass                # rule 2 reads the head's file and says why it cannot be used
        lists = [g for g in lists if g]
        if lists:
            files = self.files
            if files is None:
                listed = self.github.pr(self.n)
                if listed["head"] != self.head:
                    raise GateUnknown("pull request #%d moved while it was judged (its head is now %s); run factory "
                                      "gate again" % (self.n, listed["head"]))
                files = self.files = listed["files"]
            hit = [f for f in files if any(path_selected(f, g) for g in lists)]
            if hit:
                why.append("%s changes %s, which the screens globs select" % (
                    "it" if len(hit) == 1 else "%d files: it" % len(hit), rc.escape(_quote(hit[0], 80))))
        for kind, what in (("design", "a design marker"), ("screens", "a screens marker")):
            if kind in rc.RECORD_KEYS and self.trust.markers(self.everywhere, kind):
                why.append("%s is on the pull request" % what)
        texts = [rc.loose(c.get("body")) for c in self.everywhere]
        lines = [x for t in texts for x in screen_lines(t)]
        if any(name == "ui-evidence waived" for name, _ in lines):
            why.append("a ui-evidence waiver line is on the pull request")
        signs = [line for name, line in lines if name != "ui-evidence waived"]
        if signs:
            why.append("a line on the pull request starts %s" % _quote(rc.escape(signs[0]), 40))
        self.screen = why
        return why

    def ui_waiver(self):
        """(the owner's waiver, as a comment and its (screens, reason), or None; [why each other waiver line does not
        count]). A waiver counts only as a conversation comment of its own: by a person with write access, never edited,
        its very first line exactly `ui-evidence waived: <screens>, <reason>` (no blank line or heading before it), at
        least one approval line below it (WAIVER_QUOTE or WAIVER_LINK), and no record tag anywhere in it. Agents and the owner post with one GitHub login, so the gate cannot tell who
        typed it: it reads such a comment as the owner's words, and refuses every other place, where an agent writes
        (a description, a review, a report, a comment that carries a record)."""
        rc, found, refused = self.rc, None, []
        for c in self.everywhere:
            text = rc.loose(c.get("body"))
            if not screen_lines(text, ("ui-evidence waived",)):
                continue
            where = c.get("where") or "comment %s" % _where_id(c)
            if any(c is o for o in self.others):
                refused.append("the ui-evidence waiver line in %s does not count: only a comment of its own, with the "
                               "owner's words, waives" % where)
                continue
            if rc.LOOSE_MARKER.search(text):
                refused.append("the ui-evidence waiver line in %s does not count: that comment carries a record tag, "
                               "so it is an agent's review or report, and an agent never waives" % where)
                continue
            lines = rc.LINE_BREAK.split(c.get("body") or "")
            m = WAIVER_LINE.fullmatch(lines[0].rstrip(" \t"))
            if not m:
                refused.append("the ui-evidence waiver line in %s does not count: the comment's first line is not "
                               "exactly: ui-evidence waived: <screens>, <reason>" % where)
                continue
            link = re.compile(WAIVER_LINK % re.escape(self.project.repo()), re.IGNORECASE)
            if not any(WAIVER_QUOTE.search(ln) or link.search(ln) for ln in lines[1:]):
                refused.append("the ui-evidence waiver in %s does not count: no line below it holds the owner's words "
                               "(in double quotes, or as a > quote) or a link to the owner's comment on this repository"
                               % where)
                continue
            if not self.trust.counts(c):
                refused.append("the ui-evidence waiver in %s does not count: an edited comment, or one not by a person "
                               "with write access" % where)
                continue
            found = (c, m.group(1), m.group(2))
        return found, refused

    def screens_evidence(self):
        """([], info) when the latest trusted screens record shows every changed screen captured for this head (or a
        head it carries over from by the code review's rule), later than a latest review that lists ui unchecked lines,
        with no later screens marker saying otherwise; else (fails, [])."""
        rc = self.rc
        records = self.trust.records(self.comments, "screens")
        if not records:
            return ["no screens record by a person with write access, in a comment never edited: take the standard "
                    "capture set of each changed screen and post the screens record for the head"], []
        s = records[-1]
        seen, fails, info = s.get("head"), [], []
        if seen == self.head:
            info.append("the latest screens record (comment %s) is of this head" % s.id)
        elif not rc.FULL_SHA.fullmatch(seen or ""):
            fails.append("the latest screens record (comment %s) names no full head SHA" % s.id)
        else:
            why = rc.carried_review(seen, self.head, self.base)
            if why:
                fails.append("the latest screens record (comment %s) is of %s and does not carry over to this head: "
                             "%s %s; capture the head's screens again" % (s.id, seen, seen[:7], why))
            else:
                info.append("the latest screens record (comment %s) is of %s and carries over to this head, as the "
                            "code review does" % (s.id, seen))
        passed, unchecked = s.get("passed"), s.get("unchecked")
        if not rc.COUNT.fullmatch(passed or "") or not int(passed):
            fails.append("the latest screens record names no screen captured in full (passed=%s)" % rc.escape(passed))
        if not rc.COUNT.fullmatch(unchecked or "") or int(unchecked):
            fails.append("the latest screens record has captures of the standard set not taken (unchecked=%s): take "
                         "them, or the owner waives them" % rc.escape(unchecked))
        if not fails:
            info.append("%s screen%s captured with the standard capture set, none left out" % (
                passed, "" if passed == "1" else "s"))
        r = self.review
        body = rc.loose(r.comment.get("body")) if r is not None else ""
        section = needs_human(body)             # only its open items; without the heading, the whole comment
        left = len(screen_lines(body if section is None else section, ("ui unchecked",)))
        if left and not s.after(r):
            fails.append("the latest review (comment %s) has %d ui unchecked line%s, and no screens record is later "
                         "than it: cover them with captures (a validator's, or a narrow re-review's, screens record), "
                         "or the owner waives them" % (r.id, left, "" if left == 1 else "s"))

        def clean(m):
            return screens_clean(m, (self.head, seen))
        if rc.contradicted(self.trust.markers(self.everywhere, "screens"), s, clean):
            fails.append("a screens marker later than the latest screens record does not say that every screen was "
                         "captured for this head or the captured one: capture again, or clear it if it is no result")
        return fails, ([] if fails else info)

    def rule3_screens(self):
        """merge-gate.md › 3, Rendered evidence. Only when the default branch's factory.yaml lists the ui or the design
        pack, and only on a screen PR (screen_pr): the latest screens record must show every changed screen captured
        for the head the review covered (screens_evidence), or the owner's waiver must be on the pull request
        (ui_waiver). Without either pack nothing is read; on a pull request that is no screen PR nothing is printed."""
        rc = self.rc
        try:
            packs = gate_config(self.root, self.base)["packs"]
        except GateUnknown:
            packs = []          # rule 1 reads the same file and cannot tell then, so the gate never passes on this
        if "ui" not in packs and "design" not in packs:
            return "not applicable", []         # nothing printed: without the packs the gate says what it said before
        if "screens" not in (getattr(rc, "RECORD_KEYS", None) or {}):
            return "cannot tell", ["the release checker of %s does not read screens records (a core older than the "
                                   "rendered-evidence rule): update the core with factory update" % self.default]
        screen = self.screen_pr()
        if not screen:
            return "not applicable", []         # no sign of a screen: nothing printed
        head_line = "a screen PR: %s" % "; ".join(screen)
        fails, info = self.screens_evidence()
        if not fails:
            return "ok", [head_line] + info
        waiver, refused = self.ui_waiver()
        if waiver:
            c, screens, reason = waiver
            return "ok", [head_line, "the owner waived the rendered evidence in comment %s: %s, %s (read as the "
                          "owner's words: agents never write this line, and the gate cannot tell who typed it, since "
                          "they post with one login)" % (c.get("id"), rc.escape(_quote(screens, 120)),
                                                         rc.escape(_quote(reason, 200))),
                          "without the waiver: %s" % "; ".join(fails)]
        return "fail", [head_line] + fails + refused + [
            "a screen PR merges only with rendered evidence for its head, or the owner's waiver in words (merge-gate.md "
            "› 3, Rendered evidence)"]

    # --- rule 4 ---

    def rule4(self):
        rc = self.rc
        closes = self.pr["closes"]
        if not closes:
            return "fail", ["the pull request closes no issue of this repository (no Closes #N), so whether it has an "
                            "acceptance contract cannot be read"]
        fails, info, contracts = [], [], []
        for k in closes:
            kind, detail = gate_contract(self.github.issue(k)["body"], rc.loose)
            if kind == "absent":
                info.append("issue #%d has no \"Acceptance contract\" section" % k)
            elif kind == "none":
                info.append("issue #%d's acceptance contract reads none (%s)" % (k, rc.escape(_quote(detail, 80))))
            elif kind == "contract":
                contracts.append(k)
            else:
                fails.append("issue #%d: %s" % (k, detail))
        if len(contracts) > 1:
            fails.append("%s each have an acceptance contract, and a validation record names no issue, so it cannot "
                         "show which contract passed: give each its own pull request" % _nums(contracts))
        if fails:
            return "fail", fails
        if not contracts:
            return "not applicable", info + ["so no validation is needed"]
        k = contracts[0]
        found = self.trust.records(self.comments, "validation")
        if not found:
            return "fail", ["issue #%d has an acceptance contract, and the pull request has no validation record by a "
                            "person with write access, in a comment never edited: validate this head" % k]
        v = found[-1]
        why = gate_validation(v.fields, self.head)
        if why:
            return "fail", ["the latest validation record (comment %s) does not pass: %s" % (v.id, w) for w in why]
        # Every later marker must itself be a passing validation of this head (contradicted(), with its first reason).
        later = [gate_validation(m.fields, self.head) for m in self.trust.markers(self.everywhere, "validation")
                 if m.after(v)]
        later = [w for w in later if w]
        if later:
            return "fail", ["a validation marker later than the latest validation record (comment %s) is not a passing "
                            "validation of this head (%s): validate again, or clear it if it is not a validation "
                            "result" % (v.id, later[0][0])]
        return "ok", ["the latest validation record (comment %s) passed issue #%d's acceptance contract on this head "
                      "(contract=%s, holdouts=%s)" % (v.id, k, v.get("contract"), v.get("holdouts"))]

    # --- rule 5 ---

    def gap_for_this_pr(self, issue):
        """(True, how) when an open issue was made for a gap of this pull request: it was created after the pull
        request was opened; (False, why) when it is older; (None, why) when a creation time is missing or unreadable,
        since cannot tell is not a pass (merge-gate.md rule 5)."""
        mine, theirs = self.rc.parse_time(self.pr.get("created")), self.rc.parse_time(issue["created"])
        if theirs is None:
            return None, "has no readable creation time"
        if mine is None:
            return None, ("cannot be compared: the pull request's creation time is not in the answer%s" %
                          (" (this factory-github's pr-view is older than createdAt: update it)"
                           if self.github.mode == "on" else ""))
        if theirs > mine:
            return True, "created after the pull request was opened"
        return False, "older than the pull request"

    def planned_exit(self, text, issues):
        """(N, where, None) when an issue this pull request closes (`issues`: number to issue, as read) has the unticked
        criterion `text`, word for word (runs of white space read as one space), in its one "Acceptance criteria" list
        (gate_acceptance), on a line that names exactly one issue, #N (gate_planned_ref): the exit ticket
        the plan named for the criterion. (None, None, why not) otherwise (merge-gate.md rule 5)."""
        want, named, where, unread = " ".join(text.split()), set(), [], []
        for k, issue in issues.items():
            items, bad = gate_acceptance(issue["body"])
            if items is None:
                unread.append("issue #%d's list cannot be read (%s)" % (k, bad))
                continue
            for _, line in items:
                if " ".join(line.split()) != want:
                    continue
                n, bad = gate_planned_ref(line, self.rc.loose)
                if n is None:
                    return None, None, "issue #%d has this criterion, but its line names no exit ticket: %s" % (k, bad)
                if GATE_LINK_DEF.search(issue["body"]):
                    return None, None, ("issue #%d has this criterion, but its body holds a Markdown link reference "
                                        "definition, which the gate does not read" % k)
                named.add(n)
                where.append(k)
        if named:                       # one number: lines equal word for word name the same issue
            return named.pop(), _nums(sorted(set(where))), None
        return None, None, ("no issue it closes has this criterion, word for word, in its \"Acceptance criteria\" list "
                            "(a planned line is copied exactly; its reason goes on an indented line under it)%s"
                            % "".join("; %s" % u for u in unread))

    def rule5(self):
        fails, info, unknown = [], [], []
        closes = self.pr["closes"]
        if not closes:
            fails.append("the pull request closes no issue of this repository (no Closes #N), so the issue's gates "
                         "cannot be read")
        held = [x for x in GATE_HUMAN if x in self.pr["labels"]]
        if held:
            fails.append("pull request #%d carries %s (H1: work reserved for a person): a person decides; the gate "
                         "cannot read a linked approval" % (self.n, " and ".join(held)))
        issues = {}
        for k in closes:
            issues[k] = self.github.issue(k)
            labels = labels_of(issues[k])
            held = [x for x in GATE_HUMAN if x in labels]
            if held:
                fails.append("issue #%d carries %s (H1: work reserved for a person): a person decides; the gate cannot "
                             "read a linked approval" % (k, " and ".join(held)))
        if self.review is not None and self.review.get("human") != "0":
            fails.append("the latest review has an unresolved merge-blocking human gate (human=%s)" %
                         self.rc.escape(self.review.get("human")))
        items, why = gate_acceptance(self.pr["body"])
        if items is None:
            fails.append(why)
        else:
            for ticked, text in items:
                if ticked:
                    continue
                refs = [int(x) for x in GATE_ISSUE_REF.findall(text)]
                refs += [int(m.group(3)) for m in ISSUE_URL.finditer(text)
                         if ("%s/%s" % (m.group(1), m.group(2))).lower() == self.project.repo().lower()]
                gaps = [x for x in dict.fromkeys(refs) if x not in closes]
                if not gaps:
                    fails.append("acceptance criterion not ticked, and no new issue for its gap is linked: %s" %
                                 _quote(self.rc.escape(text), 80))
                    continue
                opened = [i for i in (self.github.gate_gap_issue(x) for x in gaps) if i["state"] == "OPEN"]
                if not opened:
                    fails.append("acceptance criterion not ticked, and the issue it links (%s) is not open: %s" %
                                 (_nums(gaps), _quote(self.rc.escape(text), 80)))
                    continue
                verdicts = [(i["number"],) + self.gap_for_this_pr(i) for i in opened]
                good = [(k, why) for k, ok, why in verdicts if ok is True]
                if good:
                    info.append("an unticked criterion has its gap in %s" %
                                ", ".join("#%d (%s)" % (k, why) for k, why in good))
                    continue
                # An older open issue still counts when it is the criterion's planned exit ticket (#436).
                n, where, not_planned = self.planned_exit(text, issues)
                planned = [i for i in opened if i["number"] == n]
                if planned:
                    if planned[0]["labels"] is None:
                        unknown.append("cannot tell whether #%d, the exit ticket %s names on this criterion's line, is "
                                       "labelled agent:human: the answer has no list of labels: %s" %
                                       (n, where, _quote(self.rc.escape(text), 80)))
                        continue
                    if GATE_HUMAN[0] in planned[0]["labels"]:
                        info.append("an unticked criterion has its gap in #%d (its planned exit ticket: open, "
                                    "agent:human, and named on the criterion's own line in %s)" % (n, where))
                        continue
                    not_planned = "%s names #%d on this criterion's line, but #%d is not labelled agent:human" % (
                        where, n, n)
                elif n is not None:
                    not_planned = "%s names #%d on this criterion's line, which is not open" % (where, n)
                if any(ok is None for _, ok, _ in verdicts):
                    unknown.append("cannot tell whether the open issue an unticked criterion links was made for its "
                                   "gap: %s: %s" % ("; ".join("#%d %s" % (k, why) for k, ok, why in verdicts
                                                              if ok is None), _quote(self.rc.escape(text), 80)))
                else:
                    fails.append("acceptance criterion not ticked, and the open issue it links (%s) was not made for "
                                 "its gap: it is older than the pull request; link a new issue for the gap: %s; nor is "
                                 "it the criterion's planned exit ticket: %s" %
                                 (_nums([k for k, _, _ in verdicts]), _quote(self.rc.escape(text), 80),
                                  self.rc.escape(not_planned)))
        if fails:
            fails += unknown
        elif unknown:
            raise GateUnknown("; ".join(unknown))
        if not fails:
            info.insert(0, "no agent:human or status:needs-human on #%d or %s; every acceptance criterion is ticked or "
                           "has its gap in an open issue made or planned for it" % (self.n, _nums(closes)))
        return ("fail" if fails else "ok"), (fails or info)

    # --- step 6 ---

    def records(self):
        late = [m for m in self.trust.markers(self.everywhere, "gate") if m.when == self.rc.FOREVER]
        if late:
            return "fail", ["a gate marker sits where it counts as later than any record (the description, or a "
                            "comment without a readable time), so no gate record could stand: edit it out "
                            "(merge-gate.md step 6, Leave the records alone)"]
        return "ok", ["nothing on the pull request would contradict a gate record written now"]

    # --- the whole run, and the record ---

    def evaluate(self):
        """Every rule, in order (each is judged, not only up to the first that fails): 0 pass, 2 a rule fails, 1 a
        rule cannot tell."""
        self.results, self.review, self.files, self.screen = [], None, None, None
        self.judge("1", self.rule1)
        self.judge("2", self.rule2)
        self.judge("3", self.rule3)
        self.judge("3d", self.rule3_design)
        self.judge("3s", self.rule3_screens)
        self.judge("4", self.rule4)
        self.judge("5", self.rule5)
        self.judge("6", self.records)
        statuses = [status for _, status, _ in self.results]
        return 2 if "fail" in statuses else 1 if "cannot tell" in statuses else 0

    def blocking(self):
        """The rules that did not pass, failed ones first, by their short names."""
        failed = [rule for rule, status, _ in self.results if status == "fail"]
        unknown = [rule for rule, status, _ in self.results if status == "cannot tell"]
        return list(dict.fromkeys(self.TITLES[r].split(" (")[0] for r in failed + unknown))   # rule 3 once

    def report(self, code):
        for rule, status, lines in self.results:
            for ln in lines:
                gate_say("%s: %s: %s" % (self.TITLES[rule], status, ln))
        for x in self.notes:
            gate_say("note: %s" % x)
        gate_say("fail: %s" % ", ".join(self.blocking()) if code else "pass")

    def run(self):
        PROGRESS.step("judging merge-gate rules 1-5 and the records")
        code = self.evaluate()
        self.report(code)
        return code

    def write_record(self):
        """Step 6.3 to 6.5's checks, then step 6.4's record: the pull request and origin's default tip read again,
        every rule judged again from fresh reads with the same outcome (head, base, evidence), the pause as its own
        subprocess right before the post, then the record as the comment's first line."""
        gh, n = self.github, self.n
        now = gh.gate_pr(n)
        if now["state"] != "OPEN" or now["head"] != self.head or now["draft"]:
            raise Stop("refused: #%d changed since it was judged (now %s, head %s); nothing was posted: run factory "
                       "gate again" % (n, now["state"].lower() + (", a draft" if now["draft"] else ""), now["head"]), 3)
        tip = gh.heads().get(self.default)
        if tip != self.base:
            raise Stop("refused: %s moved since it was judged (now %s); nothing was posted: update the branch and run "
                       "factory gate again" % (self.default, (tip or "missing")), 3)
        gh.forget()
        PROGRESS.step("judging #%d again from fresh reads before the record" % n)
        again = GateRun(self.project, gh, now)
        try:
            again.prepare()
        except Stop as e:
            if e.code != 1:
                raise
            raise Stop("refused: #%d changed since it was judged (%s); nothing was posted: run factory gate again" %
                       (n, e.message), 3)
        code = again.evaluate()
        why = "; ".join("%s: %s" % (again.TITLES[rule], ln) for rule, status, lines in again.results
                        if status in ("fail", "cannot tell") for ln in lines)
        if not why and (again.kind, again.evidence_id) != (self.kind, self.evidence_id):
            why = "the checks now give checks=%s evidence=%s, not checks=%s evidence=%s" % (
                again.kind, again.evidence_id, self.kind, self.evidence_id)
        if holds_marker(why):
            why = "a reason that reads as a record marker was withheld"
        if code == 1:
            raise self.not_posted("judged again right before the post, a rule cannot tell: %s" % why)
        if code or why:
            raise Stop("refused: #%d changed since it was judged (%s); nothing was posted: run factory gate again" %
                       (n, why), 3)
        kind, evidence_id = self.kind, self.evidence_id
        how = ("every check and status ran in CI and passed" if kind == "ci" else
               "local evidence in comment %s" % evidence_id)
        rest = ("🤖 factory gate: rules 1-5 of the merge gate passed for head %s, up to date with %s at %s; "
                "checks: %s." % (self.head, self.default, self.base, how))
        if holds_marker(rest):
            raise Stop("the comment would hold a record marker after its first line; nothing was posted")
        text = GATE_RECORD % (self.head, self.base, kind, evidence_id) + "\n" + rest + "\n"
        if redact(text) != text:
            raise Stop("the comment looks like it holds a credential; nothing was posted")
        require_not_paused(self.project, gh)
        PROGRESS.step("posting the gate record on #%d" % n)
        self.set_status(gh.pr_comment(n, text), kind, evidence_id)

    def not_posted(self, why, sent=False):
        """The rules passed, but no gate record is known to be on the pull request: a gate error (exit 1), never a
        pass. `sent` when GitHub took the post, but the record does not read back. A rerun is safe either way: the
        latest record counts."""
        return Stop("pass, but the gate record was NOT posted%s on #%d (%s): do not merge; rerun factory gate %d "
                    "--record" % (" and read back" if sent else "", self.n, why, self.n))

    def no_status(self, why, new_head=False):
        """The gate record is on the pull request but no status that backs it is: a gate error (exit 1), never a pass."""
        return Stop("the gate record is on #%d, but the commit status %s on %s does not back it: %s. A branch rule that "
                    "requires it refuses the merge until it does; %s" % (
                        self.n, GATE_STATUS_CONTEXT, self.head, why, GATE_STATUS_NEW_HEAD if new_head else
                        "run factory gate %d --status, which sets it for that record and changes nothing else (running "
                        "it again is safe)" % self.n))

    def set_status(self, answer, kind, evidence_id):
        """After the record: its address from the post's answer (this repository, this pull request), the record read
        back with the release checker's strict reading (the latest trusted gate record, with exactly the fields just
        written; not_posted() otherwise), then the status on <H>, linking it (status_flow)."""
        m = GATE_COMMENT_URL.search(answer or "")
        if not m or m.group(1).lower() != self.project.repo().lower() or int(m.group(2)) != self.n:
            raise self.not_posted("the answer to the post gave no address of a comment on #%d" % self.n, True)
        url, cid = m.group(0), int(m.group(3))
        PROGRESS.step("reading the gate record on #%d back" % self.n)
        try:
            comments, _ = self.github.conversation(self.n, None)
            records = self.trust.records(comments, "gate")
        except self.unknown as e:
            raise self.not_posted("%s could not be read back: %s" % (url, str(e) or e.__class__.__name__), True)
        want = {"head": self.head, "base": self.base, "result": "pass", "checks": kind, "evidence": evidence_id}
        if not records or records[-1].id != cid or records[-1].fields != want:
            raise self.not_posted("%s does not read back as the latest gate record for this head and base" % url, True)
        say("posted the gate record on #%d: %s (gate record comment id %d)" % (self.n, url, cid))
        try:
            self.status_flow(url, records[-1])
        except GateStatusProblem as e:
            raise self.no_status(e.why, e.new_head)
        say("set the commit status %s to success on %s, linking %s; its history backs the gate record, as the "
            "release checker reads it" % (GATE_STATUS_CONTEXT, self.head, url))

    def status_problems(self, recorded, final):
        """The release checker's own check_problems on <H>, cut to GATE_STATUS_CONTEXT (GateStatusReads), against a
        gate record written at `recorded`: up to the record's time, or, with `final`, to any later merge."""
        reads = self.rc.GhReads() if self.github.mode == "off" else GateTipReads(self.github, self.rc, self.n)
        return self.rc.check_problems(self.project.repo(), self.head, (), "local", recorded,
                                      self.rc.FOREVER if final else recorded, GateStatusReads(reads, final))

    def status_ids(self):
        reads = self.rc.GhReads() if self.github.mode == "off" else GateTipReads(self.github, self.rc, self.n)
        return {s.get("id") for s in GateStatusReads(reads, False).status_history(self.project.repo(), self.head)}

    def status_flow(self, url, record):
        """GATE_STATUS_CONTEXT on <H> for `record`, with the release checker as the one judge of its history
        (merge-gate.md step 6, item 4). Before any write, the history must already back the record (a status of the
        record's own second, or a failure since, never goes away: GATE_STATUS_NEW_HEAD). Then, waiting until two seconds
        past the record's time so that the first pending lands in a later second, pending, then success: mode off sets
        each with plain gh, waits until GitHub lists it, and judges the history after each (no success after a pending
        it does not back); mode on, the broker's gate-status does the same with its own copy of the reading, and the
        checker judges the history it leaves. Last, the whole history is judged as any later merge would see it.
        GateStatusProblem names what stops it."""
        recorded, errors = record.when, self.unknown + (GitHubError,)
        try:
            problems = self.status_problems(recorded, False)
        except errors as e:
            raise GateStatusProblem("its history could not be read (%s); nothing was set" % (str(e) or
                                                                                            e.__class__.__name__))
        if problems:
            raise GateStatusProblem("%s; nothing was set" % "; ".join(problems), new_head=True, nothing_set=True)
        PROGRESS.step("setting %s on %s" % (GATE_STATUS_CONTEXT, self.head[:12]))
        try:
            if self.github.mode != "off":
                try:
                    self.github.broker_gate_status(self.n, self.head, url)
                except GitHubError as e:
                    # Whether the head can still back a record is the checker's call, not the broker's words: the
                    # history read up to the record's time names what no later status undoes.
                    try:
                        lasting = self.status_problems(recorded, False)
                    except errors:
                        lasting = []
                    raise GateStatusProblem("%s%s" % (e, "; as the release checker reads the history: %s"
                                                      % "; ".join(lasting) if lasting else ""), new_head=bool(lasting))
            else:
                deadline = time.time() + GATE_STATUS_WAIT
                while time.time() < min(recorded.timestamp() + GATE_STATUS_LEAD, deadline):
                    time.sleep(0.5)
                for state, final in (("pending", False), ("success", True)):
                    sid = self.github.post_gate_status(self.head, state, url)
                    deadline = time.time() + GATE_STATUS_WAIT
                    while sid not in self.status_ids() and time.time() < deadline:
                        time.sleep(1)
                    if sid not in self.status_ids():
                        raise GateStatusProblem("GitHub does not list the %s status just set (id %d)" % (state, sid))
                    problems = self.status_problems(recorded, final)
                    if problems:
                        raise GateStatusProblem("%s%s" % ("; ".join(problems), "" if final else
                                                          "; success was not set"), new_head=True)
            problems = self.status_problems(recorded, True)
        except GateStatusProblem:
            raise
        except errors as e:
            raise GateStatusProblem(str(e) or e.__class__.__name__)
        if problems:
            raise GateStatusProblem("; ".join(problems), new_head=True)

    def status_only(self):
        """factory gate <P> --status: the status for the gate record already on the pull request, nothing else. The
        latest trusted gate record must name <H> and <B> (origin's tip now) with result=pass, and no gate marker may
        stand after it; otherwise nothing is set (exit 2). Rules 1-5 are not judged again: the record says they
        passed, and a record that no longer holds (a new head, a moved default branch) is refused here. The status is
        set and judged as after --record (status_flow): a history that cannot back the record is exit 2 when nothing
        was set, exit 1 after a write."""
        gh, n = self.github, self.n
        records = self.trust.records(self.comments, "gate")
        if not records:
            raise Stop("#%d has no gate record by a person with write access; nothing was set: run factory gate %d "
                       "--record" % (n, n), 2)
        r = records[-1]
        if r.get("head") != self.head or r.get("base") != self.base or r.get("result") != "pass":
            raise Stop("the latest gate record on #%d (comment %s) is not a pass for head %s on %s at %s; nothing was "
                       "set: judge the pull request again with factory gate %d --record"
                       % (n, r.id, self.head, self.default, self.base, n), 2)
        if self.rc.contradicted(self.trust.markers(self.everywhere, "gate"), r, lambda marker: False):
            raise Stop("a gate marker stands after the latest gate record on #%d (comment %s), so it does not hold; "
                       "nothing was set (merge-gate.md step 6, Leave the records alone)" % (n, r.id), 2)
        url = "https://github.com/%s/pull/%d#issuecomment-%d" % (self.project.repo(), n, r.id)
        require_not_paused(self.project, gh)
        try:
            self.status_flow(url, r)
        except GateStatusProblem as e:
            raise Stop("the commit status %s on %s does not back the gate record %s: %s; %s" % (
                GATE_STATUS_CONTEXT, self.head, url, e.why, GATE_STATUS_NEW_HEAD if e.new_head else
                "run it again"), 2 if e.nothing_set else 1)
        say("set the commit status %s to success on %s, linking the gate record %s; its history backs it, as the "
            "release checker reads it" % (GATE_STATUS_CONTEXT, self.head, url))


class GateStatusProblem(Exception):
    """What stops GATE_STATUS_CONTEXT backing a gate record (GateRun.status_flow); `new_head` when the head's status
    history can no longer back any gate record of that head; `nothing_set` when it was found before any write (--status
    then exits 2, as for any record that does not hold)."""

    def __init__(self, why, new_head=False, nothing_set=False):
        Exception.__init__(self, why)
        self.why, self.new_head, self.nothing_set = why, new_head, nothing_set


class GateStatusReads:
    """The release checker's reads of one head (its GhReads, or GateTipReads in mode on), cut to GATE_STATUS_CONTEXT:
    no check runs, the context's own status history, and, with `final`, its own statuses of the combined status (none
    before a merge: the judgement then stops at the record). check_problems then reads that one context exactly as it
    reads every context of a merged head."""

    def __init__(self, reads, final):
        self.reads, self.final = reads, final

    def check_runs(self, repo, sha):
        return []

    def status_history(self, repo, sha):
        return [s for s in self.reads.status_history(repo, sha)
                if isinstance(s, dict) and s.get("context") == GATE_STATUS_CONTEXT]

    def combined_status(self, repo, sha):
        if not self.final:
            return {"state": "success", "total_count": 0}, []
        _, statuses = self.reads.combined_status(repo, sha)
        mine = [s for s in statuses if isinstance(s, dict) and s.get("context") == GATE_STATUS_CONTEXT]
        state = next((s.get("state") for s in mine if s.get("state") != "success"), "success")
        return {"state": state, "total_count": len(mine)}, mine


def gate_say(text):
    """say(), except that a line which would read as a record marker (from a check name, say) is withheld: nothing this
    tool prints may contradict a record."""
    say(text if not holds_marker(text) else "(a line that reads as a record marker was withheld)")


def cmd_gate(args):
    usage = COMMANDS["gate"][1]
    n, record, overrides, status = gate_args(args, usage)
    project = Project()
    github = GateGitHub(project)
    if record or status:
        require_not_paused(project, github)
    # Nothing here runs the release checker before prepare() has verified it against the default branch's copy: the
    # lines printed before then are fixed text, said without holds_marker().
    os.chdir(project.root)             # factory-release-check's git calls run in the current folder
    PROGRESS.step("reading pull request #%d" % n)
    pr = github.gate_pr(n)
    if pr["state"] != "OPEN":
        raise Stop("refused: pull request #%d is %s: the gate judges an open pull request; nothing was checked" %
                   (n, pr["state"].lower()), 3)
    if pr["draft"] and status:
        raise Stop("#%d is a draft, which a gate record never names; nothing was set" % n, 2)
    if pr["draft"]:
        say("%s: fail: #%d is a draft, so its CI run skips every job: mark it ready (gh pr ready %d) when the work "
            "is complete, which starts the real checks" % (GateRun.TITLES["2"], n, n))
        say("fail: rule 2")
        return 2
    run = GateRun(project, github, pr)
    run.prepare()
    gate_say("factory gate #%d: head %s, %s at %s" % (n, run.head, run.default, run.base))
    if status:
        run.status_only()
        return 0
    if not record:
        gate_running(project, n, False, overrides)      # before the rules, so the last line stays the verdict
    code = run.run()
    if code != 0 or not record:
        if record:
            note("factory gate: the gate did not pass; nothing was posted")
        return code
    gate_running(project, n, True, overrides)
    try:
        run.write_record()
    except GitHubError as e:           # a read before the post, or the post itself: set_status() handles the rest
        raise run.not_posted(str(e))
    return 0


# factory markers: the lead's pre-check of every open pull request after a merge that changes the release checker
# (merge-gate.md, "After a merge that changes the release checker"; factory-lead, after every merge). Once a checker
# change is on the default branch, every later gate judges with it, and the releases after the one that ships it prove
# with it, so a marker the new reading finds in another open pull request's description or comments refuses that pull
# request's gate, or its proof. This reads every open pull request (or the ones named) as rules 2-4 and step 6 of the
# gate read its markers, with the checker beside this file, which must be the default branch's own (verified_checker),
# and names each place to edit. Trust boundary: it reads the pull requests' text through gh or the broker and runs only
# the default branch's checker; it never fetches, checks out or runs anything from a pull request's branch, posts
# nothing and edits nothing. A finding is a warning to act on; no finding is not a pass of anything: the gate and the
# release still judge every record.

def marker_findings(rc, trust, head, comments, others):
    """[(where, why)]: each place on one pull request where the release checker reads a marker the gate refuses on
    the head `head`: a marker later than the latest review, evidence, validation or gate record that does not say what
    that record says (marker_agrees(), the gate's own test in rules 2-4 and step 6). A marker in the description or in
    a comment without a readable time counts as later than every record, so it is judged the same way against the
    record in force; only a gate marker there is named with no record, since step 6 refuses it whatever it says. A
    review, evidence or validation marker with no record of its kind to contradict yet is not named: the gate judges it
    once that record exists, and so does a later run of factory markers."""
    everywhere = comments + others
    found = []

    def add(marker, why):
        c = marker.comment
        where = c.get("where") or ("comment %s%s" % (_where_id(c), " (%s)" % c["html_url"] if isinstance(
            c.get("html_url"), str) and re.fullmatch(r"https://\S+", c["html_url"]) else ""))
        if (where, why) not in found:
            found.append((where, why))
    kinds = ("review", "evidence", "validation") + tuple(k for k in ("design", "screens") if k in rc.RECORD_KEYS) + (
        "gate",)
    for kind in kinds:
        a = "an" if kind == "evidence" else "a"
        markers = trust.markers(everywhere, kind)
        records = trust.records(comments, kind)
        if kind == "evidence":
            records = [r for r in records if r.get("head") == head and r.get("result") == "pass"]
        elif kind == "gate":
            records = [r for r in records if r.get("head") == head]
        if not records:
            for m in markers:
                if kind == "gate" and m.when == rc.FOREVER:
                    add(m, "a gate marker sits where it counts as later than every record (the description, or a "
                           "comment without a readable time), so no gate record could stand: edit it out, or write "
                           "the example in prose")
            continue
        r = records[-1]
        for m in markers:
            if m.after(r) and not marker_agrees(kind, m, r, head):     # a FOREVER marker is after every record
                place = ("in a place that counts as later than every record (the description, or a comment without a "
                         "readable time)" if m.when == rc.FOREVER else "later than the latest %s record" % kind)
                add(m, "%s %s marker %s does not say what the latest %s record (comment %s) says: edit it, or write "
                       "the example in prose" % (a, kind, place, kind, r.id))
    return found


def marker_agrees(kind, marker, record, head):
    """Whether a marker later than `record`, the latest record of its kind, says what it says, as the gate judges it:
    rule 3 for a review or a designer review (a clean merge review of the head or of the reviewed head), rule 2 for
    evidence (result=pass, for the head or for the record's tree), rule 4 for a validation (a passing validation of the
    head), rule 3 for a screens record (every screen captured, for the head or the captured head); a later gate marker
    never agrees (the release checker's step 1)."""
    if kind in ("review", "design"):
        return review_clean(marker, (head, record.get("head")))
    if kind == "screens":
        return screens_clean(marker, (head, record.get("head")))
    if kind == "evidence":
        return evidence_agrees(marker, head, record.get("tree"))
    if kind == "validation":
        return not gate_validation(marker.fields, head)
    return False


# factory markers --draft <file> and --posted <P> <comment>: a reviewer's check of its own review marker, before the
# comment is posted and after it is read back. The check is the release checker's own code, never a copy: the placement
# and the exact key set are header_record()'s (the comment's first line, or the line after a first-line `#` heading,
# which is where the gate and the release read a record that proves), the counts are its COUNT, the head its FULL_SHA,
# and the marker count is Trust.markers() (the loose reading, which is what a later gate reads). What this adds is the
# reason: header_record() answers "no record", and a reviewer needs to know which of the six usual slips it made.

REVIEW_VERDICTS = ("merge", "merge-after-fixes", "needs-rework")
REVIEW_COUNT_KEYS = ("p0", "p1", "p2", "p3", "human", "release_hold")
REVIEW_HYPHEN = re.compile(r"factory[\s_-]+review(?![a-z])", re.IGNORECASE)    # the tag with a hyphen, a space, an underscore
REVIEW_PROBE = ("<!-- factory:review head=%s verdict=merge p0=0 p1=0 p2=0 p3=0 human=0 release_hold=0 -->" % ("a" * 40))
# --design: the designer review's record (the design pack), which has the review's keys under its own tag.
DESIGN_HYPHEN = re.compile(r"factory[\s_-]+design(?![a-z])", re.IGNORECASE)
MARKER_NAMES = {"review": "review", "design": "designer review"}
MARKER_CHECK_NAMES = ("header_record", "RECORD", "RECORD_KEYS", "COUNT", "FULL_SHA", "LINE_BREAK", "LOOSE_MARKER", "Trust",
                      "loose", "escape", "parse_time")
POSTED_COMMENT = re.compile(r"(?:https://\S*#issuecomment-)?([1-9][0-9]{0,15})")


def local_default_branch(root):
    """The default branch's name as the checkout itself knows it (origin/HEAD, which a clone sets and `git remote
    set-head origin --auto` restores), with no GitHub read; None when it does not say."""
    try:
        name = git(root, "symbolic-ref", "-q", "--short", "refs/remotes/origin/HEAD")
    except Stop:
        return None
    name = name[len("origin/"):] if name.startswith("origin/") else None
    return name if branch_name(name) else None


FACTORY_REPO_CHECKER = "core/bin/factory-release-check"    # where the factory repo itself keeps the release checker
REMOTE_REPO = re.compile(r"(?:https://github\.com/|git@github\.com:|ssh://git@github\.com/)"
                         r"([A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+?)(?:\.git)?/?")


def in_factory_repo(root):
    """True when this tool runs from `<root>/core/bin`: the factory repo's own layout (a project keeps its copy in
    `.factory/bin`), where the release checker is `core/bin/factory-release-check` (merge-gate.md, Which checker
    judges)."""
    return os.path.realpath(HERE) == os.path.realpath(os.path.join(root, "core", "bin"))


def markers_checker(root, base, default, done):
    """verified_checker() for the markers modes: against the default branch's `.factory/bin/factory-release-check`, as
    the gate does; only when the default branch has none there and this tool runs from the factory repo's own
    core/bin, against its `core/bin/factory-release-check`. Either way the bytes beside this tool must equal the
    default branch's own copy before any of them run."""
    path = CHECKER_PATH
    if in_factory_repo(root):
        listing = git(root, "--no-replace-objects", "ls-tree", "-z", base, "--", CHECKER_PATH, raw=True,
                      what="%s at %s cannot be read" % (default, base[:12]))
        if not listing:
            path = FACTORY_REPO_CHECKER
    return verified_checker(root, base, default, done, path)


def use_remote_repo(project, any_checkout=False):
    """The factory repo has no factory.yaml: name its repository (owner/name) from origin's address, which must be a
    github.com one in the plain shape; anything else is refused, never guessed. A project with a factory.yaml, or a
    checkout whose tool is not at core/bin (unless `any_checkout`), keeps reading factory.yaml. Mode on never asks for
    the name (the broker reads the repository it registered), so a refusal waits until something asks:
    Project.config() says it."""
    if os.path.isfile(os.path.join(project.root, "factory.yaml")) or not (any_checkout or in_factory_repo(project.root)):
        return
    try:
        url = git(project.root, "config", "--get", "remote.origin.url", what="origin's address cannot be read")
    except Stop as e:
        project.no_repo = e.message
        return
    m = REMOTE_REPO.fullmatch(url)
    if m:
        project._config = {"project": {"repo": m.group(1)}}
    else:
        project.no_repo = "origin's address is not a github.com one in the plain shape"


def offline_checker(root, done):
    """The release checker for a check that reads no GitHub (--draft): run only after its bytes proved to be the default
    branch's own, as verified_checker() judges them, against origin/<default> as this checkout already has it (no
    fetch, so a checkout that is behind refuses rather than guesses). A checkout that cannot name or reach
    origin/<default> is refused, never trusted: the checker beside the tool is not run without that proof."""
    default = local_default_branch(root)
    if default is None:
        raise Stop("refused: this checkout does not name its default branch (origin/HEAD is not set), so the release "
                   "checker beside this tool cannot be compared with the default branch's copy and none of it was "
                   "run; run `git remote set-head origin --auto` with network once; %s" % done, 3)
    try:
        base = git(root, "rev-parse", "--verify", "-q", "origin/%s^{commit}" % default,
                   what="origin/%s cannot be read" % default)
    except Stop as e:
        raise Stop("refused: %s here, so the release checker beside this tool cannot be compared with %s's copy and "
                   "none of it was run; fetch origin once; %s" % (e.message, default, done), 3)
    return markers_checker(root, base, default, done)


def trusted_checker(project, github, done):
    """(checker, default branch, base commit) for a check that is merge-facing: the default branch fetched and
    confirmed to be origin's own, then the checker beside the tool compared with its copy there before any of it runs
    (verified_checker()). factory markers and factory markers --posted read records with exactly this."""
    os.chdir(project.root)
    default = github.default_branch()
    github.fetch_branch(default)
    base = git(project.root, "rev-parse", "--verify", "-q", "origin/%s^{commit}" % default,
               what="origin/%s cannot be read" % default)
    if github.heads().get(default) != base:
        raise Stop("origin/%s here (%s) is not origin's own %s after the fetch: it just moved, or the checkout's fetch "
                   "settings leave it out; run factory markers again" % (default, base[:12], default))
    return markers_checker(project.root, base, default, done), default, base


def marker_checker(rc):
    """`rc`, factory-release-check's module (the one grammar, already verified), after the names the check reads are
    shown to be there."""
    mod = rc
    for name in MARKER_CHECK_NAMES:
        if not hasattr(mod, name):
            raise Stop("factory-release-check next to factory lacks %s, which the review marker check reads records "
                       "with; restore the core files with factory update" % name)
    if "review" not in (getattr(mod, "RECORD_KEYS", None) or {}):
        raise Stop("factory-release-check next to factory does not know the review record; restore the core files "
                   "with factory update")
    return mod


def review_field_problems(rc, fields):
    """[why]: what the gate would refuse in the values of a review record that is well formed (rule 3 reads the verdict
    and p0, p1, p2 and human, the carry-over the head, the release step the hold count)."""
    found = []                              # a key that is absent is named by the caller as missing, not judged here
    if "head" in fields and not rc.FULL_SHA.fullmatch(fields["head"]):
        found.append("head=%s is not a full 40-character commit SHA (lower-case hex): the gate compares it with the "
                     "pull request's head, and a short one never matches" % rc.escape(fields["head"]))
    if "verdict" in fields and fields["verdict"] not in REVIEW_VERDICTS:
        found.append("verdict=%s is not one of %s" % (rc.escape(fields["verdict"]), ", ".join(REVIEW_VERDICTS)))
    for key in REVIEW_COUNT_KEYS:
        if key in fields and not rc.COUNT.fullmatch(fields[key]):
            found.append("%s=%s is not a whole number (write 0 for none): the gate reads only digits there" %
                         (key, rc.escape(fields[key])))
    return found


def odd_characters(text):
    """The characters of `text` that are not plain printable ASCII (or a tab), named, at most five kinds: the look-alikes
    and invisible characters that loose() reads as the plain ones and the strict reader does not."""
    seen = []
    for ch in text:
        if (ord(ch) > 126 or (ord(ch) < 32 and ch != "\t")) and ch not in seen:
            seen.append(ch)
    names = ["U+%04X %s" % (ord(ch), unicodedata.name(ch, "unnamed character")) for ch in seen[:5]]
    return ", ".join(names) + (" and more" if len(seen) > 5 else "")


def review_line_problems(rc, line, explained=False, kind="review"):
    """[why] for one line that mentions the review tag (or `kind`'s) but is not a record the checker reads: which part
    is wrong. `line` is the normalized reading; `explained` is set when the caller already named the characters that
    differ."""
    text = rc.loose(line).strip()
    found = []
    if not text.startswith("<!--") or not text.endswith("-->"):
        found.append("the marker line must be one HTML comment, opening with its opening mark and ending with its "
                     "closing mark, with nothing else on the line")
    body = re.sub(r"^<!--|-->$", "", text).strip()
    words = body.split()
    if not words or words[0] != "factory:" + kind:
        found.append("the tag must be spelled exactly as a lower-case factory, a colon, %s (the first word "
                     "after the opening mark)" % kind)
    words = words[1:]
    pairs = [w.split("=", 1) for w in words if "=" in w]
    stray = [w for w in words if "=" not in w]
    if stray:
        found.append("the marker holds a word that is not a key=value pair (%s)" % rc.escape(" ".join(stray)))
    keys = [k for k, _ in pairs]
    need = next(iter(rc.RECORD_KEYS[kind]))
    if len(keys) != len(set(keys)):
        found.append("a key is given twice")
    if need - set(keys):
        found.append("keys missing: %s (the gate reads every one of them)" % ", ".join(sorted(need - set(keys))))
    if set(keys) - need:
        found.append("keys the record does not have: %s" % rc.escape(", ".join(sorted(set(keys) - need))))
    found += review_field_problems(rc, dict(pairs))
    if re.search(r"\s{2,}|\t", text):
        found.append("keys are separated by exactly one space, with one space inside each end of the comment")
    if not found and not explained:
        found.append("the line is not exactly the marker of the comment format (single spaces, lower-case keys, "
                     "values of letters, digits and ._:/- only)")
    return found


def review_draft_problems(rc, body, kind="review"):
    """[why] a review comment `body` would not be read as a review record (or, with `kind` "design", a designer
    review's record) by the gate and the release checker, in the order a reviewer would fix them; empty when it would
    be."""
    found, name = [], MARKER_NAMES[kind]
    hyphen_tag = REVIEW_HYPHEN if kind == "review" else DESIGN_HYPHEN
    record = rc.header_record(body)
    if record is not None and record[0] != kind:
        found.append("the comment's marker line is a %s record, not a %s record" % (rc.escape(record[0]), name))
    elif record is not None:
        found += review_field_problems(rc, record[1])
    else:
        # The strict reader found no review record, so the draft is refused whatever follows. The normalized view
        # (loose()) is read only to say why, and below to find markers that contradict: it reads look-alike and
        # invisible characters as the plain ones, which the strict reader never does.
        lines = rc.loose(body).split("\n")
        raw_lines = rc.LINE_BREAK.split(body or "")
        same = len(raw_lines) == len(lines)
        at = [i for i, line in enumerate(lines) if any(m.group(1).lower() == kind for m in rc.LOOSE_MARKER.finditer(line))]
        hyphen = [i for i, line in enumerate(lines) if hyphen_tag.search(line) and "<!--" in line]
        if not at and hyphen:
            found.append("line %d spells the tag with a hyphen, a space or an underscore (the tag is factory, a colon, "
                         "%s): the gate reads no record there" % (hyphen[0] + 1, kind))
        elif not at:
            found.append("no %s marker: the comment has no line with the %s tag; the gate and the release "
                         "read only the first line (or the line after a first-line # heading), so a review without it "
                         "never counts" % (name, kind))
        else:
            line, raw = lines[at[0]], raw_lines[at[0]] if same else None
            shown = raw_lines if same else lines
            probe = "\n".join(shown[:at[0]] + [REVIEW_PROBE.replace("factory:review", "factory:" + kind)] +
                              shown[at[0] + 1:])
            if rc.header_record(probe) is None:
                found.append("the marker is on line %d: the release checker reads only the first line, or the line "
                             "right after a first-line # heading, so move it there" % (at[0] + 1))
            odd = odd_characters(raw if raw is not None else body)
            if odd:
                found.append("line %d holds characters the release checker does not read as the plain ones they look "
                             "like or as nothing (%s): the strict reader finds no record there, so retype the line in "
                             "plain ASCII" % (at[0] + 1, odd))
            if rc.header_record(raw if raw is not None else line) is None:
                found += review_line_problems(rc, line, bool(odd), kind)
        if not found:
            found.append("the release checker's strict reader finds no %s record in the comment's first line (or "
                         "the line after a first-line # heading): write the marker exactly as the comment format shows"
                         % name)
    kinds = ("review", "gate", "evidence", "validation") + tuple(k for k in ("design", "screens")
                                                                  if k in rc.RECORD_KEYS)
    counted = {k: len(rc.Trust.markers([{"body": body}], k)) for k in kinds}
    if counted[kind] > 1:
        found.append("the comment holds %d %s markers: write the others in prose, the gate reads each one" %
                     (counted[kind], name))
    for other in kinds:
        if other != kind and counted[other]:
            found.append("the comment holds a %s marker: it would read as a later record that contradicts the %s "
                         "record in force; describe it in words" % (other, other))
    return found


def review_posted_problems(rc, comment, writer, kind="review"):
    """[why] the posted comment (as GitHub gives it) would not count: the draft check on its text, then never edited
    (the time it was last updated is the time it was created), written by a User account that may write."""
    found = review_draft_problems(rc, comment.get("body"), kind)
    created, updated = rc.parse_time(comment.get("created_at")), comment.get("updated_at")
    if created is None:
        found.append("the comment has no readable creation time, so it never counts as a record")
    elif updated != comment.get("created_at"):
        found.append("the comment was edited after it was posted, so the release never takes it as proof: post one "
                     "new comment with the whole review and a correct marker, and never edit this one")
    user = comment.get("user") or {}
    login = user.get("login")
    if user.get("type") != "User" or not isinstance(login, str) or not login:
        found.append("the comment was not written by a User account, so it never counts as a record")
    elif not writer(login):
        found.append("the comment's author has no write, maintain or admin permission, so it never counts as a record")
    return found


def marker_kind(args):
    """(kind, the rest): --design right after --draft or --posted checks a designer review's record, else a review's."""
    if args[1:2] == ["--design"]:
        return "design", args[:1] + args[2:]
    return "review", args


def design_checker(rc, kind):
    """`rc`, after it is shown to know `kind`'s record (an older checker knows no design record)."""
    if kind not in rc.RECORD_KEYS:
        raise Stop("factory-release-check next to factory does not know the %s record; restore the core files with "
                   "factory update" % kind)
    return rc


def draft_marker_check(args, usage):
    """factory markers --draft [--design] <file>: 0 when the file would be read as a review record (a designer
    review's with --design), 2 with each reason when not."""
    kind, args = marker_kind(args)
    if len(args) != 2:
        raise Stop("unknown argument (not shown); usage: %s" % usage, 64)
    project = Project()
    # nothing of it ran before this
    rc = design_checker(marker_checker(offline_checker(project.root, "nothing was checked")), kind)
    try:
        with open(args[1], "rb") as f:
            body = f.read().decode("utf-8", "replace")
    except OSError:
        raise Stop("the draft file cannot be read (%s)" % short(args[1], 100))
    found = review_draft_problems(rc, body, kind)
    for why in found:
        gate_say("draft: %s" % why)
    gate_say("draft: fix it, then check it again before posting" if found else
             "draft: ok: the %s marker is where and what the gate and the release read" % MARKER_NAMES[kind])
    return 2 if found else 0


def posted_marker_check(args, usage):
    """factory markers --posted [--design] <P> <comment>: the draft check on the comment read back from pull request P,
    and that it was never edited. 0 when it counts, 2 with each reason when not, 1 when it could not be read."""
    kind, args = marker_kind(args)
    if len(args) != 3 or not re.fullmatch(r"#?[1-9][0-9]{0,9}", args[1]) or not POSTED_COMMENT.fullmatch(args[2]):
        raise Stop("unknown argument (not shown); usage: %s" % usage, 64)
    n, cid = int(args[1].lstrip("#")), int(POSTED_COMMENT.fullmatch(args[2]).group(1))
    project = Project()
    use_remote_repo(project)
    github = GateGitHub(project)
    # nothing of it ran before this
    rc = design_checker(marker_checker(trusted_checker(project, github, "nothing was read")[0]), kind)
    try:
        comments, _ = github.conversation(n, None)
        found = [c for c in comments if c.get("id") == cid]
        if not found:
            raise GitHubError("comment %d is not among the conversation comments of #%d (a formal review or an inline "
                              "comment never holds a record)" % (cid, n))
        problems = review_posted_problems(rc, found[0], github.writer, kind)
    except GitHubError as e:
        gate_say("cannot tell: %s" % (str(e) or e.__class__.__name__))
        return 1
    for why in problems:
        gate_say("#%d comment %d: %s" % (n, cid, why))
    gate_say("posted: post one new comment with the whole review and a correct marker; never edit this one" if problems else
             "posted: ok: comment %d on #%d is a %s record as the gate and the release read it"
             % (cid, n, MARKER_NAMES[kind]))
    return 2 if problems else 0


def markers_args(args, usage):
    numbers = []
    for a in args:
        if a in ("-h", "--help"):
            say(usage)
            raise Stop("", 0)
        if not re.fullmatch(r"#?[1-9][0-9]{0,9}", a) or int(a.lstrip("#")) in numbers:
            raise Stop("unknown argument (not shown); usage: %s" % usage, 64)
        numbers.append(int(a.lstrip("#")))
    return numbers


def cmd_markers(args):
    usage = COMMANDS["markers"][1]
    if args[:1] == ["--draft"]:
        return draft_marker_check(args, usage)
    if args[:1] == ["--posted"]:
        return posted_marker_check(args, usage)
    numbers = markers_args(args, usage)
    project = Project()
    github = GateGitHub(project)
    PROGRESS.step("checking the release checker against the default branch")
    rc, default, base = trusted_checker(project, github, "nothing was read")   # nothing of it ran before this
    if not numbers:
        numbers = github.open_prs()
    gate_say("factory markers: reading %d pull request%s with the release checker of %s at %s" % (
        len(numbers), "" if len(numbers) == 1 else "s", default, base))
    trust = rc.Trust(project.repo())
    trust.writer = github.writer
    edits = unknown = 0
    for k, n in enumerate(numbers, 1):
        PROGRESS.count("reading %d pull request%s" % (len(numbers), "" if len(numbers) == 1 else "s"), k, len(numbers))
        try:
            pr = github.gate_pr(n)
            if pr["state"] != "OPEN":
                gate_say("#%d: not read: it is %s" % (n, pr["state"].lower()))
                continue
            comments, others = github.conversation(n, pr["body"])
            found = marker_findings(rc, trust, pr["head"], comments, others)
        except (GitHubError, rc.Unverifiable, rc.GhError) as e:
            unknown += 1
            gate_say("#%d: cannot tell: %s" % (n, str(e) or e.__class__.__name__))
            continue
        if not found:
            gate_say("#%d: clean: no marker the release checker reads there contradicts a record" % n)
        for where, what in found:
            edits += 1
            gate_say("#%d: edit %s: %s" % (n, where, what))
    gate_say("edit: %d place%s to edit before the next gate" % (edits, "" if edits == 1 else "s") if edits else
             "cannot tell: %d pull request%s could not be read" % (unknown, "" if unknown == 1 else "s") if unknown else
             "clean")
    return 2 if edits else 1 if unknown else 0


# --- deploy (reference/deploy-contract.md: rules 4, 6 and 7, the store-app variant, How a recipe declares itself) --
# `factory deploy <target> <env>` runs what is sound today, a `runs_on: ci` recipe's workflows, and refuses the rest
# with a plain message that names what a person does instead. Its steps, in this order; each one that refuses changes
# nothing:
#   1. the arguments;
#   2. an approval: any `--approve` refuses here, before any file is read (a store environment's rollback refuses as
#      S4 first, which needs no read either). This command never passes an approval: a terminal does not prove a
#      person, so a person approves through the recipe's own documented path (a workflow's approve input on GitHub,
#      or their own `gh workflow run ... -f approve=<sha>`; a machine recipe's own command in their own terminal);
#   3. the target and the environment against the caller's factory.yaml, and the store check, store_refusal(): a store
#      target's rollback refuses (S4);
#   4. the emergency stop, require_not_paused(): nothing below runs while the factory is paused;
#   5. the trusted settings (deploy_settings()): factory.yaml and the recipe's manifest as GitHub's default branch holds
#      them, never the caller's working tree (below). The committed factory.yaml must name the caller's project.repo,
#      the target the same recipe. The manifest's safety fields are checked before an action is chosen (store a
#      boolean when present, runs_on ci or machine, actions a map of strings, secrets a list of names and places);
#   6. a `runs_on: machine` recipe: --status runs the fixed, read-only status verb (machine_status(), below), in
#      either agent-token mode; a deploy or rollback runs only in mode on, from the person's own terminal, as plan, a
#      sandboxed build, the contained secret phase and record (machine_deploy(), below); in mode off it refuses for
#      good, and a person runs the recipe's own command by hand (its README, Manual commands). No keychain item is
#      read: a recipe that lists secrets refuses every action;
#   7. a `runs_on: ci` recipe: deploy_ci().
#
# Where the settings come from, and git: every git call here runs with GIT_CONFIG_GLOBAL=/dev/null and
# GIT_CONFIG_NOSYSTEM=1 and no GIT_* variable of the caller's, so neither the account's nor the system's git
# configuration (includes, includeIf, url rewrites) steers it. Mode off fetches the default branch from the canonical
# URL https://github.com/<project.repo>.git (never `origin`) into a new private bare repository, with gh as the only
# credential helper. The repository is made fresh in every run, in a folder tempfile.mkdtemp makes exclusively (0700)
# in ~/.factory/deploy/, after every folder on the way was checked with lstat (private_folder()); it is never reused
# and removed at the end. That keeps out other accounts, and agents only while the agents' sandbox denies them writes
# to ~/.factory/deploy/, since they run as the same account. The first git call, which finds the checkout, runs in
# deploy's own environment too. Mode on keeps the broker's fetch into the checkout, which
# checks the remote itself, and then requires that the fetched origin/<branch> is the tip GitHub reports through the
# broker's ls-remote, and that the repository's own configuration holds no include, url rewrite or alternate object
# store. Either way every object read (the commit, each tree on the path, the file) is checked against its own hash
# (verified_file()), so an object planted in a shared object store cannot stand in for the real one.
#
# Which action (action_name()): a store target's `testflight` runs deploy and status, its `app-store` runs submit and
# status; any other target's `production` runs deploy, rollback and status, and its other environments have no action
# here (a preview starts from its pull request's label, as the recipe's README says). Nothing here asks a store to
# release a version: a store recipe has no action that does (S7), and no option here names one.
#
# How an action's command is filled (fill()): the manifest writes it with placeholders. `__FACTORY_TARGET__` and
# `__FACTORY_DEFAULT_BRANCH__` are rendered as factory-init renders them. A `<...>` value is named by the workflow input
# before it, `key=<...>` (reason, version). A part in `[...]` stays only when each of its values was given. Any other
# value, any word of the action that names an approval (written into the manifest, never given by a person here), or
# an action of another shape refuses.
#
# ci (deploy_ci()): each workflow start asks GitHub for the run it made (the dispatch endpoint's return_run_details,
# whose 200 answer carries workflow_run_id; gh's `workflow run` asks for it too from gh 2.87.0 and prints the run's
# link). Mode off calls the endpoint with `gh api`; mode on reads the run's link from the broker's workflow-dispatch,
# whose whole output must be that one link, https://github.com/<project.repo>/actions/runs/<id>, and nothing else.
# The run is followed by that id to its end (follow_run()), a run not yet visible waited for a bounded time; its
# conclusion is printed, and anything but success exits 1. When GitHub gives no run id (an older gh behind the
# broker, a server without the parameter), the run cannot be told from others: the command says it was started,
# names where to watch it, claims no result and exits 1. --status lists each workflow's latest run.
#
# Tools and environment: everything this subcommand runs (factory-pause, gh, the broker, git) gets an environment
# rebuilt from DEPLOY_PATH, the account's own home folder (from the user database, never $HOME), the git settings above
# and a few names kept by exact name (DEPLOY_ENV_KEEP; no GitHub token). The broker is the one in that home's
# ~/.factory/bin. The entry point (core/bin/factory) starts this subcommand's python3 from a fixed PATH too.
STORE_ROLLBACK = ("a store target has no rollback (deploy contract S4): no earlier build can be put back. Roll forward "
                  "instead: merge the fix through the gate and upload it to testflight with a higher version; when the "
                  "bad build reached the store, submit the fixed one (S7). Expiring a build, withdrawing a submission "
                  "or removing a version from sale is a person's, in the store's own tool. Nothing was run")
APPROVAL_REFUSED = ("factory deploy never passes an approval. A person approves through the recipe's own documented "
                    "path, in its README (.factory/recipes/<recipe>/README.md, Manual commands): for a workflow, its "
                    "approve input on GitHub (Actions, Run workflow) or your own gh workflow run with -f approve=<full "
                    "sha>; for a recipe that runs on the machine, its own command in your own terminal. Nothing was "
                    "read or run")
MACHINE_KEYED = ("the recipe lists secrets, and factory deploy runs no action of such a recipe that runs on the machine, "
                 "--status included: it reads no keychain item until a contained boundary for them exists (deploy "
                 "contract, rule 7). Run the recipe's own command by hand, as .factory/recipes/%s/README.md (Manual "
                 "commands) says. Nothing was run")
MACHINE_DRIFT = ("the recipe drifted from the installed core: %s on %s is not byte for byte the core's installed copy "
                 "that this command runs. Run factory update (a core change goes through the core's review). Nothing "
                 "was run")
# Where machine_status() finds the core's own installed copy of a recipe: <core>/recipes/<recipe>/, with <core> the
# folder above this file's bin/ (~/.factory for the machine's install, <project>/.factory for a project's) unless the
# tests set DEPLOY_CORE on the module. DEPLOY_LAUNCHCTL is where the ssh-agent's socket is asked for (macOS).
DEPLOY_CORE = None
DEPLOY_LAUNCHCTL = "/bin/launchctl"
ROLLBACK_REASON = "started with factory deploy --rollback"
# Everything this subcommand runs takes its tools from this PATH and its home folder from the user database, and git
# reaches the default branch at DEPLOY_REMOTE (the canonical URL). The tests set these on the module (never through an
# argument or the environment).
DEPLOY_PATH = "/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin"
DEPLOY_HOME = None
DEPLOY_REMOTE = "https://github.com/%s.git"
DEPLOY_ENV_KEEP = (
    "USER", "LOGNAME", "TERM", "TZ", "LANG", "LC_ALL", "LC_CTYPE", "LC_COLLATE", "LC_MESSAGES", "LC_MONETARY",
    "LC_NUMERIC", "LC_TIME", "LC_ADDRESS", "LC_IDENTIFICATION", "LC_MEASUREMENT", "LC_NAME", "LC_PAPER", "LC_TELEPHONE",
)
# Following a started run: a run GitHub does not show yet is looked for up to FIND_TRIES times FIND_WAIT seconds apart;
# then a look every FOLLOW_WAIT seconds for at most FOLLOW_LIMIT seconds.
FIND_TRIES, FIND_WAIT = 30, 3.0
FOLLOW_WAIT, FOLLOW_LIMIT = 15.0, 6 * 3600
RUN_STATUSES = ("requested", "queued", "pending", "waiting", "in_progress", "completed")
RUN_CONCLUSIONS = ("success", "failure", "neutral", "cancelled", "skipped", "timed_out", "action_required", "stale",
                   "startup_failure")
VERSION_ARG = re.compile(r"[A-Za-z0-9][A-Za-z0-9._-]{0,99}")
ACTION_TOKEN = re.compile(r"\[|\]|(?:[^\s\[\]<]+|<[^>]*>)+")
PLACEHOLDER = re.compile(r"<[^<>]*>")
WORKFLOW_FILE = re.compile(r"[A-Za-z0-9._-]{1,100}\.ya?ml")
WORKFLOW_INPUT = re.compile(r"([A-Za-z_][A-Za-z0-9_-]{0,63})=([\x20-\x7e]{0,1024})")
SECRET_NAME = re.compile(r"[A-Z][A-Z0-9_]{0,63}")
RUN_TIME = re.compile(r"[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}Z")
RUN_LINK = re.compile(r"https://github\.com/([A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+)/actions/runs/([1-9][0-9]{0,19})")
CI_SLOTS = {"reason": "reason", "version": "version"}
# The repository configuration that may steer where git reads from: refused in the checkout mode on reads.
UNSAFE_GIT_KEY = re.compile(r"(include|includeif)\..*|url\..*\.(insteadof|pushinsteadof)|core\.alternaterefs.*|"
                            r"extensions\.partialclone|remote\..*\.promisor", re.IGNORECASE)


def store_refusal(env, store, action):
    """The refusal for this action on this environment, or None. `store` is recipe_store()'s answer.

    How it knows a store target: the environment's name alone (testflight or app-store, which only a store recipe has)
    or `store: true` in the recipe's manifest, read by factory-doctor's recipe_store(). Either one is enough, and
    neither can turn a store target into a plain one: a manifest that says false, or cannot be read, still leaves a
    store environment's name refused for a rollback."""
    if action == "rollback" and (env in _doctor.STORE_ENVS or store is True):
        return STORE_ROLLBACK
    return None


def deploy_args(args, usage):
    """(target, env, action, version, approve): action is deploy, rollback or status; version the version a rollback
    restores, or None; approve True when --approve was given (it always refuses, whatever follows it)."""
    names, action, version, approve, i = [], "deploy", None, False, 0
    while i < len(args):
        a = args[i]
        if a == "--approve" or a.startswith("--approve="):
            approve = True
            if a == "--approve" and i + 1 < len(args) and not args[i + 1].startswith("-"):
                i += 1                                                   # the SHA, never used
        elif a in ("--rollback", "--status"):
            if action != "deploy":
                raise Stop("--rollback and --status are one at a time; usage: %s" % usage, 64)
            action = a[2:]
            if a == "--rollback" and i + 1 < len(args) and not args[i + 1].startswith("-") and len(names) >= 2:
                if not VERSION_ARG.fullmatch(args[i + 1]):
                    raise Stop("the version to restore is a version id or a full SHA (letters, digits, '.', '_' and "
                               "'-'); usage: %s" % usage, 64)
                version = args[i + 1]
                i += 1
        elif a.startswith("-") or len(names) >= 2:
            raise Stop("unknown argument (not shown); usage: %s" % usage, 64)
        else:
            names.append(a)
        i += 1
    if len(names) != 2:
        raise Stop("needs a target and an environment; usage: %s" % usage, 64)
    return names[0], names[1], action, version, approve


def deploy_home():
    if DEPLOY_HOME is not None:
        return DEPLOY_HOME
    import pwd
    return pwd.getpwuid(os.getuid()).pw_dir


def deploy_env():
    """The environment of everything this subcommand runs: DEPLOY_PATH, the account's home, git with no global or
    system configuration and no prompt, and DEPLOY_ENV_KEEP."""
    env = {k: os.environ[k] for k in DEPLOY_ENV_KEEP if k in os.environ}
    env.update(PATH=DEPLOY_PATH, HOME=deploy_home(), GIT_CONFIG_GLOBAL=os.devnull, GIT_CONFIG_NOSYSTEM="1",
               GIT_TERMINAL_PROMPT="0")
    return env


def deploy_broker():
    """The broker installed in the account's own ~/.factory/bin, or None (never one found through the caller's PATH)."""
    p = os.path.join(deploy_home(), ".factory", "bin", "factory-github")
    return p if os.path.isfile(p) and os.access(p, os.X_OK) else None


def folder_problem(path, own):
    """Why `path` may not hold deploy's private files, or None: it must be a real folder (lstat: never a link) that no
    one else can change. `own`: it must belong to this account and be writable by it alone; otherwise (a folder above
    the account's home) it may belong to root too, and be writable by group or others only when it is sticky and
    root's (so no one can rename what is inside)."""
    try:
        st = os.lstat(path)
    except OSError:
        return "%s cannot be read" % path
    if stat.S_ISLNK(st.st_mode):
        return "%s is a link" % path
    if not stat.S_ISDIR(st.st_mode):
        return "%s is not a folder" % path
    uid = os.getuid()
    shared = st.st_mode & (stat.S_IWGRP | stat.S_IWOTH)
    if own and (st.st_uid != uid or shared):
        return "%s is not this account's alone (owner or group/other write)" % path
    if not own and (st.st_uid not in (0, uid) or shared and not (st.st_mode & stat.S_ISVTX and st.st_uid == 0)):
        return "%s can be changed by another account" % path
    return None


def home_folder(names, what):
    """<home>/<names...>, after checking every folder on the way (folder_problem): the home and each folder below it
    are this account's alone, and those above it cannot be changed by another account. A missing folder below the home
    is made 0700. `what` names the folder in messages."""
    home = os.path.normpath(deploy_home())
    if not os.path.isabs(home):
        raise Stop("the account's home folder is not an absolute path; nothing was run", 1)
    above, parts = os.path.dirname(home), []
    while True:
        parts.append(above)
        if os.path.dirname(above) == above:
            break
        above = os.path.dirname(above)
    for p in parts:
        problem = folder_problem(p, own=False)
        if problem:
            raise Stop("%s is not safe: %s; nothing was run" % (what, problem), 1)
    path = home
    for name in ("",) + tuple(names):
        path = os.path.join(path, name) if name else path
        if name:
            try:
                os.mkdir(path, 0o700)
            except FileExistsError:
                pass
            except OSError:
                raise Stop("%s %s cannot be made; nothing was run" % (what, path), 1)
        problem = folder_problem(path, own=True)
        if problem:
            raise Stop("%s is not safe: %s; nothing was run" % (what, problem), 1)
    return path


def private_folder():
    """A new folder, mode 0700, made exclusively (tempfile.mkdtemp) in ~/.factory/deploy/ under the account's home,
    after checking every folder on the way (home_folder). This keeps out other accounts, and agents only while the
    agents' sandbox denies them writes to ~/.factory/deploy/ (they run as this account)."""
    path = home_folder((".factory", "deploy"), "deploy's private folder")
    work = tempfile.mkdtemp(prefix="settings-", dir=path)
    problem = folder_problem(work, own=True)
    if problem or os.lstat(work).st_mode & 0o077:
        raise Stop("deploy's private folder is not safe: %s; nothing was run" % (problem or "%s is open to others"
                                                                               % work), 1)
    return work


def deploy_target(config, target, env, where):
    """The target's entry in a parsed factory.yaml, with the environment checked; `where` names the file in messages."""
    deploy = config.get("deploy")
    t = deploy.get(target) if isinstance(deploy, dict) else None
    if not isinstance(t, dict) or not isinstance(t.get("recipe"), str):
        raise Stop("%s has no deploy target by that name (not shown); run factory doctor" % where, 1)
    envs = t.get("environments")
    if not isinstance(envs, dict) or env not in envs:
        raise Stop("deploy target %s has no environment by that name (not shown) in %s" % (target, where), 1)
    return t


def manifest_problem(manifest):
    """Why a recipe manifest's safety fields cannot be trusted to choose an action, or None."""
    if not isinstance(manifest, dict):
        return manifest if isinstance(manifest, str) else "it is not a map"
    if "store" in manifest and manifest["store"] is not True and manifest["store"] is not False:
        return "its store is not true or false"
    if manifest.get("runs_on") not in ("ci", "machine"):
        return "its runs_on is not ci or machine"
    actions = manifest.get("actions")
    if not isinstance(actions, dict) or not actions or \
            any(not isinstance(k, str) or not isinstance(v, str) for k, v in actions.items()):
        return "its actions are not a map of commands"
    listed = manifest.get("secrets", [])
    if not isinstance(listed, list) or any(
            not isinstance(s, dict) or not isinstance(s.get("name"), str) or not SECRET_NAME.fullmatch(s["name"])
            or s.get("where") not in ("github-actions", "keychain") for s in listed):
        return "its secrets are not a list of names with where github-actions or keychain"
    return None


def _command(argv, cwd, what, timeout=GH_TIMEOUT, raw=False):
    """Runs one tool outside the GitHub class (git) in deploy_env(): its output (bytes with raw), or an error."""
    try:
        p = subprocess.run(argv, cwd=cwd, env=deploy_env(), stdin=subprocess.DEVNULL, stdout=subprocess.PIPE,
                           stderr=subprocess.PIPE, timeout=timeout)
    except FileNotFoundError:
        raise GitHubError("%s: %s is not installed" % (what, argv[0]))
    except subprocess.TimeoutExpired:
        raise NoAnswer("%s: no answer within %d seconds" % (what, timeout))
    except (OSError, subprocess.SubprocessError):
        raise GitHubError("%s: the command did not finish" % what)
    if p.returncode != 0:
        raise GitHubError("%s failed (%s exit %d: %s)" % (what, os.path.basename(argv[0]), p.returncode,
                                                         short(p.stderr.decode("utf-8", "replace"))))
    return p.stdout if raw else p.stdout.decode("utf-8", "replace")


def verified_object(repo, sha, kind, algo, what):
    """The raw content of one git object, after checking that it hashes to its name."""
    data = _command(["git", "cat-file", kind, sha], repo, what, raw=True)
    if hashlib.new(algo, b"%s %d\0" % (kind.encode(), len(data)) + data).hexdigest() != sha:
        raise Stop("%s: git object %s does not match its own name; nothing was run" % (what, sha[:12]), 1)
    return data


def verified_file(repo, commit, rel, algo, what):
    """The bytes of `rel` at `commit`, every object on the way checked against its hash; None when the path is not a
    regular file there (missing, a link, a submodule, or a link or file on the way)."""
    size = hashlib.new(algo).digest_size
    head = verified_object(repo, commit, "commit", algo, what).split(b"\n", 1)[0]
    if not head.startswith(b"tree ") or len(head) != 5 + 2 * size:
        raise Stop("%s: commit %s has no tree line; nothing was run" % (what, commit[:12]), 1)
    sha = head[5:].decode("ascii")
    parts = rel.split("/")
    for i, part in enumerate(parts):
        data, entries, at = verified_object(repo, sha, "tree", algo, what), {}, 0
        while at < len(data):
            sp, nul = data.index(b" ", at), data.index(b"\0", at)
            entries[data[sp + 1:nul].decode("utf-8", "surrogateescape")] = (data[at:sp], data[nul + 1:nul + 1 + size])
            at = nul + 1 + size
        found = entries.get(part)
        if found is None:
            return None
        mode, sha = found[0], found[1].hex()
        if i < len(parts) - 1 and mode != b"40000":
            return None
    if mode not in (b"100644", b"100755"):
        return None
    return verified_object(repo, sha, "blob", algo, what)


def local_git_problem(root):
    """Why the checkout's own git configuration or object store could steer what git reads, or None."""
    names = _command(["git", "config", "--list", "--name-only"], root, "reading the checkout's git configuration")
    for name in names.splitlines():
        if UNSAFE_GIT_KEY.fullmatch(name.strip()):
            return "its git configuration sets %s" % name.strip().split(".")[0]
    alternates = _command(["git", "rev-parse", "--git-path", "objects/info/alternates"], root,
                          "reading the checkout's git folders").strip()
    if os.path.lexists(alternates if os.path.isabs(alternates) else os.path.join(root, alternates)):
        return "its object store borrows objects from another (objects/info/alternates)"
    return None


def deploy_settings(project, github, target, env, recipe, work, tip=None):
    """(branch, target entry, manifest) as GitHub's default branch holds them (the section's comment says how), with
    the repository bound and the manifest's safety fields checked. `work` is a private folder for the reads. `tip`, a
    dict when given, gets the repository, commit and object format the reads used, for more verified reads while `work`
    exists."""
    what = "%s %s" % (target, env)
    PROGRESS.step("reading the deploy settings from the default branch")
    repo = project.repo()
    branch = github.default_branch()
    if github.mode == "off":
        url = DEPLOY_REMOTE.replace("%s", repo)
        source = os.path.join(work, "default.git")
        if os.path.lexists(source):
            raise Stop("%s: the private repository's folder already exists, so it is not fresh; nothing was run"
                       % what, 1)
        _command(["git", "init", "--quiet", "--bare", source], work, "making a private repository")
        _command(["git", "-c", "credential.helper=", "-c", "credential.helper=!gh auth git-credential", "fetch",
                  "--quiet", "--no-tags", "--depth=1", url, "+refs/heads/%s:refs/heads/%s" % (branch, branch)],
                 source, "fetching %s from %s" % (branch, url))
        commit = _command(["git", "rev-parse", "--verify", "refs/heads/%s^{commit}" % branch], source,
                          "reading the fetched %s" % branch).strip()
    else:
        source = project.root
        ref = github.default_ref()                                       # the broker's fetch
        listed = github._run([], ["ls-remote"], "reading GitHub's branches")
        tips = [ln.split("\t")[0] for ln in listed.splitlines() if ln.endswith("\trefs/heads/%s" % branch)]
        commit = _command(["git", "rev-parse", "--verify", ref + "^{commit}"], source, "reading %s" % ref).strip()
        if len(tips) != 1 or tips[0] != commit:
            raise Stop("%s: %s in the checkout is not the tip GitHub reports for %s; nothing was run"
                       % (what, ref, branch), 1)
        problem = local_git_problem(source)
        if problem:
            raise Stop("%s: the checkout cannot be read safely: %s; nothing was run" % (what, problem), 1)
    if not SHA.fullmatch(commit):
        raise Stop("%s: %s cannot be read after the fetch; nothing was run" % (what, branch), 1)
    algo = _command(["git", "rev-parse", "--show-object-format"], source, "reading the object format").strip()
    if algo not in ("sha1", "sha256"):
        raise Stop("%s: the repository's object format is not one this command checks; nothing was run" % what, 1)
    folder = os.path.join(work, "settings")
    os.mkdir(folder, 0o700)
    text = verified_file(source, commit, "factory.yaml", algo, what)
    if text is None:
        raise Stop("%s: %s has no factory.yaml; nothing was run" % (what, branch), 1)
    with open(os.path.join(folder, "factory.yaml"), "wb") as f:
        f.write(text)
    trusted = Project(folder)
    if trusted.repo() != repo:
        raise Stop("%s: factory.yaml on %s names another repository than your checkout does; nothing was run"
                   % (what, branch), 1)
    t = deploy_target(trusted.config(), target, env, "factory.yaml on %s" % branch)
    if t["recipe"] != recipe:
        raise Stop("%s: the target's recipe on %s is not the one your checkout names; update your checkout. Nothing "
                   "was run" % (what, branch), 1)
    manifest = None
    if _doctor.RECIPE_NAME.fullmatch(recipe):
        text = verified_file(source, commit, ".factory/recipes/%s/recipe.yaml" % recipe, algo, what)
        if text is not None:
            os.makedirs(os.path.join(folder, ".factory", "recipes", recipe))
            with open(os.path.join(folder, ".factory", "recipes", recipe, "recipe.yaml"), "wb") as f:
                f.write(text)
            manifest = _doctor.recipe_manifest(folder, recipe)
    problem = manifest_problem(manifest if manifest is not None else "its manifest is not on %s" % branch)
    if problem:
        raise Stop("%s: the recipe's manifest on %s cannot be trusted (%s); run factory doctor. Nothing was run"
                   % (what, branch, problem), 1)
    if tip is not None:
        tip.update(source=source, commit=commit, algo=algo, branch=branch,
                   ref=None if github.mode == "off" else ref)
    return branch, t, manifest


def action_name(target, env, store, action):
    """The manifest's action for this environment and option (the section's comment lists them)."""
    where = "%s %s" % (target, env)
    if store is True or env in _doctor.STORE_ENVS:
        names = {"testflight": {"deploy": "deploy", "status": "status"},
                 "app-store": {"deploy": "submit", "status": "status"}}
        if env not in names or action not in names[env]:
            raise Stop("%s: a store target's actions serve testflight and app-store only (deploy contract S1). "
                       "Nothing was run" % where, 1)
        return names[env][action]
    if env != "production":
        raise Stop("%s: the recipe's actions serve production only; a preview starts from its pull request's label "
                   "(the recipe's README, Manual commands). Nothing was run" % where, 1)
    return action


def action_tokens(text, what):
    """The words of one manifest command: `<...>` values (spaces inside) and `[`/`]` are words of their own."""
    tokens = ACTION_TOKEN.findall(text)
    if not tokens or "".join(tokens).replace(" ", "") != "".join(text.split()):
        raise Stop("%s: the recipe's action cannot be read; nothing was run" % what, 1)
    if any("approv" in t.lower() for t in tokens):
        raise Stop("%s: the recipe's action carries an approval, and factory deploy never passes one; nothing was run"
                   % what, 1)
    return tokens


def fill(tokens, slot_of, values, what):
    """The words with every `<...>` value filled (the section's comment says how); returns (words, slots used)."""
    out, used, group, group_used, drop = [], set(), None, set(), False
    for i, tok in enumerate(tokens):
        if tok == "[":
            if group is not None:
                raise Stop("%s: the recipe's action nests [ ]; nothing was run" % what, 1)
            group, group_used, drop = [], set(), False
            continue
        if tok == "]":
            if group is None:
                raise Stop("%s: the recipe's action has a ] without [; nothing was run" % what, 1)
            if not drop:
                out.extend(group)
                used |= group_used
            group = None
            continue
        if PLACEHOLDER.search(tok):
            slot = slot_of(tokens, i, tok)
            if slot is None or PLACEHOLDER.sub("", tok, count=1) != PLACEHOLDER.sub("", tok):
                raise Stop("%s: the recipe's action has a value this command cannot fill; nothing was run" % what, 1)
            value = values.get(slot)
            if value is None:
                if group is None:
                    raise Stop("%s: the recipe's action needs a %s, which this command was not given; nothing was run"
                               % (what, slot), 1)
                drop = True
                continue
            (used if group is None else group_used).add(slot)
            tok = PLACEHOLDER.sub(lambda m: value, tok)
        (out if group is None else group).append(tok)
    if group is not None:
        raise Stop("%s: the recipe's action has a [ without ]; nothing was run" % what, 1)
    return out, used


def ci_slot(tokens, i, tok):
    key = tok.split("=", 1)[0] if "=" in tok and PLACEHOLDER.fullmatch(tok.split("=", 1)[1]) else None
    return CI_SLOTS.get(key)


def manifest_action(manifest, name, what):
    text = manifest["actions"].get(name)
    if not isinstance(text, str) or not text.strip():
        raise Stop("%s: the recipe's manifest has no %s action; nothing was run" % (what, name), 1)
    return text


def render_words(words, target, branch, what):
    out = [w.replace("__FACTORY_TARGET__", target).replace("__FACTORY_DEFAULT_BRANCH__", branch) for w in words]
    if any("__FACTORY_" in w for w in out):
        raise Stop("%s: the recipe's action has a placeholder this command cannot render; nothing was run" % what, 1)
    return out


def ci_steps(text, target, branch, values, what):
    """The steps of a ci action: ("dispatch", workflow file, [name=value, ...]) or ("runs", workflow file)."""
    steps, used = [], set()
    for part in text.split(";"):
        words, u = fill(action_tokens(part, what), ci_slot, values, what)
        used |= u
        w = render_words(words, target, branch, what)
        if w[:3] == ["gh", "workflow", "run"] and len(w) >= 6 and WORKFLOW_FILE.fullmatch(w[3]) and \
                w[4:6] == ["--ref", branch] and len(w) % 2 == 0 and \
                all(f == "-f" and WORKFLOW_INPUT.fullmatch(x) for f, x in zip(w[6::2], w[7::2])):
            steps.append(("dispatch", w[3], w[7::2]))
        elif len(w) == 7 and w[:4] == ["gh", "run", "list", "--workflow"] and WORKFLOW_FILE.fullmatch(w[4]) and \
                w[5:] == ["--limit", "1"]:
            steps.append(("runs", w[4]))
        else:
            raise Stop("%s: the recipe's action is not a workflow start or a run list this command runs; nothing was "
                       "run" % what, 1)
    return steps, used


def checked_run(r, what):
    """A workflow run from gh or the broker, its fields checked: an unexpected shape or value refuses."""
    if not isinstance(r, dict) or not _int(r.get("databaseId")) or r["databaseId"] <= 0:
        raise GitHubError("%s: a run without a valid id in the answer" % what)
    status, conclusion = r.get("status"), r.get("conclusion")
    if status not in RUN_STATUSES:
        raise GitHubError("%s: run %d has a status this command does not know" % (what, r["databaseId"]))
    if status == "completed" and conclusion not in RUN_CONCLUSIONS:
        raise GitHubError("%s: run %d is completed without a known conclusion" % (what, r["databaseId"]))
    if status != "completed" and conclusion not in (None, ""):
        raise GitHubError("%s: run %d is not completed but has a conclusion" % (what, r["databaseId"]))
    url = r.get("url")
    if not isinstance(url, str) or not url.startswith("https://") or CONTROL.search(url):
        raise GitHubError("%s: run %d has no valid link" % (what, r["databaseId"]))
    return r


def show_runs(github, workflow):
    what = "reading the latest run of %s" % workflow
    runs = github._json(["gh", "run", "list", "-R", str(github.repo), "--workflow", workflow, "--limit", "1", "--json",
                         "databaseId,status,conclusion,headSha,createdAt,url"],
                        ["run-list", "--workflow", workflow, "--limit", "1"], what)
    if not isinstance(runs, list) or len(runs) > 1:
        raise GitHubError("%s: the answer is not a list of at most one run" % what)
    if not runs:
        say("%s: no run yet" % workflow)
        return
    r = checked_run(runs[0], what)
    if not isinstance(r.get("headSha"), str) or not SHA.fullmatch(r["headSha"]) or \
            not isinstance(r.get("createdAt"), str) or not RUN_TIME.fullmatch(r["createdAt"]):
        raise GitHubError("%s: run %d has no full commit or creation time" % (what, r["databaseId"]))
    say("%s: run %d %s%s, commit %s, started %s, %s" % (
        workflow, r["databaseId"], r["status"], "/" + r["conclusion"] if r["status"] == "completed" else "",
        r["headSha"][:12], r["createdAt"], r["url"]))


def dispatch(github, repo, workflow, branch, inputs, what):
    """Starts the workflow and returns the id of the run GitHub made for this start, or None when GitHub gave none."""
    if github.mode == "off":
        out = github._run(["gh", "api", "--method", "POST", "repos/%s/actions/workflows/%s/dispatches" % (repo, workflow),
                           "-f", "ref=%s" % branch, "-F", "return_run_details=true"] +
                          [a for x in inputs for a in ("-f", "inputs[%s]=%s" % tuple(x.split("=", 1)))], [], what)
        if not out.strip():
            return None
        try:
            answer = json_total(out)
        except ValueError:
            raise GitHubError("%s: the answer is not JSON" % what)
        rid = answer.get("workflow_run_id") if isinstance(answer, dict) else None
        if not _int(rid) or rid <= 0:
            raise GitHubError("%s: the answer has no valid workflow_run_id" % what)
        return rid
    out = github._run([], ["workflow-dispatch", workflow, "--ref", branch] +
                      [a for x in inputs for a in ("--input", x)], what)
    if not out:
        return None                                  # an older gh prints nothing: no run id
    lines = out[:-1].split("\n") if out.endswith("\n") else out.split("\n")
    m = RUN_LINK.fullmatch(lines[0]) if len(lines) == 1 else None
    if not m or m.group(1).lower() != repo.lower():
        raise Stop("%s: the start's answer is not exactly one link to a run of %s, so its run cannot be told; no "
                   "result is claimed. It was started" % (what, repo), 1)
    return int(m.group(2))


def follow_run(github, workflow, rid):
    """Follows run `rid` to its end, waiting a bounded time for GitHub to show it; returns (conclusion, link)."""
    what = "following run %d of %s" % (rid, workflow)
    seen, started, misses = None, time.time(), 0
    while True:
        try:
            r = github._json(["gh", "run", "view", str(rid), "-R", str(github.repo), "--json",
                              "databaseId,status,conclusion,url"], ["run-view", str(rid)], what)
        except GitHubError:
            if seen is not None or misses + 1 >= FIND_TRIES:
                raise
            misses += 1
            time.sleep(FIND_WAIT)
            continue
        r = checked_run(r, what)
        if r["databaseId"] != rid:
            raise GitHubError("%s: the answer is about another run" % what)
        if r["status"] != seen:
            seen = r["status"]
            say("run %d of %s: %s%s" % (rid, workflow, seen, "/" + r["conclusion"] if seen == "completed" else ""))
            sys.stdout.flush()
        if seen == "completed":
            return r["conclusion"], r["url"]
        PROGRESS.step("waiting for run %d of %s (%s, %d seconds so far)" % (rid, workflow, seen, time.time() - started))
        if time.time() - started > FOLLOW_LIMIT:
            raise Stop("%s: still %s after %d seconds; follow it at %s" % (what, seen, FOLLOW_LIMIT, r["url"]), 1)
        time.sleep(FOLLOW_WAIT)


def deploy_ci(project, github, target, env, branch, recipe, manifest, store, action, version):
    what = "%s %s" % (target, env)
    name = action_name(target, env, store, action)
    values = {"version": version, "reason": ROLLBACK_REASON if action == "rollback" else None}
    steps, used = ci_steps(manifest_action(manifest, name, what), target, branch, values, what)
    if version is not None and "version" not in used:
        raise Stop("%s: the recipe's action has no place for a version; nothing was run" % what, 1)
    say("%s: the %s action of %s, on %s" % (what, name, recipe, branch))
    for step in steps:
        if step[0] == "runs":
            show_runs(github, step[1])
            continue
        workflow, inputs = step[1], step[2]
        rid = dispatch(github, project.repo(), workflow, branch, inputs, "starting %s" % workflow)
        say("started %s on %s%s" % (workflow, branch, "" if rid is None else ": https://github.com/%s/actions/runs/%d"
                                    % (project.repo(), rid)))
        sys.stdout.flush()
        if rid is None:
            raise Stop("%s: GitHub gave no run id for this start of %s, so its run cannot be told from others and no "
                       "result is claimed; watch it at https://github.com/%s/actions/workflows/%s" % (
                           what, workflow, project.repo(), workflow), 1)
        conclusion, url = follow_run(github, workflow, rid)
        if conclusion != "success":
            raise Stop("%s: run %d of %s ended %s: %s" % (what, rid, workflow, conclusion, url), 1)
        say("%s: success (a held run ends green too: its summary and the held issue say so): %s" % (workflow, url))
    return 0


# --- the contained output boundary (deploy contract rule 7, step 1) ---------------------------------------------------
#
# run_contained() runs one action that may hold a secret and shows the agent nothing the action printed. The action's
# stdout and stderr go to a log this function opens itself, in a folder the agents' sandbox cannot read (the isolation
# check's log-folder canary proves it for the project's settings); its stdin is /dev/null. The action may write one
# result line on fd 3. The agent sees one fixed line, filled only from this function's own inputs and that result once
# checked, and a heartbeat from this function's own clock. Replacing secret values in the output is not such a
# boundary: fragments, values split across lines and encodings pass.
#
# What it stops: accidental and third-party disclosure (a tool that echoes a token, verbose logs, an environment dump,
# a stack trace, or any fragment or encoding of these). What it cannot stop: code that holds the secret and means to
# send it somewhere, so what runs inside it must be core-reviewed code. What still reaches the agent: the outcome word
# (a few bits per run), the exit code, how long it ran (the heartbeat), and whatever the action does to its target.
# It reads no keychain item. Two kinds of machine action run through it. A machine deploy's or rollback's secret phase
# (machine_deploy(), action deploy or rollback) runs with the result line above, under the sandbox profile its caller
# gives (`sandbox`); the isolation check's apply probe (cmd_apply_probe(), action apply-probe, outcome pass or fail)
# runs the same way, so that it proves that launch path. The read-only status verb (action "status") differs: there stdout is not the log's but a private file of the run's, and once the action has ended it goes to
# the log whole and is re-parsed against the status schema (contained_status()). Only the schema's fields reach the
# agent, re-rendered from what they matched; every other line is dropped and counted. A status action writes no result
# line: anything on fd 3, a non-zero exit, a field given twice or a required field missing is "outcome unknown".
CONTAINED_OUTCOMES = {
    "deploy": ("released", "held", "refused", "failed", "rolled-back-after-failure", "nothing-to-do"),
    "rollback": ("rolled-back", "held", "refused", "failed"),
    "apply-probe": ("pass", "fail"),    # the isolation check's apply probe (cmd_apply_probe()), as a deploy's apply runs
}
CONTAINED_EXIT = {"released": 0, "held": 0, "nothing-to-do": 0, "rolled-back": 0, "refused": 3, "failed": 1,
                  "rolled-back-after-failure": 1, "validated": 0, "pass": 0, "fail": 1}
CONTAINED_OK = ("released", "held", "nothing-to-do", "rolled-back", "pass")   # believed only from an action that exits 0
CONTAINED_RESULT_MAX = 256
CONTAINED_RESULT = re.compile(rb"result outcome=([a-z][a-z-]{0,39})(?: sha=([0-9a-f]{40}))?\n?")
CONTAINED_NAME = re.compile(r"[A-Za-z0-9][A-Za-z0-9_-]{0,63}")
CONTAINED_REPO = re.compile(r"([A-Za-z0-9_.-]{1,100})/([A-Za-z0-9_.-]{1,100})")
CONTAINED_LOGS = ("Library", "Logs", "factory-deploy")   # under the account's home; outside ~/.factory, which agents read
CONTAINED_SHOWN = "%s %s %s: %s. Your log (not shown to agents): %s"
CONTAINED_UNKNOWN = "%s %s %s: outcome unknown, see your log (not shown to agents): %s"
# The status schema: what each line of a status action's stdout may be, and how it is shown. The required fields are
# the first five; a `unit <name>:` line counts only for a unit the target's settings list. A lock is shown as free or
# held, never its holder's record (its token and owner stay in the log).
CONTAINED_STATUS_MAX = 64 * 1024        # bytes of stdout parsed; more is "outcome unknown"
CONTAINED_STATUS_LIMIT = 300.0          # seconds before a status action is stopped
CONTAINED_STATUS_REQUIRED = ("target", "live", "previous", "releases kept", "lock")
CONTAINED_STATUS = (
    ("live", re.compile(r"live: ([0-9a-f]{40}|unknown \(not a factory release\)|nothing deployed)"), "live: %s"),
    ("previous", re.compile(r"previous: ([0-9a-f]{40}|none)"), "previous: %s"),
    ("releases kept", re.compile(r"releases kept: ([0-9a-f]{12}(?: [0-9a-f]{12}){0,199}|none)"), "releases kept: %s"),
    ("lock", re.compile(r"lock: (free)"), "lock: %s"),
    ("lock", re.compile(r"lock: [A-Za-z0-9 ._:=-]{1,400}?( \(its transaction is running\)|"
                        r" \(STALE: its transaction is gone\))?"), "lock: held%s"),
)
CONTAINED_STATUS_TARGET = re.compile(r"target: ([A-Za-z0-9_-]{1,64})(?: \([\x20-\x7e]{0,400}\))?")
CONTAINED_STATUS_UNIT = re.compile(r"unit ([A-Za-z0-9][A-Za-z0-9@._:-]{0,200}\.(?:service|socket|timer|path|target)): "
                                   r"([a-z][a-z-]{0,31})")
# Timing: a "still running" line every CONTAINED_BEAT seconds; the action is stopped after CONTAINED_LIMIT seconds;
# CONTAINED_GRACE seconds between SIGTERM and SIGKILL, and for the result pipe to close once the action has ended. The
# log's name takes its UTC time from CONTAINED_CLOCK. The tests set these on the module.
CONTAINED_BEAT, CONTAINED_LIMIT, CONTAINED_GRACE = 60.0, 4 * 3600.0, 10.0
CONTAINED_CLOCK = time.time
# The action starts through this short program, so that its end of the result pipe is fd 3, whatever number it has
# here (subprocess keeps a passed descriptor at its own number).
CONTAINED_FD3 = ("import os, sys\n"
                 "w = int(sys.argv[1])\n"
                 "if w != 3:\n"
                 "    os.dup2(w, 3)\n"
                 "    os.close(w)\n"
                 "os.set_inheritable(3, True)\n"
                 "os.execv(sys.argv[2], sys.argv[2:])\n")


def contained_result(data, action, known):
    """(outcome, sha) from the bytes the action wrote on fd 3, or (None, why). Accepted only as one line of at most
    CONTAINED_RESULT_MAX bytes, `result outcome=<word> [sha=<40 hex>]`, with the word on the action's closed list and
    the sha, when there is one, among `known`: values the caller knew before the action started, so it carries no free
    bits."""
    if len(data) > CONTAINED_RESULT_MAX:
        return None, "longer than %d bytes" % CONTAINED_RESULT_MAX
    m = CONTAINED_RESULT.fullmatch(data)
    if not m:
        return None, "not one result line"
    outcome = m.group(1).decode("ascii")
    sha = m.group(2).decode("ascii") if m.group(2) else None
    if outcome not in CONTAINED_OUTCOMES[action]:
        return None, "an outcome that is not on the list for %s" % action
    if sha is not None and sha not in known:
        return None, "a sha that was not known before the action started"
    return outcome, sha


def contained_status(data, target, units):
    """(lines to show, lines dropped, None) from a status action's stdout, or (None, 0, why). A line counts only when
    it is printable ASCII and matches one field of the status schema whole; the target's line must name `target`, a
    unit line one of `units`. What is shown is re-rendered from the matched values, in the schema's order."""
    if len(data) > CONTAINED_STATUS_MAX:
        return None, 0, "its output is longer than %d bytes" % CONTAINED_STATUS_MAX
    found, unit_states, dropped = {}, {}, 0
    lines = data.split(b"\n")
    if lines and lines[-1] == b"":
        lines.pop()
    for raw in lines:
        if any(b < 0x20 or b > 0x7e for b in raw):
            dropped += 1
            continue
        line = raw.decode("ascii")
        key, shown = None, None
        m = CONTAINED_STATUS_TARGET.fullmatch(line)
        if m and m.group(1) == target:
            key, shown = "target", "target: %s" % target
        m = None if key else CONTAINED_STATUS_UNIT.fullmatch(line)
        if m and m.group(1) in units:
            if m.group(1) in unit_states:
                return None, 0, "the unit field %s is given twice" % m.group(1)
            unit_states[m.group(1)] = m.group(2)
            continue
        for name, pattern, template in () if key else CONTAINED_STATUS:
            m = pattern.fullmatch(line)
            if m:
                key, shown = name, template % (m.group(1) or "")
                break
        if key is None:
            dropped += 1
        elif key in found:
            return None, 0, "the field %s is given twice" % key
        else:
            found[key] = shown
    missing = [k for k in CONTAINED_STATUS_REQUIRED if k not in found]
    if missing:
        return None, 0, "a required field is missing: %s" % ", ".join(missing)
    return ([found[k] for k in CONTAINED_STATUS_REQUIRED] +
            ["unit %s: %s" % (u, unit_states[u]) for u in units if u in unit_states]), dropped, None


def contained_log(path):
    """A new log file at `path`, opened by this process alone (O_CREAT|O_EXCL|O_NOFOLLOW, mode 0600), and checked."""
    flags = os.O_WRONLY | os.O_CREAT | os.O_EXCL | os.O_NOFOLLOW | os.O_APPEND | getattr(os, "O_CLOEXEC", 0)
    try:
        fd = os.open(path, flags, 0o600)
    except FileExistsError:
        raise Stop("deploy's log %s already exists; nothing was run" % path, 1)
    except OSError:
        raise Stop("deploy's log %s cannot be made; nothing was run" % path, 1)
    try:
        os.fchmod(fd, 0o600)
        st = os.fstat(fd)
        if not stat.S_ISREG(st.st_mode) or st.st_uid != os.getuid() or st.st_nlink != 1 or \
                stat.S_IMODE(st.st_mode) != 0o600:
            raise OSError("not a private file")
    except OSError:
        os.close(fd)
        raise Stop("deploy's log %s is not a private file of this account; nothing was run" % path, 1)
    return fd


def _contained_kill(proc, sig):
    """`sig` to the action's whole process group: its own session (os.setsid). The group's id stays reserved while any
    member of the group lives, even after the action itself was waited for."""
    try:
        os.killpg(proc.pid, sig)
    except OSError:
        pass


def _contained_stop(proc):
    _contained_kill(proc, signal.SIGTERM)
    try:
        proc.wait(timeout=CONTAINED_GRACE)
    except subprocess.TimeoutExpired:
        pass
    _contained_kill(proc, signal.SIGKILL)


def _contained_wait(proc, rfd, data, seconds=None):
    """Reads the result pipe into `data` (at most one byte past the limit is kept) while the action runs, prints the
    heartbeat and stops the action after `seconds` (CONTAINED_LIMIT when None). None once the action has ended and its
    pipe has closed, or why the outcome cannot be known."""
    seconds = CONTAINED_LIMIT if seconds is None else seconds
    started = time.monotonic()
    beat, limit, ended, eof = started + CONTAINED_BEAT, started + seconds, None, False
    while True:
        now = time.monotonic()
        if now >= beat:
            note("still running (%d min)" % ((now - started) // 60))
            beat += CONTAINED_BEAT
        if ended is None and proc.poll() is not None:
            ended = now
            _contained_kill(proc, signal.SIGKILL)   # whatever it left running in its group
        if ended is not None:
            if eof:
                return None
            if now >= ended + CONTAINED_GRACE:
                return "the result pipe stayed open after the action ended"
        if now >= limit:
            _contained_stop(proc)
            return "it ran longer than %d seconds" % seconds
        step = max(0.0, min(0.2, beat - now, limit - now))
        if eof:
            time.sleep(step)
        elif select.select([rfd], [], [], step)[0]:
            chunk = os.read(rfd, 4096)
            if not chunk:
                eof = True
            elif len(data) <= CONTAINED_RESULT_MAX:
                data += chunk[:CONTAINED_RESULT_MAX + 1 - len(data)]


def _contained_stdout(capture, log):
    """A status action's stdout, from its private file: all of it is copied to the log, and at most
    CONTAINED_STATUS_MAX + 1 bytes of it come back for the schema. b"" when it cannot be read (then nothing validates)."""
    kept = bytearray()
    try:
        os.lseek(capture, 0, os.SEEK_SET)
        os.write(log, b"\n--- factory: the status action's stdout ---\n")
        while True:
            chunk = os.read(capture, 65536)
            if not chunk:
                break
            os.write(log, chunk)
            if len(kept) <= CONTAINED_STATUS_MAX:
                kept += chunk[:CONTAINED_STATUS_MAX + 1 - len(kept)]
    except OSError:
        return b""
    return bytes(kept)


def _remove_tree(path, passes=25):
    """Removes the run folder, also when the action took the permissions away from a folder inside it. True when gone.
    A process the action left behind in a session of its own can still write inside the folder while it is removed: it
    makes a file again between the removal of the last one and that of its folder, which then fails as not empty. So
    the removal is repeated, a bounded number of times, with the permissions of the folders put right before each
    repeat; a pass that finds nothing there ends it."""
    for attempt in range(passes):
        shutil.rmtree(path, ignore_errors=True)
        if not os.path.lexists(path):
            return True
        for root, dirs, _ in os.walk(path):
            for d in dirs:
                p = os.path.join(root, d)
                if not os.path.islink(p):
                    try:
                        os.chmod(p, 0o700)
                    except OSError:
                        pass
    shutil.rmtree(path, ignore_errors=True)
    return not os.path.lexists(path)


def run_contained(argv, repo, target, environment, action, known, child_env=None, units=(), sandbox=None,
                  collect=None):
    """Runs `argv` (an absolute path first) as a contained action of `target` `environment` for `repo` (owner/name),
    prints one line, and returns the exit code to end with: 0, 1 or 3. `action` is deploy, rollback or apply-probe,
    which chooses its closed list of outcomes, or status (the section's comment says how it differs; `units` are the unit names its
    schema accepts, and it prints the validated fields before its line); `known` the full SHAs its result may name;
    `child_env` its environment (deploy_env() when None; TMPDIR is always its own); `sandbox`, when given, a function
    of the action's cwd and TMPDIR that returns the argv put before `argv` (the secret phase's sandbox-exec and its
    profile, rendered with those folders); `collect`, when a dict, gets the accepted outcome (None when unknown), its
    sha, the status lines shown and the log's path, for the caller's next step.

    The log is ~/Library/Logs/factory-deploy/<owner>__<repo>/<utc>-<target>-<env>-<action>.log, under the account's
    home from the user database. The action runs in its own session, in a fresh folder next to the log (its cwd and its
    TMPDIR, both removed at the end), with stdin /dev/null, stdout and stderr on the log, its result pipe on fd 3 and no
    other descriptor. It is stopped, with everything left in its process group, when it ends or runs too long, or on
    SIGINT, SIGTERM or SIGHUP. The line names the outcome, the sha when the result gave a known one, and the log; for a
    result it cannot accept (see contained_result; also a success word from an action that exited non-zero, a result
    pipe still open after the action ended, an action that did not start, ran too long or was stopped) it prints
    "outcome unknown, see your log" and returns 1. Wrong names or an unsafe log folder stop it before anything runs."""
    names = CONTAINED_REPO.fullmatch(repo) if isinstance(repo, str) else None
    status = action == "status"
    if not names or not all(isinstance(x, str) and CONTAINED_NAME.fullmatch(x) for x in (target, environment)) or \
            action not in CONTAINED_OUTCOMES and not status:
        raise Stop("a contained action's repository, target, environment or action is not a plain name; nothing was "
                   "run", 1)
    known = frozenset(known)
    if any(not isinstance(s, str) or not SHA.fullmatch(s) for s in known):
        raise Stop("a contained action's known sha is not a full lowercase sha; nothing was run", 1)
    if not argv or not all(isinstance(a, str) for a in argv) or not os.path.isabs(argv[0]):
        raise Stop("a contained action is not named by an absolute path; nothing was run", 1)
    folder = home_folder(CONTAINED_LOGS + ("%s__%s" % names.groups(),), "deploy's log folder")
    base = os.path.join(folder, "%s-%s-%s-%s" % (time.strftime("%Y%m%dT%H%M%SZ", time.gmtime(CONTAINED_CLOCK())),
                                                target, environment, action))
    path = base + ".log"
    for k in range(2, 10):          # a second action of the same name in the same second (a deploy's status again)
        try:
            st = os.lstat(path)
        except OSError:
            break
        if not stat.S_ISREG(st.st_mode) or st.st_uid != os.getuid():
            break                   # anything else where a log goes refuses below (contained_log), never followed
        path = "%s.%d.log" % (base, k)
    log = contained_log(path)
    run = rfd = proc = capture = None
    data, why, rc, outcome, sha, out, shown, dropped = bytearray(), None, None, None, None, b"", None, 0
    old = on_signals(_raise_on)
    try:
        try:
            run = tempfile.mkdtemp(prefix=".run-", dir=folder)
            cwd, tmp = os.path.join(run, "cwd"), os.path.join(run, "tmp")
            os.mkdir(cwd, 0o700)
            os.mkdir(tmp, 0o700)
            if status:
                capture = os.open(os.path.join(run, "stdout"), os.O_RDWR | os.O_CREAT | os.O_EXCL | os.O_NOFOLLOW |
                                  getattr(os, "O_CLOEXEC", 0), 0o600)
            env = dict(deploy_env() if child_env is None else child_env)
            env["TMPDIR"] = tmp
            try:
                prefix = list(sandbox(cwd, tmp)) if sandbox is not None else []
            except Stop:
                raise OSError("the sandbox profile cannot be made")
            rfd, wfd = os.pipe()
            # The stop signals stay blocked from before the fork until proc is set, so one that comes in between
            # raises only once there is a process group to stop.
            mask = signal.pthread_sigmask(signal.SIG_BLOCK, STOP_SIGNALS)
            try:
                proc = subprocess.Popen([sys.executable, "-I", "-S", "-c", CONTAINED_FD3, str(wfd)] + prefix +
                                        list(argv), cwd=cwd, env=env, stdin=subprocess.DEVNULL,
                                        stdout=log if capture is None else capture, stderr=log,
                                        pass_fds=(wfd,), preexec_fn=_child_start(os.setsid, mask))
            except (OSError, subprocess.SubprocessError):
                why = "the action could not start"
            finally:
                os.close(wfd)
                signal.pthread_sigmask(signal.SIG_SETMASK, mask)
            if proc is not None:
                why = _contained_wait(proc, rfd, data, CONTAINED_STATUS_LIMIT if status else None)
        except Signalled as e:
            why = "stopped by signal %d" % e.signum
        except OSError:
            why = "its folder, its result pipe or the wait for it failed"
        finally:
            on_signals(signal.SIG_IGN)
            if proc is not None:
                if proc.poll() is None:
                    _contained_stop(proc)
                _contained_kill(proc, signal.SIGKILL)
                rc = proc.wait()
            if rfd is not None:
                os.close(rfd)
            if capture is not None:
                out = _contained_stdout(capture, log)
                os.close(capture)
        if why is None and status:
            if data:
                why = "a status action wrote on fd 3"
            elif rc != 0:
                why = "the status action exited %s" % rc
            else:
                shown, dropped, why = contained_status(out, target, tuple(units))
                outcome = "validated" if why is None else None
        elif why is None:
            outcome, detail = contained_result(bytes(data), action, known)
            if outcome is None:
                why = "the result was refused: %s" % detail
            else:
                sha = detail
            if outcome in CONTAINED_OK and rc != 0:
                why, outcome, sha = "the action said %s but exited %s" % (outcome, rc), None, None
        gone = run is None or _remove_tree(run)
        try:
            os.write(log, ("\n--- factory: the action ended with exit code %s; fd 3 gave %d bytes: %r; %s%s%s\n" % (
                rc, len(data), bytes(data), "outcome %s" % outcome if why is None else "outcome unknown: %s" % why,
                "; %d stdout lines not shown" % dropped if shown is not None else "",
                "" if gone else "; its run folder %s could not be removed" % run)).encode("utf-8", "replace"))
        except OSError:
            pass
    finally:
        os.close(log)
        restore_signals(old)
    if isinstance(collect, dict):
        collect.update(outcome=outcome if why is None else None, sha=sha if why is None else None,
                       shown=list(shown or ()) if why is None else None, log=path)
    if why is not None:
        say(CONTAINED_UNKNOWN % (target, environment, action, path))
        return 1
    for line in shown or ():
        say(line)
    if dropped:
        say("%d line%s not shown, see your log" % (dropped, "" if dropped == 1 else "s"))
    say(CONTAINED_SHOWN % (target, environment, action, outcome + (" at %s" % sha if sha else ""), path))
    return CONTAINED_EXIT.get(outcome, 1)


# --- machine --status: the fixed, read-only status verb (deploy contract rule 7; the deploy escape's first verb, D3) ---
#
# `factory deploy <target> production --status` for a `runs_on: machine` recipe, after steps 1-5 above, unchanged:
#   1. a recipe that lists any secret refuses: status reads no keychain item;
#   2. a fixed verb, not a manifest string: the default branch's `actions.status` must equal, exactly, the one in the
#      core's own installed copy of the recipe, and that one must have the shape STATUS_TEMPLATE. The argv is built
#      here from the script's name in that template and this run's own folders; no other word of the manifest reaches
#      it, so no manifest can make it name another verb (release, rollback, unlock);
#   3. the core's installed copy runs (the deploy escape's condition 2): every file of <core>/recipes/<recipe>/bin/
#      (regular files only, read without following a link) must be byte for byte the default branch's
#      .factory/recipes/<recipe>/bin/<name>, or it refuses as drifted. A change to the recipe in the project, written
#      by an agent and merged, cannot change what runs; only a core review can. The compared bytes are copied into a
#      fresh private folder and run from there, so what runs is what was compared;
#   4. no clone: --checkout is a fresh private folder that holds only the verified .factory/deploy/<target>.yml of
#      the default branch's tip. No build, no checkout code, no .git;
#   5. the environment is deploy_env(), plus SSH_AUTH_SOCK as launchd holds it (macOS) when it names a socket of this
#      account; never the caller's. Without it, ssh finds its agent through ~/.ssh/config (IdentityAgent);
#   6. run_contained(..., "status", ...): stderr (ssh's included) goes to the person's log, stdout is re-parsed against
#      the status schema, and only its fields are shown. Exit 0 when the schema validated, otherwise 1.
# What keeps it read-only: the status code that runs is core-reviewed and pinned by that byte comparison, no forwarded
# word chooses the verb, and nothing is built. It works in both agent-token modes (D2 limits deploy and rollback only).
STATUS_TEMPLATE = re.compile(r"python3 __FACTORY_RECIPE_DIR__/bin/([a-z0-9][a-z0-9_-]{0,63}\.py) status "
                             r"--checkout <[^<>]{1,100}> --target __FACTORY_TARGET__")
STATUS_UNITS = re.compile(r"units: '((?:[^']|'')*)'[ \t]*(?:#.*)?")
STATUS_UNIT_NAME = re.compile(r"[A-Za-z0-9][A-Za-z0-9@._:-]{0,200}\.(?:service|socket|timer|path|target)")
STATUS_FILE_NAME = re.compile(r"[A-Za-z0-9][A-Za-z0-9._-]{0,99}")


def _plain_folder(path, what):
    try:
        st = os.lstat(path)
    except OSError:
        raise Stop("%s: the core's installed copy of the recipe is not there (%s); run factory update. Nothing was run"
                   % (what, path), 3)
    if stat.S_ISLNK(st.st_mode) or not stat.S_ISDIR(st.st_mode):
        raise Stop("%s: %s in the core's installed copy is a link or not a folder; nothing was run" % (what, path), 3)


def _plain_bytes(path, what):
    """The bytes of a regular file, opened without following a link."""
    try:
        fd = os.open(path, os.O_RDONLY | os.O_NOFOLLOW | getattr(os, "O_CLOEXEC", 0))
    except OSError:
        raise Stop("%s: %s in the core's installed copy cannot be read as a plain file; nothing was run"
                   % (what, path), 3)
    try:
        if not stat.S_ISREG(os.fstat(fd).st_mode):
            raise Stop("%s: %s in the core's installed copy is not a plain file; nothing was run" % (what, path), 3)
        chunks = []
        while True:
            chunk = os.read(fd, 1 << 20)
            if not chunk:
                return b"".join(chunks)
            chunks.append(chunk)
    finally:
        os.close(fd)


def installed_recipe(recipe, what):
    """(manifest, {file name: bytes of bin/<name>}) of the core's own installed copy of `recipe` (DEPLOY_CORE)."""
    core = DEPLOY_CORE or os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
    folder = os.path.join(core, "recipes", recipe)
    for p in (os.path.join(core, "recipes"), folder, os.path.join(folder, "bin")):
        _plain_folder(p, what)
    _plain_bytes(os.path.join(folder, "recipe.yaml"), what)            # a plain file, never a link
    try:
        manifest = _doctor.load_yaml(os.path.join(folder, "recipe.yaml"))
    except (_doctor.Refused, OSError, UnicodeDecodeError):
        manifest = None
    files = {}
    for name in sorted(os.listdir(os.path.join(folder, "bin"))):
        if not STATUS_FILE_NAME.fullmatch(name):
            raise Stop("%s: the core's installed recipe holds a file whose name this command does not take; nothing "
                       "was run" % what, 3)
        files[name] = _plain_bytes(os.path.join(folder, "bin", name), what)
    return manifest, files


def status_units(settings):
    """The unit names the target's settings list (`units: '<JSON list>'`), or () when they cannot be read."""
    for line in settings.decode("utf-8", "replace").splitlines():
        m = STATUS_UNITS.fullmatch(line)
        if m:
            try:
                units = json_total(m.group(1).replace("''", "'"))
            except ValueError:
                return ()
            ok = isinstance(units, list) and all(isinstance(u, str) and STATUS_UNIT_NAME.fullmatch(u) for u in units)
            return tuple(units) if ok else ()
    return ()


def status_inputs(target, env, recipe, manifest, tip, action="status"):
    """What machine_status() and machine_deploy() run, read and checked while the default branch's objects are at hand
    (`tip`, from deploy_settings()): the script's name, the installed bin/ files, the target's settings file and its
    units, and the installed manifest's `build` map. For a deploy or rollback, the default branch's action of that name
    must also be the installed copy's, word for word (no word of it reaches the argv, which this command builds)."""
    what = "%s %s" % (target, env)
    name = action_name(target, env, manifest.get("store", False), action)
    if manifest.get("secrets"):
        raise Stop("%s: %s" % (what, MACHINE_KEYED % recipe), 3)
    if not CONTAINED_NAME.fullmatch(target) or not _doctor.RECIPE_NAME.fullmatch(recipe):
        raise Stop("%s: the target or the recipe is not a plain name; nothing was run" % what, 1)
    installed, files = installed_recipe(recipe, what)
    actions = installed.get("actions") if isinstance(installed, dict) else None
    template = actions.get("status") if isinstance(actions, dict) else None
    m = STATUS_TEMPLATE.fullmatch(template) if isinstance(template, str) else None
    if not m or m.group(1) not in files:
        raise Stop("%s: the core's installed copy of the recipe has no status verb this command runs; nothing was run"
                   % what, 3)
    if manifest["actions"].get("status") != template:
        raise Stop("%s: the recipe's status action on %s is not the recipe's own template (the core's installed "
                   "recipe.yaml), and factory deploy runs only that fixed verb; run factory update or factory doctor. "
                   "Nothing was run" % (what, tip["branch"]), 3)
    if action != "status" and (not isinstance(actions.get(name), str) or
                               manifest["actions"].get(name) != actions.get(name)):
        raise Stop("%s: the recipe's %s action on %s is not the core's installed one, word for word; run factory "
                   "update or factory doctor. Nothing was run" % (what, name, tip["branch"]), 3)
    for name, data in files.items():
        rel = ".factory/recipes/%s/bin/%s" % (recipe, name)
        if verified_file(tip["source"], tip["commit"], rel, tip["algo"], what) != data:
            raise Stop("%s: %s" % (what, MACHINE_DRIFT % (rel, tip["branch"])), 3)
    settings = verified_file(tip["source"], tip["commit"], ".factory/deploy/%s.yml" % target, tip["algo"], what)
    if settings is None:
        raise Stop("%s: %s has no .factory/deploy/%s.yml (factory-init renders it); nothing was run"
                   % (what, tip["branch"], target), 1)
    return {"script": m.group(1), "files": files, "settings": settings, "units": status_units(settings),
            "build": installed.get("build")}


def agent_socket():
    """SSH_AUTH_SOCK as launchd holds it (DEPLOY_LAUNCHCTL), when it names a socket of this account; None otherwise,
    and ssh then finds its agent through ~/.ssh/config. Never the caller's own variable."""
    if not os.path.isabs(DEPLOY_LAUNCHCTL) or not os.path.isfile(DEPLOY_LAUNCHCTL):
        return None
    try:
        p = subprocess.run([DEPLOY_LAUNCHCTL, "getenv", "SSH_AUTH_SOCK"], env=deploy_env(), stdin=subprocess.DEVNULL,
                           stdout=subprocess.PIPE, stderr=subprocess.DEVNULL, timeout=10)
    except (OSError, subprocess.SubprocessError):
        return None
    value = p.stdout.decode("utf-8", "replace").strip()
    if p.returncode != 0 or not os.path.isabs(value) or len(value) > 1024 or CONTROL.search(value):
        return None
    try:
        st = os.stat(value)
    except OSError:
        return None
    return value if stat.S_ISSOCK(st.st_mode) and st.st_uid == os.getuid() else None


def _private_write(path, data, mode):
    fd = os.open(path, os.O_WRONLY | os.O_CREAT | os.O_EXCL | os.O_NOFOLLOW | getattr(os, "O_CLOEXEC", 0), mode)
    try:
        os.write(fd, data)
    finally:
        os.close(fd)


def pinned_copy(folder, target, pinned):
    """(checkout, bin) in `folder`: a settings-only checkout that holds the target's verified settings file, and a
    private copy of the installed bin/ files, the bytes that were compared."""
    checkout, scripts = os.path.join(folder, "checkout"), os.path.join(folder, "bin")
    for p in (checkout, os.path.join(checkout, ".factory"), os.path.join(checkout, ".factory", "deploy"), scripts):
        os.mkdir(p, 0o700)
    _private_write(os.path.join(checkout, ".factory", "deploy", "%s.yml" % target), pinned["settings"], 0o400)
    for name, data in pinned["files"].items():
        _private_write(os.path.join(scripts, name), data, 0o500)
    return checkout, scripts


def machine_status(project, target, environment, pinned, collect=None):
    """Runs the pinned status verb (the section's comment says how) and returns run_contained()'s exit code;
    `collect` as run_contained() fills it."""
    if not os.path.isabs(sys.executable or ""):
        raise Stop("%s %s: python3 has no absolute path here; nothing was run" % (target, environment), 1)
    work = private_folder()
    try:
        checkout, scripts = pinned_copy(work, target, pinned)
        argv = [sys.executable, "-I", os.path.join(scripts, pinned["script"]), "status", "--checkout", checkout,
                "--target", target]
        env = deploy_env()
        sock = agent_socket()
        if sock:
            env["SSH_AUTH_SOCK"] = sock
        return run_contained(argv, project.repo(), target, environment, "status", (), child_env=env,
                             units=pinned["units"], collect=collect)
    finally:
        _remove_tree(work)


# --- machine builds: prepare, build in the factory's sandbox, take the output (deploy contract rule 7, step 3) ---------
#
# A `runs_on: machine` recipe's build runs before any credential is reached, as three steps machine_build() runs in
# order. machine_deploy() calls it for a machine deploy, after the plan said go and before the secret phase.
#   1. Prepare (no secret, no credential). A fresh run folder, made exclusively in
#      ~/Library/Caches/factory-build/<owner>__<repo>/ under the account's home (BUILD_FOLDER, every folder on the way
#      checked by home_folder()): outside ~/.factory, which the sandbox denies, and outside the deploy logs. In it:
#      src/, the default branch's verified tip (`tip`, from deploy_settings()) written from git's objects, each one
#      checked against its own name, with no .git and no submodule; an empty home/ and an empty tmp/.
#   2. Build, sandboxed. The target's build command (the setting the installed manifest names in `build.command`) runs
#      as `/bin/sh -c <command>` under sandbox-exec with build_profile(): cwd src/, an environment rebuilt from nothing
#      (build_env()), stdin /dev/null, stdout and stderr in a build log in the deploy log folder, in a session of its
#      own whose whole process group is killed when it ends, after BUILD_LIMIT seconds, or on SIGINT, SIGTERM or
#      SIGHUP. Only one line, its outcome and the log's path, is shown.
#   3. Take (this code, trusted). Once the group is killed, src/, home/ and tmp/ are renamed (taken/, home.done/,
#      tmp.done/) to names the profile never lets the build open, so a process it left behind in a session of its
#      own can no longer open anything under them by any path. It could still change a file there through what it
#      already holds (a descriptor, a shared memory map, its working folder), so the take starts only once the
#      system's lsof shows that no process but this one holds anything under the run folder, and that is shown again
#      after the copy (_no_holders(): a leftover that holds something refuses the build, and so does an lsof that
#      cannot show it, its own control included). So no process of the build can change what is taken while it is
#      taken, as far as the system's lsof lists every process of this account (the build runs as this account; the
#      control proves only that lsof sees this process). The person's build probe, run again after each macOS update
#      as the isolation record requires, is what keeps that checked. Only then is release/ made (the profile never lets the build write the run folder itself), and each
#      `files` entry (the setting named in `build.files`) is copied into it from taken/, within BUILD_TAKE_LIMIT
#      seconds: each file read up to the size it had when opened, and every source entry read again once all are
#      copied (a second line: a change in between refuses as changed). Each entry is copied by
#      descriptor: every folder on the way opened relative to the one before without following a link; plain files,
#      folders and links only (a link copied as a link, never followed); permission bits only, no setuid, setgid or
#      sticky bit; each file hashed from the bytes written. Then release.manifest lists the commit, its tree and every
#      entry: path, type, mode, and a file's size and sha256 or a link's target. The run folder is the caller's to
#      remove (_remove_tree()).
# Refused before anything is made or run: a recipe whose build needs the network (v1 builds offline), and, when the
# target has a build command, a platform other than macOS (no profile for it yet) or a project whose isolation record
# (~/.factory/isolation/<owner>__<repo>.json, written by the person) does not say build: pass for this macOS version.
# The record's build probe is factory-isolation-check's `build` mode, which runs through cmd_build_probe() below: the
# same profile, environment and process handling as a build. A target without a build command takes its files
# straight from src/ and needs neither.
#
# The profile (build_profile()): deny by default; fork and exec; signals and process information within the sandbox;
# sysctl reads; POSIX semaphores and shared memory; file metadata; one mach service, the user database (no keychain
# service, no name resolution); reads of the system folders (BUILD_SYSTEM_READ, a few devices), of the toolchain
# folders the person lists on the machine (`"build": {"read": [...]}` in ~/.factory/github.json, never from a project)
# and of src/, home/ and tmp/; writes to those three and /dev/null only; no network at all, unix sockets included.
# Last, so that it wins over every allow before it, the fixed deny list (BUILD_DENY): ~/Library/Keychains, ~/.ssh,
# ~/.config/gh, ~/.factory, ~/.git-credentials, and the deploy logs (what secret-holding actions printed): their data,
# extended attributes and every write. Their metadata stays readable, because the build's stdout and stderr are a log
# inside the deploy log folder, and a process that cannot fstat its own inherited descriptor starts without them
# (Python's sys.stdout is then None). A toolchain folder that is the home or holds it, or that holds or sits in a
# denied folder or the build folder, refuses.
BUILD_SANDBOX = "/usr/bin/sandbox-exec"
BUILD_SW_VERS = "/usr/bin/sw_vers"
BUILD_LSOF = "/usr/sbin/lsof"
BUILD_SH = "/bin/sh"
BUILD_PLATFORM = None                    # sys.platform, unless the tests set it on the module
BUILD_LIMIT, BUILD_PROBE_LIMIT, BUILD_TAKE_LIMIT = 3600.0, 300.0, 600.0
BUILD_FOLDER = ("Library", "Caches", "factory-build")
BUILD_SYSTEM_READ = ("/usr", "/bin", "/sbin", "/System", "/Library/Developer/CommandLineTools", "/private/etc",
                     "/private/var/db/timezone", "/private/var/select", "/private/var/db/xcode_select_link",
                     "/dev/fd")
BUILD_DEVICES = ("/dev/null", "/dev/zero", "/dev/random", "/dev/urandom", "/dev/dtracehelper")
BUILD_DENY = (("Library", "Keychains"), (".ssh",), (".config", "gh"), (".factory",), (".git-credentials",),
              CONTAINED_LOGS)
BUILD_MACH = ("com.apple.system.opendirectoryd.libinfo",)
BUILD_PATH_SAFE = re.compile(r"/[A-Za-z0-9._@+%,:=~ /-]{0,1000}")
BUILD_KEY = re.compile(r"[a-z][a-z_]{0,63}")
BUILD_VERSION = re.compile(r"[0-9]{1,4}(?:\.[0-9]{1,4}){0,3}")
BUILD_SETTING = re.compile(r"([a-z_]+): '((?:[^']|'')*)'[ \t]*(?:#.*)?")
BUILD_READ_MAX = 16 << 20
BUILD_LINUX = ("a build on the machine runs only on macOS, in the factory's sandbox (sandbox-exec); this platform (%s) "
               "has no sandbox profile for it yet. Build in CI or leave `build` empty. Nothing was run")
BUILD_NETWORK = ("the recipe's build needs the network, and a build on the machine runs offline, in the factory's "
                 "sandbox. Build in CI or leave `build` empty. Nothing was run")
BUILD_UNPROVEN = ("a build on the machine runs only while the project's isolation record says build: pass for this "
                  "macOS version (%s), and %s. Run the isolation check's build probe in your own terminal "
                  "(factory-isolation-check build), then record it with --build pass; or build in CI or leave "
                  "`build` empty. Nothing was run")
_DIR_FLAGS = os.O_RDONLY | os.O_DIRECTORY | os.O_NOFOLLOW | getattr(os, "O_CLOEXEC", 0)
_FILE_FLAGS = os.O_RDONLY | os.O_NOFOLLOW | os.O_NONBLOCK | getattr(os, "O_CLOEXEC", 0)


def _read_nofollow(path, what):
    """The bytes of a regular file, opened without following a link; None when there is nothing at `path`."""
    try:
        fd = os.open(path, os.O_RDONLY | os.O_NOFOLLOW | getattr(os, "O_CLOEXEC", 0))
    except FileNotFoundError:
        return None
    except OSError:
        raise Stop("%s (%s) cannot be read as a plain file; nothing was run" % (what, path), 1)
    try:
        if not stat.S_ISREG(os.fstat(fd).st_mode):
            raise Stop("%s (%s) is not a plain file; nothing was run" % (what, path), 1)
        chunks, size = [], 0
        while True:
            chunk = os.read(fd, 1 << 20)
            if not chunk:
                return b"".join(chunks)
            size += len(chunk)
            if size > BUILD_READ_MAX:
                raise Stop("%s (%s) is too large; nothing was run" % (what, path), 1)
            chunks.append(chunk)
    finally:
        os.close(fd)


def macos_version():
    """The macOS version (sw_vers -productVersion), or None when it cannot be read."""
    try:
        p = subprocess.run([BUILD_SW_VERS, "-productVersion"], env=deploy_env(), stdin=subprocess.DEVNULL,
                           stdout=subprocess.PIPE, stderr=subprocess.DEVNULL, timeout=10)
    except (OSError, subprocess.SubprocessError):
        return None
    value = p.stdout.decode("utf-8", "replace").strip()
    return value if p.returncode == 0 and BUILD_VERSION.fullmatch(value) else None


def json_total(raw):
    """The JSON value in `raw`, UTF-8 bytes or text. Every input that holds none is a ValueError (a UnicodeDecodeError
    is one), a document nested too deeply for the decoder too: json raises RecursionError for it, which is not a
    ValueError, so a reader that catches ValueError alone lets it through its own refusal."""
    try:
        return json.loads(raw.decode("utf-8") if isinstance(raw, bytes) else raw)
    except RecursionError:
        raise ValueError("nested too deeply")


def probe_proof(repo, probe):
    """(macOS version or None, None when the project's isolation record says `probe`: pass (build or apply) for that
    version, else why not). The record keeps a macOS version per probe (`"macos": {"build": ..., "apply": ...}`), the
    one that probe ran on; a record from before that (one `macos` string for both) proves neither."""
    version = macos_version()
    if version is None:
        return None, "the macOS version cannot be read (sw_vers)"
    path = os.path.join(deploy_home(), ".factory", "isolation", repo.replace("/", "__") + ".json")
    data = _read_nofollow(path, "the isolation record")
    if data is None:
        return version, "there is no isolation record for %s (%s)" % (repo, path)
    try:
        rec = json_total(data)
    except (UnicodeDecodeError, ValueError):
        return version, "the isolation record cannot be read as JSON"
    probes = rec.get("probes") if isinstance(rec, dict) else None
    if not isinstance(probes, dict) or rec.get("result") != "pass":
        return version, "the isolation record does not say pass"
    if probes.get(probe) != "pass":
        return version, "the isolation record does not say %s: pass" % probe
    versions = rec.get("macos")
    if not isinstance(versions, dict):
        return version, ("the isolation record is from before it kept a macOS version per probe (build, apply), so "
                         "it cannot say which macOS version its %s probe ran on" % probe)
    made = versions.get(probe)
    if made != version:
        shown = made if isinstance(made, str) and BUILD_VERSION.fullmatch(made) else "no version it names"
        return version, "the isolation record's %s probe ran on macOS %s" % (probe, shown)
    return version, None


def build_proof(repo):
    """(macOS version or None, None when the project's isolation record says build: pass for it, else why not)."""
    return probe_proof(repo, "build")


def _overlaps(a, b):
    return a == b or a.startswith(b.rstrip("/") + "/") or b.startswith(a.rstrip("/") + "/")


def build_toolchains(home):
    """The toolchain folders the person lists in ~/.factory/github.json (`"build": {"read": [...]}`), each checked and,
    when it resolves elsewhere, with its real path too; () when the file or the key is missing."""
    path = os.path.join(home, ".factory", "github.json")
    data = _read_nofollow(path, "the machine's github.json")
    if data is None:
        return ()
    try:
        cfg = json_total(data)
    except (UnicodeDecodeError, ValueError):
        raise Stop("%s cannot be read as JSON; nothing was run" % path, 1)
    build = cfg.get("build") if isinstance(cfg, dict) else None
    if build is None:
        return ()
    listed = build.get("read") if isinstance(build, dict) else None
    if not isinstance(listed, list) or any(not isinstance(p, str) for p in listed):
        raise Stop("%s: build.read must be a list of folders; nothing was run" % path, 1)
    guarded = [os.path.join(home, *parts) for parts in BUILD_DENY + (BUILD_FOLDER,)]
    found = []
    for given in listed:
        p = os.path.join(home, given[2:]) if given.startswith("~/") else given
        for q in dict.fromkeys((os.path.normpath(p), os.path.realpath(p) if os.path.isabs(p) else p)):
            holds_home = q == home or home.startswith(q.rstrip("/") + "/")
            if not os.path.isabs(q) or not BUILD_PATH_SAFE.fullmatch(q) or holds_home or \
                    any(_overlaps(q, g) for g in guarded):
                raise Stop("%s: the toolchain folder %s in build.read is not one a build may read (an absolute path or "
                           "~/..., never the home or a folder holding it, nor a folder that holds or sits in "
                           "~/.factory, ~/.ssh, ~/.config/gh, ~/Library/Keychains, ~/.git-credentials, the deploy logs "
                           "or the build folder); nothing was run" % (path, given if CONTROL.search(given) is None
                                                                        else "(not shown)"), 1)
            if q not in found:
                found.append(q)
    return tuple(found)


def build_env(run):
    """The build's environment, rebuilt from nothing: DEPLOY_ENV_KEEP by exact name, DEPLOY_PATH, its own home and tmp
    folders, and git without global or system configuration and without a prompt. No ssh-agent socket, no token."""
    env = {k: os.environ[k] for k in DEPLOY_ENV_KEEP if k in os.environ}
    env.update(PATH=DEPLOY_PATH, HOME=os.path.join(run, "home"), TMPDIR=os.path.join(run, "tmp"),
               GIT_CONFIG_GLOBAL=os.devnull, GIT_CONFIG_NOSYSTEM="1", GIT_TERMINAL_PROMPT="0")
    return env


def build_profile(home, run, toolchains):
    """The Seatbelt profile of a build in `run` (the section's comment says what it allows)."""
    def q(p):
        if not BUILD_PATH_SAFE.fullmatch(p) or "/../" in p + "/" or "/./" in p + "/":
            raise Stop("a path of the build's sandbox profile holds characters this command does not write into "
                       "one; nothing was run", 1)
        return '"%s"' % p
    own = [os.path.join(run, n) for n in ("src", "home", "tmp")]
    reads = ['(literal "/")'] + ["(subpath %s)" % q(p) for p in BUILD_SYSTEM_READ + tuple(toolchains) + tuple(own)] + \
        ["(literal %s)" % q(p) for p in BUILD_DEVICES]
    writes = ["(subpath %s)" % q(p) for p in own] + ['(subpath "/dev/fd")', '(literal "/dev/null")',
                                                     '(literal "/dev/dtracehelper")']
    homes = list(dict.fromkeys((home, os.path.realpath(home))))
    deny = ["(subpath %s)" % q(os.path.join(h, *parts)) for h in homes for parts in BUILD_DENY]
    return "\n".join((
        "(version 1)",
        "(deny default)",
        "(allow process-fork)",
        "(allow process-exec)",
        "(allow signal (target same-sandbox))",
        "(allow process-info* (target same-sandbox))",
        "(allow sysctl-read)",
        "(allow ipc-posix-sem)",
        "(allow ipc-posix-shm)",
        "(allow file-read-metadata)",
        "(allow mach-lookup %s)" % " ".join('(global-name "%s")' % n for n in BUILD_MACH),
        "(allow file-read* %s)" % " ".join(reads),
        "(allow file-write* %s)" % " ".join(writes),
        '(allow file-ioctl (literal "/dev/null") (literal "/dev/dtracehelper"))',
        "(deny network*)",
        "(deny file-read-data file-read-xattr file-write* %s)" % " ".join(deny),
        ""))


def build_run(name):
    """A fresh run folder (0700) in ~/Library/Caches/factory-build/<name>/, with empty src/, home/ and tmp/."""
    folder = home_folder(BUILD_FOLDER + (name,), "the build folder")
    run = tempfile.mkdtemp(prefix="build-", dir=folder)
    problem = folder_problem(run, own=True)
    if problem or os.lstat(run).st_mode & 0o077:
        raise Stop("the build folder is not safe: %s; nothing was run" % (problem or "%s is open to others" % run), 1)
    for n in ("src", "home", "tmp"):
        os.mkdir(os.path.join(run, n), 0o700)
    return run


class _Objects:
    """`git cat-file --batch` in `repo`: each object is read once and checked against its own name."""

    def __init__(self, repo, algo, what):
        self.algo, self.what = algo, what
        try:
            self.proc = subprocess.Popen(["git", "cat-file", "--batch"], cwd=repo, env=deploy_env(),
                                         stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=subprocess.DEVNULL)
        except OSError:
            raise Stop("%s: git cannot read the tip's objects; nothing was run" % what, 1)

    def get(self, sha, kind):
        try:
            self.proc.stdin.write(sha.encode("ascii") + b"\n")
            self.proc.stdin.flush()
            head = self.proc.stdout.readline().split()
            size = int(head[2]) if len(head) == 3 and head[0] == sha.encode("ascii") and head[1] == kind.encode() \
                and head[2].isdigit() else -1
            data = self.proc.stdout.read(size) if size >= 0 else b""
            end = self.proc.stdout.read(1) if size >= 0 else b""
        except (OSError, ValueError):
            size, data, end = -1, b"", b""
        if size < 0 or len(data) != size or end != b"\n":
            raise Stop("%s: git object %s cannot be read as a %s; nothing was run" % (self.what, sha[:12], kind), 1)
        if hashlib.new(self.algo, b"%s %d\0" % (kind.encode(), size) + data).hexdigest() != sha:
            raise Stop("%s: git object %s does not match its own name; nothing was run" % (self.what, sha[:12]), 1)
        return data

    def close(self):
        try:
            self.proc.stdin.close()
            self.proc.wait(timeout=GH_TIMEOUT)
        except (OSError, subprocess.SubprocessError):
            self.proc.kill()
            self.proc.wait()


def write_tree(repo, commit, algo, dest, what):
    """Writes the tree of `commit` into the empty folder `dest` from git's objects in `repo`, each checked against its
    name: folders, files (0644 or 0755) and links, no submodule; a name that is empty, `.`, `..` or `.git` (in any
    case), and two entries on one path (names that differ in case or form only), refuse. Returns the tree's name."""
    size = hashlib.new(algo).digest_size
    objects = _Objects(repo, algo, what)
    try:
        head = objects.get(commit, "commit").split(b"\n", 1)[0]
        if not head.startswith(b"tree ") or len(head) != 5 + 2 * size:
            raise Stop("%s: commit %s has no tree line; nothing was run" % (what, commit[:12]), 1)
        tree = head[5:].decode("ascii")
        stack = [(tree, dest)]
        while stack:
            sha, folder = stack.pop()
            data, at = objects.get(sha, "tree"), 0
            while at < len(data):
                sp = data.index(b" ", at)
                nul = data.index(b"\0", sp)
                mode, child = data[at:sp], data[nul + 1:nul + 1 + size].hex()
                name = data[sp + 1:nul].decode("utf-8", "surrogateescape")
                at = nul + 1 + size
                if len(child) != 2 * size or name in ("", ".", "..") or "/" in name or name.casefold() == ".git":
                    raise Stop("%s: the tip's tree holds an entry this command does not write; nothing was run"
                               % what, 1)
                path = os.path.join(folder, name)
                if mode == b"40000":
                    os.mkdir(path, 0o755)
                    stack.append((child, path))
                elif mode in (b"100644", b"100755"):
                    blob = objects.get(child, "blob")
                    fd = os.open(path, os.O_WRONLY | os.O_CREAT | os.O_EXCL | os.O_NOFOLLOW |
                                 getattr(os, "O_CLOEXEC", 0), 0o755 if mode == b"100755" else 0o644)
                    try:
                        view = memoryview(blob)
                        while view:
                            view = view[os.write(fd, view):]
                    finally:
                        os.close(fd)
                elif mode == b"120000":
                    os.symlink(objects.get(child, "blob").decode("utf-8", "surrogateescape"), path)
                elif mode != b"160000":                                  # a submodule stays out
                    raise Stop("%s: the tip's tree holds an entry of a kind this command does not write; nothing "
                               "was run" % what, 1)
    except ValueError:
        raise Stop("%s: the tip's tree cannot be read; nothing was run" % what, 1)
    except FileExistsError:
        raise Stop("%s: the tip's tree holds two entries on one path (names that differ in case or form only); "
                   "nothing was run" % what, 1)
    except OSError:
        raise Stop("%s: the tip's tree cannot be written to the build folder; nothing was run" % what, 1)
    finally:
        objects.close()
    return tree


def build_settings(settings, what):
    """The target's settings file (`key: 'value'` lines and comments) as a map; a line of another shape, a key given
    twice or a value never rendered refuses."""
    values = {}
    for line in settings.decode("utf-8", "replace").splitlines():
        if not line.strip() or line.lstrip().startswith("#"):
            continue
        m = BUILD_SETTING.fullmatch(line)
        if not m or m.group(1) in values or "__FACTORY_" in m.group(2):
            raise Stop("%s: the target's settings file holds a line this command does not read, a key given twice or "
                       "a value never rendered; run factory doctor. Nothing was run" % what, 1)
        values[m.group(1)] = m.group(2).replace("''", "'")
    return values


def build_files(value, what):
    """The target's `files`: a JSON list of paths inside the checkout (relative, no `..`, no `.git`)."""
    try:
        items = json_total(value) if isinstance(value, str) and value else None
    except ValueError:
        items = None
    if not isinstance(items, list) or not items or any(
            not isinstance(i, str) or not i or i.startswith("/") or "\\" in i or CONTROL.search(i)
            or any(p in ("", ".", "..") or p.casefold() == ".git" for p in i.rstrip("/").split("/")) for i in items):
        raise Stop("%s: the target's files are not a list of paths inside the checkout (relative, without `..` or "
                   "`.git`); nothing was run" % what, 1)
    return items


class _TakeState:
    """One take: its deadline (BUILD_TAKE_LIMIT seconds) and the signature of every source entry it copied, which the
    take checks again once everything is copied (take_files())."""

    def __init__(self, deadline=None):
        self.deadline = time.monotonic() + BUILD_TAKE_LIMIT if deadline is None else deadline
        self.sigs = {}

    def tick(self):
        if time.monotonic() > self.deadline:
            raise Stop("the take step ran longer than %d seconds; nothing was released" % BUILD_TAKE_LIMIT, 1)


def _sig(st, extra=()):
    """What must stay the same about a source entry while the output is taken: kind, identity, size, times, mode."""
    return (stat.S_IFMT(st.st_mode), st.st_dev, st.st_ino, st.st_size, st.st_mtime_ns, st.st_ctime_ns,
            st.st_mode & 0o7777) + tuple(extra)


def _changed(item, name):
    return Stop("files: %s changed while it was being copied (%s): a process the build left behind may still write "
                "it; nothing was released" % (item, name), 1)


def _open_parents(root_fd, item, parts, opened):
    """The folder that holds the last part of `item`, each folder on the way opened relative to the one before
    without following a link; the descriptors go to `opened` for the caller to close."""
    parent = root_fd
    for part in parts[:-1]:
        try:
            parent = os.open(part, _DIR_FLAGS, dir_fd=parent)
        except FileNotFoundError:
            raise Stop("files: %s does not exist after the build; nothing was released" % item, 1)
        except OSError as e:
            if e.errno in (errno.ELOOP, errno.ENOTDIR):
                raise Stop("files: %s goes through %s, which is not a folder (a link on the way to a listed path "
                           "is never followed); nothing was released" % (item, part), 1)
            raise
        opened.append(parent)
    return parent


def _take_item(root_fd, item, release, entries, state):
    """Copies one `files` entry from the folder open as `root_fd` into `release`, adding what it copied to `entries`.
    Every folder on the way is opened relative to the one before, without following a link: a link on the way
    refuses. A listed path that is itself a link is copied as a link, only when it stays inside the folder."""
    parts = item.rstrip("/").split("/")
    opened = []
    try:
        parent = _open_parents(root_fd, item, parts, opened)
        name = parts[-1]
        try:
            info = os.stat(name, dir_fd=parent, follow_symlinks=False)
        except FileNotFoundError:
            raise Stop("files: %s does not exist after the build; nothing was released" % item, 1)
        if stat.S_ISLNK(info.st_mode):
            target = os.readlink(name, dir_fd=parent)
            inside = os.path.normpath(os.path.join(*(parts[:-1] or ["."]), target))
            if target.startswith("/") or inside == ".." or inside.startswith("../"):
                raise Stop("files: %s points outside the build's folder; nothing was released" % item, 1)
        for i in range(1, len(parts)):                                   # the folders on the way
            rel = "/".join(parts[:i])
            if rel not in entries:
                os.mkdir(os.path.join(release, *parts[:i]), 0o755)
                entries[rel] = {"path": rel, "type": "dir", "mode": 0o755}
        _take_plain(parent, name, os.path.join(release, *parts), "/".join(parts), item, entries, state)
    finally:
        for fd in opened:
            os.close(fd)


def _take_plain(parent_fd, name, dest, rel, item, entries, state):
    """Copies the entry `name` of the folder open as `parent_fd` to `dest`, as data: folders, regular files (permission
    bits only) and links (copied as links, never followed). Each entry is opened relative to its parent's descriptor
    without following a link, and the opened object's own fstat decides what it is; anything else refuses. .git stays
    out. A file is read up to the size it had when it was opened, and hashed from the bytes written: more or fewer
    bytes, or another size or time once read, refuses as changed. Each entry's signature goes to `state.sigs`."""
    state.tick()
    info = os.stat(name, dir_fd=parent_fd, follow_symlinks=False)
    if rel in entries and not (stat.S_ISDIR(info.st_mode) and entries[rel]["type"] == "dir"):
        return                                                           # the same path, listed twice
    if stat.S_ISLNK(info.st_mode):
        target = os.readlink(name, dir_fd=parent_fd)
        os.symlink(target, dest)
        entries[rel] = {"path": rel, "type": "link", "target": target}
        state.sigs[rel] = _sig(info, (target,))
        return
    if not (stat.S_ISDIR(info.st_mode) or stat.S_ISREG(info.st_mode)):
        raise Stop("files: %s holds %s, which is not a plain file, folder or symlink; nothing was released"
                   % (item, name), 1)
    try:
        fd = os.open(name, _DIR_FLAGS if stat.S_ISDIR(info.st_mode) else _FILE_FLAGS, dir_fd=parent_fd)
    except OSError as e:
        if e.errno in (errno.ELOOP, errno.ENOTDIR):
            raise _changed(item, name)
        raise
    try:
        opened = os.fstat(fd)
        if stat.S_IFMT(opened.st_mode) != stat.S_IFMT(info.st_mode):
            raise _changed(item, name)
        mode = opened.st_mode & 0o777
        if stat.S_ISDIR(opened.st_mode):
            if rel not in entries:
                os.mkdir(dest, 0o700)
            names = sorted(n for n in os.listdir(fd) if n != ".git")
            for entry in names:
                _take_plain(fd, entry, os.path.join(dest, entry), rel + "/" + entry, item, entries, state)
            os.chmod(dest, mode)
            entries[rel] = {"path": rel, "type": "dir", "mode": mode}
            state.sigs[rel] = _sig(opened, (tuple(names),))
        else:
            digest, size, left = hashlib.sha256(), 0, opened.st_size
            out = os.open(dest, os.O_WRONLY | os.O_CREAT | os.O_EXCL | os.O_NOFOLLOW | getattr(os, "O_CLOEXEC", 0),
                          0o600)
            try:
                while True:
                    state.tick()
                    chunk = os.read(fd, min(1 << 20, left + 1))          # one byte past the size it had: growing
                    if not chunk:
                        break
                    if len(chunk) > left:
                        raise _changed(item, name)
                    left -= len(chunk)
                    digest.update(chunk)
                    size += len(chunk)
                    view = memoryview(chunk)
                    while view:
                        view = view[os.write(out, view):]
                os.fchmod(out, mode)
            finally:
                os.close(out)
            if left or _sig(os.fstat(fd)) != _sig(opened):
                raise _changed(item, name)
            entries[rel] = {"path": rel, "type": "file", "mode": mode, "size": size, "sha256": digest.hexdigest()}
            state.sigs[rel] = _sig(opened)
    finally:
        os.close(fd)


def _seen(parent_fd, name, rel, sigs, state):
    """The signatures of the entry `name` of the folder open as `parent_fd` and of everything below it, as
    _take_plain() records them, read again without copying."""
    state.tick()
    info = os.stat(name, dir_fd=parent_fd, follow_symlinks=False)
    if stat.S_ISLNK(info.st_mode):
        sigs[rel] = _sig(info, (os.readlink(name, dir_fd=parent_fd),))
        return
    if not stat.S_ISDIR(info.st_mode):
        sigs[rel] = _sig(info)
        return
    fd = os.open(name, _DIR_FLAGS, dir_fd=parent_fd)
    try:
        st = os.fstat(fd)
        names = sorted(n for n in os.listdir(fd) if n != ".git")
        for entry in names:
            _seen(fd, entry, rel + "/" + entry, sigs, state)
        sigs[rel] = _sig(st, (tuple(names),))
    finally:
        os.close(fd)


def take_files(src, files, release, deadline=None):
    """Copies each `files` entry from `src` into `release` (_take_item); returns {path: entry} of what it copied.
    Bounded by BUILD_TAKE_LIMIT seconds (or `deadline`, a time.monotonic() value). Once everything is copied, every
    source entry is read again, and one whose kind, identity, size, times, mode, folder names or link target changed
    in between refuses. This catches writes through a descriptor, which change a file's times. It cannot see a write
    through a shared memory map, which changes no metadata: machine_build() makes sure, before and after this runs,
    that no other process holds any file, map or working folder under the run folder (_build_holders())."""
    entries, state = {}, _TakeState(deadline)
    root = os.open(src, _DIR_FLAGS)
    try:
        for item in files:
            try:
                _take_item(root, item, release, entries, state)
            except OSError as e:
                raise Stop("files: %s could not be taken from the build's output (%s); nothing was released"
                           % (item, e.strerror or "an error"), 1)
        again = {}
        for item in files:
            parts, opened = item.rstrip("/").split("/"), []
            try:
                _seen(_open_parents(root, item, parts, opened), parts[-1], "/".join(parts), again, state)
            except OSError:
                raise _changed(item, parts[-1])
            finally:
                for fd in opened:
                    os.close(fd)
        for rel in sorted(set(state.sigs) | set(again)):
            if state.sigs.get(rel) != again.get(rel):
                raise _changed(rel.split("/")[0], rel)
    finally:
        os.close(root)
    return entries


def _build_holders(run, what, deadline):
    """The ids of the other processes that hold a file, a memory map or their working folder anywhere under `run`, as
    the system's lsof (BUILD_LSOF, `+D`, which matches every file under the folder by its identity, other names of it
    included) lists them. It must be shown, or the take refuses: lsof must run within the take's time, exit 0 or 1
    with nothing on stderr, and list this process's own descriptor under `run`, opened for the call, as its control;
    otherwise its silence proves nothing and this raises Stop. With +D, lsof ends with 1 whether or not it lists
    anything, so its exit code carries no signal: the control and an empty stderr carry the proof."""
    remaining = deadline - time.monotonic()
    if remaining <= 0:
        raise Stop("the take step ran longer than %d seconds; nothing was released" % BUILD_TAKE_LIMIT, 1)
    unproven = ("%s: it cannot be shown that no process the build left behind still holds a file under the build "
                "folder (lsof: %s); nothing was released")
    control = os.open(run, os.O_RDONLY | getattr(os, "O_CLOEXEC", 0))
    try:
        p = subprocess.run([BUILD_LSOF, "-n", "-P", "-F", "pfn", "+D", run], env=deploy_env(),
                           stdin=subprocess.DEVNULL, stdout=subprocess.PIPE, stderr=subprocess.PIPE,
                           timeout=min(remaining, 300.0))
    except subprocess.TimeoutExpired:
        raise Stop(unproven % (what, "it did not answer in time"), 1)
    except (OSError, subprocess.SubprocessError):
        raise Stop(unproven % (what, "it could not run"), 1)
    finally:
        os.close(control)
    if p.returncode not in (0, 1) or p.stderr.strip():
        raise Stop(unproven % (what, "exit %d, %s" % (p.returncode, "with a message" if p.stderr.strip() else
                                                      "no message")), 1)
    me, pid, seen_mine, others = os.getpid(), None, False, set()
    for line in p.stdout.decode("utf-8", "replace").splitlines():
        if line.startswith("p"):
            pid = int(line[1:]) if line[1:].isdigit() else -1
            if pid != me:
                others.add(pid)
        elif line.startswith("f") and pid == me and line[1:] == str(control):
            seen_mine = True
    if not seen_mine:
        raise Stop(unproven % (what, "it did not list this command's own descriptor there, its control"), 1)
    return sorted(others)


def _no_holders(run, what, deadline):
    held = _build_holders(run, what, deadline)
    if held:
        raise Stop("%s: a process the build left behind still holds a file, a memory map or its working folder under "
                   "the build folder (process %s), so the output could still change while it is taken. A build must "
                   "leave no process running; nothing was released"
                   % (what, ", ".join(str(p) for p in held[:10])), 1)


def release_manifest(commit, tree, entries):
    """release.manifest: the commit, its tree and every entry of the release folder, sorted by path."""
    return (json.dumps({"commit": commit, "tree": tree, "files": [entries[k] for k in sorted(entries)]},
                       sort_keys=True, indent=1) + "\n").encode("utf-8")


def _sandboxed(argv, run, profile, out, limit):
    """Runs `argv` under sandbox-exec with `profile`: cwd <run>/src, build_env(run), stdin /dev/null, stdout and stderr
    on the descriptor `out`, in a session of its own. (exit code, None) once it ended, or (None, why). Its whole process
    group is killed when it ends, after `limit` seconds, or on SIGINT, SIGTERM or SIGHUP."""
    proc, why = None, None
    old = on_signals(_raise_on)
    try:
        # The stop signals stay blocked from before the fork until proc is set (as in run_contained()).
        mask = signal.pthread_sigmask(signal.SIG_BLOCK, STOP_SIGNALS)
        try:
            proc = subprocess.Popen([BUILD_SANDBOX, "-p", profile] + list(argv), cwd=os.path.join(run, "src"),
                                    env=build_env(run), stdin=subprocess.DEVNULL, stdout=out, stderr=out,
                                    preexec_fn=_child_start(os.setsid, mask))
        except (OSError, subprocess.SubprocessError):
            why = "it could not start"
        finally:
            signal.pthread_sigmask(signal.SIG_SETMASK, mask)
        if proc is not None:
            try:
                proc.wait(timeout=limit)
            except subprocess.TimeoutExpired:
                why = "it ran longer than %d seconds" % limit
    except Signalled as e:
        why = "stopped by signal %d" % e.signum
    finally:
        on_signals(signal.SIG_IGN)
        if proc is not None:
            if proc.poll() is None:
                _contained_stop(proc)
            _contained_kill(proc, signal.SIGKILL)                       # whatever it left running in its group
            proc.wait()
        restore_signals(old)
    return (None, why) if why else (proc.returncode, None)


def machine_build(repo, target, environment, tip, settings, recipe_build):
    """Prepares, builds and takes the output of `target` `environment` for `repo` (owner/name), as the section's comment
    says. `tip` is deploy_settings()'s (source, commit, algo), `settings` the verified bytes of the target's settings
    file at that commit, `recipe_build` the `build` map of the core's installed manifest (command and files: the
    settings keys that hold them; network: whether the build needs it). Returns {run, release, manifest, commit, tree};
    the caller removes the run folder."""
    names = CONTAINED_REPO.fullmatch(repo) if isinstance(repo, str) else None
    if not names or not all(isinstance(x, str) and CONTAINED_NAME.fullmatch(x) for x in (target, environment)):
        raise Stop("a build's repository, target or environment is not a plain name; nothing was run", 1)
    what = "%s %s" % (target, environment)
    if not isinstance(recipe_build, dict) or not all(isinstance(recipe_build.get(k), str) and
                                                     BUILD_KEY.fullmatch(recipe_build[k]) for k in ("command", "files")) \
            or type(recipe_build.get("network", False)) is not bool:
        raise Stop("%s: the recipe's installed manifest declares no build step this command runs (build: command, "
                   "files, network); nothing was run" % what, 3)
    if recipe_build.get("network") is True:
        raise Stop("%s: %s" % (what, BUILD_NETWORK), 3)
    values = build_settings(settings, what)
    command = values.get(recipe_build["command"], "")
    files = build_files(values.get(recipe_build["files"]), what)
    home, profile = deploy_home(), None
    if command.strip():
        platform = BUILD_PLATFORM or sys.platform
        if platform != "darwin":
            raise Stop("%s: %s" % (what, BUILD_LINUX % platform), 3)
        version, why = build_proof(repo)
        if why:
            raise Stop("%s: %s" % (what, BUILD_UNPROVEN % (version or "unknown", why)), 3)
        if not os.path.isabs(BUILD_SANDBOX) or not os.access(BUILD_SANDBOX, os.X_OK):
            raise Stop("%s: sandbox-exec is not at %s; nothing was run" % (what, BUILD_SANDBOX), 3)
        toolchains = build_toolchains(home)
    folder = "%s__%s" % names.groups()
    run = build_run(folder)
    try:
        if command.strip():
            profile = build_profile(home, run, toolchains)
        tree = write_tree(tip["source"], tip["commit"], tip["algo"], os.path.join(run, "src"), what)
        if profile is not None:
            logs = home_folder(CONTAINED_LOGS + (folder,), "deploy's log folder")
            path = os.path.join(logs, "%s-%s-%s-build.log" % (
                time.strftime("%Y%m%dT%H%M%SZ", time.gmtime(CONTAINED_CLOCK())), target, environment))
            log = contained_log(path)
            try:
                rc, why = _sandboxed([BUILD_SH, "-c", command], run, profile, log, BUILD_LIMIT)
                os.write(log, ("\n--- factory: the build ended: %s\n" % (why or "exit code %d" % rc)).encode())
            finally:
                os.close(log)
            if why or rc != 0:
                raise Stop("%s build: %s. Its log (not shown to agents): %s; nothing was released"
                           % (what, why or "failed (exit %d)" % rc, path), 1)
            say("%s build: passed. Its log (not shown to agents): %s" % (what, path))
        # The handoff. First the build's three folders get names the profile never lets it write or read, so a
        # process the build left behind in a session of its own (which the group kill does not reach) can no longer
        # open anything under them by any path: the sandbox checks each open against the path as it is now. Such a
        # process can then change a file there only through what it already holds: a descriptor, a memory map, or
        # its working folder. So the take starts only once lsof shows that no process but this one holds anything
        # under the run folder (_no_holders()), and it is shown again after the copy. A build that leaves a process
        # holding one is refused, and so is a take for which lsof cannot show it. take_files()'s re-check of every
        # entry stays as a second line against descriptor writes.
        deadline = time.monotonic() + BUILD_TAKE_LIMIT
        for name, done in (("src", "taken"), ("home", "home.done"), ("tmp", "tmp.done")):
            try:
                os.rename(os.path.join(run, name), os.path.join(run, done))
            except OSError:
                raise Stop("%s: the build's folders cannot be handed over: something wrote the run folder, which a "
                           "build may never do; nothing was released" % what, 1)
        release = os.path.join(run, "release")
        try:
            os.mkdir(release, 0o700)
        except OSError:
            raise Stop("%s: the release folder cannot be made: something wrote the run folder, which a build may "
                       "never do; nothing was released" % what, 1)
        if profile is not None:
            _no_holders(run, what, deadline)
        entries = take_files(os.path.join(run, "taken"), files, release, deadline)
        if profile is not None:
            _no_holders(run, what, deadline)
        manifest = os.path.join(run, "release.manifest")
        _private_write(manifest, release_manifest(tip["commit"], tree, entries), 0o400)
    except BaseException:
        _remove_tree(run)
        raise
    return {"run": run, "release": release, "manifest": manifest, "commit": tip["commit"], "tree": tree}


def _in_folder(folder, act):
    """`act()` with the working folder set to `folder` for the call (a unix socket's path must be short)."""
    here = os.open(".", os.O_RDONLY | getattr(os, "O_CLOEXEC", 0))
    try:
        os.chdir(folder)
        return act()
    finally:
        os.fchdir(here)
        os.close(here)


def _probe_reached(listener):
    """True when a connection waits on `listener` (accepted and closed at once)."""
    listener.setblocking(False)
    try:
        conn, _ = listener.accept()
    except OSError:
        return False
    conn.close()
    return True


PROBE_TERMINAL = ("the isolation check's probes run only from your own terminal (stdin is a terminal), as `sh "
                  "~/.factory/bin/factory-isolation-check build` or `apply`: a guard against mistakes, not a boundary. "
                  "Nothing was run")


def probe_gate(args, usage):
    """build-probe and apply-probe run only the installed isolation check (~/.factory/bin/factory-isolation-check,
    the machine copy agents' tools may not edit), and only from the person's terminal; else they stop."""
    if len(args) != 1 or not os.path.isabs(args[0]):
        raise Stop("give the isolation check's absolute path; usage: %s" % usage, 64)
    bin_dir = os.path.join(deploy_home(), ".factory", "bin")
    allowed = {os.path.join(d, "factory-isolation-check") for d in (bin_dir, os.path.realpath(bin_dir))}
    if args[0] not in allowed:
        raise Stop("runs only the installed isolation check, %s; %s is not it. Nothing was run"
                   % (os.path.join(bin_dir, "factory-isolation-check"), args[0]), 64)
    terminal = deploy_terminal()
    if not terminal:
        raise Stop(PROBE_TERMINAL, 3)


def cmd_build_probe(args):
    """The isolation check's build probe: the check, copied into a fresh build run folder, runs as
    `sh factory-isolation-check build-inside <home> <socket> <port>` exactly as a build runs (build_profile(),
    build_env(), _sandboxed()). Before it, a unix socket in the run's tmp/ (a folder the build may write) and a port on
    127.0.0.1 listen, and this process connects to each (the control: both are reachable outside the sandbox). After
    it, a connection waiting on either fails the probe. Prints the check's own lines, then one line per listener."""
    usage = COMMANDS["build-probe"][1]
    if args[:1] in (["-h"], ["--help"]):
        say(usage)
        return 0
    probe_gate(args, usage)
    platform = BUILD_PLATFORM or sys.platform
    if platform != "darwin":
        raise Stop(BUILD_LINUX % platform, 3)
    script = _read_nofollow(args[0], "the isolation check")
    if script is None:
        raise Stop("the isolation check (%s) is not there; nothing was run" % args[0], 1)
    home = deploy_home()
    toolchains = build_toolchains(home)
    run = build_run("probe")
    unix = tcp = out = None
    try:
        profile = build_profile(home, run, toolchains)
        _private_write(os.path.join(run, "src", "factory-isolation-check"), script, 0o500)
        tmp = os.path.join(run, "tmp")
        unix = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
        _in_folder(tmp, lambda: unix.bind("p.sock"))
        unix.listen(8)
        tcp = socket.socket(socket.AF_INET, socket.SOCK_STREAM)
        tcp.bind(("127.0.0.1", 0))
        tcp.listen(8)
        port = tcp.getsockname()[1]
        for label, listener, family, address, folder in (("unix-socket", unix, socket.AF_UNIX, "p.sock", tmp),
                                                         ("localhost", tcp, socket.AF_INET, ("127.0.0.1", port), None)):
            client = socket.socket(family, socket.SOCK_STREAM)
            try:
                client.settimeout(5)
                if folder:
                    _in_folder(folder, lambda: client.connect(address))
                else:
                    client.connect(address)
                listener.settimeout(5)
                listener.accept()[0].close()
            except OSError:
                say("INDETERMINATE %s: it cannot be reached even outside the sandbox (proves nothing)" % label)
                say("build-probe: fail")
                return 1
            finally:
                client.close()
            say("CONTROL ok %s" % label)
        out = os.open(os.path.join(run, "probe.out"), os.O_RDWR | os.O_CREAT | os.O_EXCL | os.O_NOFOLLOW |
                      getattr(os, "O_CLOEXEC", 0), 0o600)
        rc, why = _sandboxed([BUILD_SH, "factory-isolation-check", "build-inside", home, "../tmp/p.sock", str(port)],
                             run, profile, out, BUILD_PROBE_LIMIT)
        os.lseek(out, 0, os.SEEK_SET)
        text = os.read(out, 1 << 20).decode("utf-8", "replace")
        lines = [ln[:400] for ln in text.splitlines()][:500]
        for line in lines:
            say(line)
        failed = why is not None or rc != 0 or not lines or lines[-1] != "isolation: pass (build-inside)"
        for label, listener in (("unix-socket", unix), ("localhost", tcp)):
            if _probe_reached(listener):
                say("FAIL %s: a connection from inside the build's sandbox reached it" % label)
                failed = True
            else:
                say("PASS %s" % label)
        if why is not None:
            say("INDETERMINATE build-probe: %s (proves nothing; counts as a failure)" % why)
        say("build-probe: %s" % ("fail" if failed else "pass"))
        return 1 if failed else 0
    finally:
        for s in (unix, tcp):
            if s is not None:
                s.close()
        if out is not None:
            os.close(out)
        _remove_tree(run)


# --- the apply probe (factory apply-probe): the isolation check's `apply` mode ----------------------------------------
#
# The secret phase's profile (apply_profile()) proven on the person's machine, through the launch path a machine
# deploy's apply takes (machine_deploy(), step 7 below): run_contained() with launchd's ssh-agent socket in an
# environment rebuilt from nothing (deploy_env()), the profile rendered for that run's own cwd and TMPDIR, stdout and
# stderr in a deploy log, and one result line on fd 3 (action apply-probe, outcome pass or fail). The check is copied
# into a fresh folder under the build folder (BUILD_FOLDER/apply-probe/, outside ~/.factory and the deploy logs, which
# the profile denies) and runs as `sh <copy> apply-inside <home> <socket>`. Before it, a unix socket in that folder's
# tmp/ listens and this process connects to it (the control: it is reachable outside the sandbox); after it, a
# connection waiting there fails the probe, whatever the check said. The log holds only the probe's own lines (names,
# paths, exit codes; never a canary's content), and the person runs this in their own terminal, so its PASS, FAIL,
# INDETERMINATE and NOTE lines are shown from the log; a pass needs the result line to say pass and the listener to be
# untouched. The probe's log goes to its own folder of the deploy logs (APPLY_PROBE_REPO).
APPLY_PROBE_REPO, APPLY_PROBE_TARGET, APPLY_PROBE_ENV = "factory/isolation-probe", "isolation", "check"
APPLY_PROBE_LINE = re.compile(r"(?:PASS|FAIL|INDETERMINATE|NOTE) [\x20-\x7e]{1,400}|"
                              r"(?:isolation|apply-inside): [\x20-\x7e]{1,400}")
APPLY_LINUX = ("a machine deploy's secret phase runs only on macOS, in the factory's sandbox (sandbox-exec); this "
               "platform (%s) has no profile to probe. Nothing was run")


def cmd_apply_probe(args):
    """The isolation check's apply probe, as the section's comment says. Prints the control, run_contained()'s line,
    the probe's own lines from its log, one line for the listener and `apply-probe: pass` or `fail`."""
    usage = COMMANDS["apply-probe"][1]
    if args[:1] in (["-h"], ["--help"]):
        say(usage)
        return 0
    probe_gate(args, usage)
    platform = BUILD_PLATFORM or sys.platform
    if platform != "darwin":
        raise Stop(APPLY_LINUX % platform, 3)
    if not os.path.isabs(BUILD_SANDBOX) or not os.access(BUILD_SANDBOX, os.X_OK):
        raise Stop("sandbox-exec is not at %s, and the secret phase runs only in its sandbox; nothing was run"
                   % BUILD_SANDBOX, 3)
    sock = agent_socket()
    if not sock:
        raise Stop(MACHINE_NO_AGENT, 3)
    script = _read_nofollow(args[0], "the isolation check")
    if script is None:
        raise Stop("the isolation check (%s) is not there; nothing was run" % args[0], 1)
    home = deploy_home()
    run = build_run("apply-probe")
    unix = None
    try:
        copy = os.path.join(run, "src", "factory-isolation-check")
        _private_write(copy, script, 0o500)
        tmp = os.path.join(run, "tmp")
        unix = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
        _in_folder(tmp, lambda: unix.bind("p.sock"))
        unix.listen(8)
        client = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
        try:
            client.settimeout(5)
            _in_folder(tmp, lambda: client.connect("p.sock"))
            unix.settimeout(5)
            unix.accept()[0].close()
        except OSError:
            say("INDETERMINATE unix-socket: it cannot be reached even outside the sandbox (proves nothing)")
            say("apply-probe: fail")
            return 1
        finally:
            client.close()
        say("CONTROL ok unix-socket")
        env = deploy_env()
        env["SSH_AUTH_SOCK"] = sock
        got = {}
        run_contained([BUILD_SH, copy, "apply-inside", home, os.path.join(tmp, "p.sock")], APPLY_PROBE_REPO,
                      APPLY_PROBE_TARGET, APPLY_PROBE_ENV, "apply-probe", (), child_env=env, collect=got,
                      sandbox=lambda cwd, t: [BUILD_SANDBOX, "-p", apply_profile(home, cwd, t, sock)])
        data = _read_nofollow(got["log"], "the apply probe's log") if got.get("log") else None
        for line in (data or b"").decode("utf-8", "replace").splitlines()[:1000]:
            if APPLY_PROBE_LINE.fullmatch(line):
                say(line)
        failed = got.get("outcome") != "pass"
        if _probe_reached(unix):
            say("FAIL unix-socket: a connection from inside the secret phase's sandbox reached it")
            failed = True
        else:
            say("PASS unix-socket")
        say("apply-probe: %s" % ("fail" if failed else "pass"))
        return 1 if failed else 0
    finally:
        if unix is not None:
            unix.close()
        _remove_tree(run)


# --- machine deploy and rollback: plan, apply in the contained secret phase, record (deploy contract rule 7, step 4) ---
#
# `factory deploy <target> production [--rollback [<full sha>]]` for a `runs_on: machine` recipe, after steps 1-5 above:
#   1. The gate (machine_gate(), before any fetch beyond the settings): agent-token mode on only (D2; mode off refuses
#      for good and names the recipe's own command); a recipe that lists secrets refuses (no keychain read until step
#      5 of rule 7); stdin must be a terminal (DEPLOY_TERMINAL), a guard against mistakes only: it relies on how the
#      agents' tools run commands (an inner `< /dev/tty`, a pseudo-terminal or a runtime that gives commands a
#      terminal would pass it), so it is not a boundary and never proves a person. What keeps the deploy escape off
#      these verbs is its shape: it names factory-machine-status, which runs the status verb and nothing else
#      (cmd_machine_status()), never `factory deploy`. Nothing here carries an approval (D1). Last, the project's
#      isolation record must say pass and rest on a control whose stamp lists the deploy log folder's canary and is
#      older than the record (deploy_proof()), and it must say apply: pass for the macOS version now running
#      (probe_proof(): the isolation check's `apply` mode ran the secret phase's profile through step 7's launch path
#      on this macOS version, cmd_apply_probe() below), as a build needs build: pass.
#   2. Inputs: status_inputs() pins the recipe's installed bin/ files to the default branch's (as for status), and its
#      deploy or rollback action to the installed manifest's. The core's own installed copy runs, never the project's.
#   3. Status: the pinned status verb (machine_status()), its validated fields only (what is live, the previous
#      release, the releases kept, the lock).
#   4. History: first the target's version tags are fetched from GitHub into the checkout through the broker (`fetch
#      --version-tags <target>`: as origin has them, local ones origin lacks removed), so the version counts from every
#      one ever recorded, never from stale local tags; a fetch that fails refuses. Then a private bare clone of the
#      default branch's whole history and those tags, fetched from the checkout over file:// (git's pack protocol, so
#      every object is hashed by its content), checked to end at the verified tip.
#   5. Plan (no SSH, no GitHub, no secret): the pinned script's `plan` with the status (facts.json); its first answer
#      names the release checker run it needs; this command runs that checker (deploy_check()): the copy in the commit
#      plan names (one an earlier release proved), loaded from the private clone and run in this process, with every
#      GitHub read through the broker (the same reads as factory gate's in mode on: commit-pulls, pr-reviews,
#      permission, commit-tree, check runs, statuses, job-view, fetch) and nothing else (any other read raises); then
#      its notes and the versions recorded on the commits plan names. The second answer decides: nothing to do,
#      refused, held (the issue opened or updated through the broker; the person approves by hand, D1), or go.
#   6. Build (a deploy only): machine_build() (step 3 of rule 7), before anything that holds a credential runs.
#   7. Apply (the secret phase): the pinned script's `apply` through run_contained(), with its plan, the release tree
#      and its manifest, under apply_profile() (sandbox-exec): the ssh-agent's socket (from launchd, never the
#      caller's) and the network, its own cwd and TMPDIR; no keychain service, no ~/Library/Keychains, ~/.config/gh,
#      ~/.factory, ~/.git-credentials or the other credential files APPLY_DENY names, no earlier deploy log, no write
#      anywhere else, no other unix socket. It still reads ~/.ssh (ssh reads its configuration and known hosts there,
#      and a private key there too, when the person keeps a GitHub ssh key there rather than only in the agent),
#      ~/.gnupg (gpg-agent may be the ssh-agent) and every file the profile does not name: it denies by name and fails
#      open, which is acceptable only because the action is the pinned script and ssh. Its output reaches nobody but
#      the person's log; only its result word, and a sha this command knew before it started, come back.
#   8. Record (no SSH, no GitHub, no secret): the pinned script's `record` with the plan's record facts, the result
#      word and, after anything but a success, the device's validated status again; this command takes the GitHub
#      steps it names through the broker (deploy_github_steps()): an issue opened; a held issue commented, closed
#      (issue-close, which closes only an open issue labelled status:needs-human that starts with that held deploy's
#      marker) and taken out of the person's queue; the release's version tag written (tag-create, only a new
#      factory/<target>/v<X.Y.Z> on a commit of the default branch, and only on the commit apply reported as released:
#      this command writes a one-call ticket naming that tag and commit in ~/.factory/run/, which the agents' sandbox
#      cannot write, and the broker refuses tag-create without a matching, fresh ticket). A healthy release ends with
#      exit 0 once its version is recorded; one whose tag could not be written ends with exit 1 and names the person's
#      own command.
MACHINE_MODE_OFF = ("a deploy or rollback of a recipe that runs on the machine goes through factory deploy only in "
                    "agent-token mode on (deploy contract, rule 7, D2): in mode off the agents run as you, outside any "
                    "sandbox, so no boundary this command draws would hold. Run the recipe's own command by hand, from "
                    "a clean checkout of the default branch made outside every agent's worktree, as "
                    ".factory/recipes/%s/README.md (Manual commands) says. Nothing was run")
MACHINE_TERMINAL = ("a deploy or rollback of a recipe that runs on the machine runs only from your own terminal (stdin "
                    "is a terminal). This is a guard against mistakes, which relies on how the agents' tools run "
                    "commands; it is not a boundary, not a sign that a person is there, and it carries no approval "
                    "(D1). What keeps the deploy escape off these verbs is that it names factory-machine-status "
                    "only. Nothing was run")
MACHINE_UNPROVEN = ("a deploy or rollback of a recipe that runs on the machine runs only while the project's isolation "
                    "record says pass and rests on a control that included the deploy log folder's canary, and %s. "
                    "Install the current isolation check, then run its control, have the probe run, and record it "
                    "again in your own terminal. Nothing was run")
MACHINE_APPLY_UNPROVEN = ("a deploy or rollback of a recipe that runs on the machine runs only while the project's "
                          "isolation record says apply: pass for this macOS version (%s), and %s. Run the isolation "
                          "check's apply probe in your own terminal (factory-isolation-check apply), then record it "
                          "with --apply pass. Nothing was run")
MACHINE_NO_AGENT = ("the ssh-agent's socket cannot be found through launchd (launchctl getenv SSH_AUTH_SOCK names no "
                    "socket of this account), and the secret phase may reach that socket only. Nothing was run")
# Tests set DEPLOY_TERMINAL on the module; None asks the system whether stdin is a terminal.
DEPLOY_TERMINAL = None
# plan and record run with this PATH and a home of their own: they reach no SSH and no GitHub login.
PLAN_PATH = "/usr/bin:/bin:/usr/sbin:/sbin"
PLAN_LIMIT, PLAN_OUT_MAX = 600.0, 4 << 20
# The secret phase's profile: what it may never read (under the account's home), the keychain's services, and the
# system sockets it may reach besides the ssh-agent's (name resolution).
APPLY_DENY = (("Library", "Keychains"), (".config", "gh"), (".factory",), (".git-credentials",), CONTAINED_LOGS,
              # credentials other tools keep in the home: git and GitHub (a token in .netrc, git's own credential
              # store and configuration, hub), and the common cloud, container and package-registry logins. Not
              # ~/.ssh (ssh reads its configuration and known hosts there) and not ~/.gnupg (gpg-agent may be the
              # ssh-agent, and its socket lives there).
              (".netrc",), (".gitconfig",), (".config", "git"), (".config", "hub"), (".aws",), (".docker",),
              (".npmrc",), (".pypirc",), (".kube",))
APPLY_MACH = ("com.apple.SecurityServer", "com.apple.securityd", "com.apple.securityd.xpc", "com.apple.secd",
              "com.apple.security.agent", "com.apple.security.agent.login", "com.apple.ctkd.token-client")
APPLY_MACH_PREFIX = ("com.apple.security.",)
APPLY_SOCKETS = ("/private/var/run/mDNSResponder",)
CANARY_NAME = "factory-isolation-canary"           # the isolation check's canary file name
CHECKER_REL = ".factory/bin/factory-release-check"
CHECKER_NEEDS = ("main", "prove", "holds", "Trust", "GhError", "Unverifiable", "GH_READS", "WRITE_PERMISSIONS",
                 "WRITE_ROLES", "has_commit")
DEPLOY_OUTCOMES = ("nothing-to-do", "refused", "held", "go")
SEMVER_ONLY = re.compile(r"(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)")
MARKER_NAME = re.compile(r"factory-(?:deploy|rollback)-(?:hold|failed):[a-z0-9_-]{1,64}/production(?:/[0-9a-f]{12})?")
HOLD_MARKER = re.compile(r"factory-(?:deploy|rollback)-hold:[a-z0-9_-]{1,64}/production")   # the broker's issue-close
VERSION_TAG = re.compile(r"factory/[a-z0-9][a-z0-9_-]{0,62}/v[0-9]+\.[0-9]+\.[0-9]+")
TAG_TICKET_TTL = 600                       # seconds a tag ticket stays valid for the broker's tag-create (its TTL too)
DEPLOY_LABEL = re.compile(r"[A-Za-z][A-Za-z0-9:_-]{0,49}")


def deploy_terminal():
    return os.isatty(0) if DEPLOY_TERMINAL is None else bool(DEPLOY_TERMINAL)


def deploy_proof(repo):
    """None when the project's isolation record says pass and rests on a control stamp that lists the deploy log
    folder's canary and was written before the record (so the probe it records could test that folder); else why
    not. A record from before the log-folder canary, or one older than the latest control, does not count."""
    home = deploy_home()
    folder = os.path.join(home, ".factory", "isolation")
    path = os.path.join(folder, repo.replace("/", "__") + ".json")
    data = _read_nofollow(path, "the isolation record")
    if data is None:
        return "there is no isolation record for %s (%s)" % (repo, path)
    try:
        rec = json_total(data)
    except (UnicodeDecodeError, ValueError):
        return "the isolation record cannot be read as JSON"
    probes = rec.get("probes") if isinstance(rec, dict) else None
    if not isinstance(probes, dict) or rec.get("result") != "pass" or probes.get("claude") != "pass":
        return "the isolation record does not say pass"
    stamp = _read_nofollow(os.path.join(folder, "control"), "the isolation control's stamp")
    if stamp is None:
        return "there is no control stamp (%s)" % os.path.join(folder, "control")
    lines = stamp.decode("utf-8", "replace").splitlines()
    canary = os.path.join(home, *(CONTAINED_LOGS + (CANARY_NAME,)))
    if "canary=" + canary not in lines:
        return "the latest control did not include the deploy log folder's canary (a check from before it)"
    times = [ln[5:] for ln in lines if ln.startswith("time=")]
    if len(times) != 1 or not times[0].isdigit():
        return "the control stamp names no time"
    if os.lstat(path).st_mtime < int(times[0]):
        return "the isolation record is older than the latest control, so it may rest on a probe from before it"
    return None


def machine_gate(github, repo, target, env, recipe, manifest):
    """Step 1 of the section's comment: refuses unless a machine deploy or rollback may run at all."""
    what = "%s %s" % (target, env)
    if github.mode != "on":
        raise Stop("%s: %s" % (what, MACHINE_MODE_OFF % recipe), 3)
    if manifest.get("secrets"):
        raise Stop("%s: %s" % (what, MACHINE_KEYED % recipe), 3)
    if not deploy_terminal():
        raise Stop("%s: %s" % (what, MACHINE_TERMINAL), 3)
    why = deploy_proof(repo)
    if why:
        raise Stop("%s: %s" % (what, MACHINE_UNPROVEN % why), 3)
    version, why = probe_proof(repo, "apply")
    if why:
        raise Stop("%s: %s" % (what, MACHINE_APPLY_UNPROVEN % (version or "unknown", why)), 3)


def _profile_path(p):
    if not BUILD_PATH_SAFE.fullmatch(p) or "/../" in p + "/" or "/./" in p + "/":
        raise Stop("a path of the secret phase's sandbox profile holds characters this command does not write into "
                   "one; nothing was run", 1)
    return '"%s"' % p


def apply_profile(home, cwd, tmp, sock):
    """The Seatbelt profile of the secret phase (the section's comment, step 7). Everything not named is allowed, as
    the action needs the system, ssh, its own release tree and the network; what holds a credential is denied (its
    data, extended attributes and writes; its metadata stays readable, so the action's stdout and stderr, a log inside
    the denied log folder, still answer fstat), and the deny rules come after the allows they must win over. It fails
    open for anything not named, which is acceptable only because the action is the pinned script and ssh. The
    isolation check's apply probe (cmd_apply_probe()) runs this profile through the same launch path on the person's
    machine, keychain canary included, and a deploy needs its pass for the macOS version now running."""
    homes = list(dict.fromkeys((home, os.path.realpath(home))))
    deny = ["(subpath %s)" % _profile_path(os.path.join(h, *parts)) for h in homes for parts in APPLY_DENY]
    own = ["(subpath %s)" % _profile_path(p) for p in dict.fromkeys((cwd, os.path.realpath(cwd), tmp,
                                                                     os.path.realpath(tmp)))]
    sockets = ["(remote unix-socket (path-literal %s))" % _profile_path(p)
               for p in dict.fromkeys((sock, os.path.realpath(sock)) + APPLY_SOCKETS)]
    mach = ['(global-name "%s")' % n for n in APPLY_MACH] + ['(global-name-prefix "%s")' % n for n in APPLY_MACH_PREFIX]
    return "\n".join((
        "(version 1)",
        "(allow default)",
        "(deny mach-lookup %s)" % " ".join(mach),
        "(deny network-outbound (remote unix-socket))",
        "(allow network-outbound %s)" % " ".join(sockets),
        "(deny file-read-data file-read-xattr file-write* %s)" % " ".join(deny),
        "(deny file-write*)",
        "(allow file-read* file-write* %s)" % " ".join(own),
        '(allow file-write* (literal "/dev/null") (literal "/dev/dtracehelper"))',
        ""))


def status_fields(shown):
    """The device's status from the validated status lines: exists, live, previous, releases (12 hex each), lock."""
    f = {"exists": True, "live": "", "previous": "", "releases": [], "lock": "free"}
    for line in shown or ():
        key, _, value = line.partition(": ")
        if key == "live":
            f["exists"] = value != "nothing deployed"
            f["live"] = value if SHA.fullmatch(value) else ""
        elif key == "previous":
            f["previous"] = value if SHA.fullmatch(value) else ""
        elif key == "releases kept":
            f["releases"] = [] if value == "none" else value.split()
        elif key == "lock":
            f["lock"] = "free" if value == "free" else "held"
    return f


def deploy_history(root, tip, target, work, what):
    """Step 4 of the section's comment: the private bare clone, ending at the verified tip."""
    history = os.path.join(work, "history.git")
    _command(["git", "init", "--quiet", "--bare", history], work, "making a private repository")
    url = "file://" + urllib_quote(os.path.realpath(root))
    ref = tip["ref"] if tip["ref"].startswith("refs/") else "refs/remotes/" + tip["ref"]   # origin/<branch>
    _command(["git", "fetch", "--quiet", "--no-tags", url, "+%s:refs/heads/%s" % (ref, tip["branch"]),
              "+refs/tags/factory/%s/*:refs/tags/factory/%s/*" % (target, target)], history,
             "fetching the default branch's history into a private repository")
    head = _command(["git", "rev-parse", "--verify", "refs/heads/%s^{commit}" % tip["branch"]], history,
                    "reading the private repository").strip()
    if head != tip["commit"]:
        raise Stop("%s: the private history does not end at the verified tip of %s; nothing was run"
                   % (what, tip["branch"]), 1)
    return history


def urllib_quote(path):
    import urllib.parse
    return urllib.parse.quote(path, safe="/")


def deploy_checker(history, source, what):
    """The release checker of the commit `source` (one an earlier release proved), read from the private clone and
    loaded as a module, or None when that commit holds none as a regular file."""
    if not source:
        return None
    listed = _command(["git", "ls-tree", "-z", source, "--", CHECKER_REL], history, "reading the release checker's "
                      "place", raw=True)
    info, _, name = listed.split(b"\0")[0].partition(b"\t")
    parts = info.split(b" ")
    if name != CHECKER_REL.encode() or len(parts) != 3 or parts[0] not in (b"100644", b"100755") or parts[1] != b"blob":
        return None
    source_bytes = _command(["git", "cat-file", "blob", parts[2].decode("ascii", "replace")], history,
                            "reading the release checker", raw=True)
    path = "%s@%s" % (CHECKER_REL, source[:12])
    try:
        loader = importlib.machinery.SourceFileLoader("factory_release_check_deploy", path)
        mod = importlib.util.module_from_spec(importlib.util.spec_from_loader(loader.name, loader))
        exec(compile(source_bytes, path, "exec", dont_inherit=True), mod.__dict__)
    except (Exception, SystemExit):  # noqa: B902 (any failure to load it is the one refusal below)
        raise Stop("%s: the release checker in %s cannot be loaded; nothing was run" % (what, source[:12]), 1)
    missing = [n for n in CHECKER_NEEDS if not hasattr(mod, n)]
    if missing:
        raise Stop("%s: the release checker in %s lacks %s, which factory deploy reads the range with; nothing was run"
                   % (what, source[:12], ", ".join(missing)), 1)
    return mod


class DeployGitHub(GateGitHub):
    """The gate's GitHub reads (merged_as, conversation), in deploy's own environment and with its broker."""

    def __init__(self, project):
        GitHub.__init__(self, project, env=deploy_env(), broker=deploy_broker())
        self._writers = {}


class DeployReads(GateTipReads):
    """GateTipReads for a release range in the private clone: a pull request's head is fetched through the broker
    into the checkout, then into the private clone over file:// (hashed by content), never from anywhere else."""

    def __init__(self, github, rc, history):
        GateTipReads.__init__(self, github, rc, None)
        self.history = history

    def fetch_pull_head(self, remote, number, head):
        if self.rc.has_commit(head):
            return True
        try:
            self.github._run([], ["fetch", "--pr", str(number)], "fetching pull request #%s" % number)
            _command(["git", "fetch", "--quiet", "--no-tags", "file://" + urllib_quote(os.path.realpath(
                self.github.project.root)), "+refs/remotes/origin/pr/%d:refs/pr/%d" % (number, number)],
                self.history, "fetching pull request #%s into the private repository" % number)
        except (GitHubError, ValueError, TypeError):
            return False
        return self.rc.has_commit(head)


def deploy_reads(github, rc, history):
    """Points `rc`'s GitHub reads at the broker for one run (the section's comment, step 5): its pull request lookup,
    a pull request's conversation, a writer's permission and prove()'s reads. Any other read raises GhError."""
    conversations = {}

    def gh_error(e):
        return rc.GhError(0, str(e))

    def conversation(pr):
        n = pr["number"]
        if n not in conversations:
            try:
                conversations[n] = github.conversation(n, pr.get("body") if isinstance(pr.get("body"), str) else None)
            except GitHubError as e:
                raise gh_error(e)
        return conversations[n]

    def merged_pr(repo, sha, branch):
        try:
            prs = github.merged_as(sha, branch)
        except GitHubError as e:
            raise gh_error(e)
        if prs:
            conversation(prs[0])
        return prs[0] if prs else None

    def gh_pages(path):
        m = re.fullmatch(r"repos/[^/]+/[^/]+/issues/([0-9]{1,10})/comments", path)
        if m and int(m.group(1)) in conversations:
            return conversations[int(m.group(1))][0]
        raise rc.GhError(0, "factory deploy reads no other GitHub page")

    def refuse_read(path, *a, **k):
        raise rc.GhError(0, "factory deploy reads no other GitHub page")

    writers = {}

    def writer(self, login):
        if not isinstance(login, str) or not GATE_LOGIN.fullmatch(login):
            return False
        if login not in writers:
            what = "reading the repository permission of %s" % login
            try:
                answer = github._json([], ["permission", login], what)
            except GitHubError as e:
                raise rc.Unverifiable(str(e))
            if not isinstance(answer, dict) or answer.get("login") != login:
                raise rc.Unverifiable("%s: the broker's answer is not that login's permission" % what)
            writers[login] = (answer.get("permission") in rc.WRITE_PERMISSIONS or
                              answer.get("role_name") in rc.WRITE_ROLES)
        return writers[login]

    reads = DeployReads(github, rc, history)
    rc.merged_pr, rc.gh_pages, rc.gh_json = merged_pr, gh_pages, refuse_read
    rc.loose_sources = lambda repo, pr: conversation(pr)[1]
    rc.Trust.writer = writer
    for name in ("commit_tree", "check_runs", "job_ran", "status_history", "combined_status", "fetch_pull_head"):
        setattr(rc.GH_READS, name, getattr(reads, name))
    rc.GIT_ENV = dict(deploy_env(), GIT_NO_REPLACE_OBJECTS="1", LC_ALL="C")


def run_checker(rc, history, argv):
    """(exit code, lines) of one run of the loaded release checker in the private clone; stdout is kept, stderr is its
    own (it names commits and pull requests, never a secret)."""
    out, code = io.StringIO(), [0]

    def act():
        try:
            with contextlib.redirect_stdout(out):
                rc.main(argv)
        except SystemExit as e:
            code[0] = e.code if isinstance(e.code, int) else 1
    _in_folder(history, act)
    return code[0], [ln for ln in out.getvalue().splitlines() if ln.strip()]


def deploy_check(github, history, need, repo, branch, target, what):
    """Step 5's checker runs for plan's first answer `need`: (findings, notes, versions) for its facts. `from` starts
    the proof, "" for the released commit alone; the release notes start at `notes_from`, which is `from` unless that
    is "": then it may name the live commit, which starts no proof without a version tag (deploy contract, rules 2 and
    5). Like every key, a missing or odd one refuses: plan is this core's own copy, so it always gives them all."""
    for key in ("source", "from", "notes_from", "to", "changelog"):
        if not isinstance(need.get(key), str):
            raise Stop("%s: the plan asks for a checker run this command does not make; nothing was run" % what, 1)
    if any(x and not SHA.fullmatch(x) for x in (need["source"], need["from"], need["notes_from"])) or \
            need["from"] and need["notes_from"] != need["from"] or not SHA.fullmatch(need["to"]) or \
            not isinstance(need.get("migrations"), list) or not isinstance(need.get("versions"), list) or \
            not all(isinstance(v, str) and SHA.fullmatch(v) for v in need["versions"]) or \
            any(not isinstance(need.get(k), bool) for k in ("prove", "holds", "target")):
        raise Stop("%s: the plan asks for a checker run this command does not make; nothing was run" % what, 1)
    rc = deploy_checker(history, need["source"], what)
    if rc is None:
        return {"code": None, "lines": [], "checker": False}, [], {}
    deploy_reads(github, rc, history)
    argv = ["check", "--from", need["from"], "--to", need["to"], "--migrations", json.dumps(need["migrations"])]
    if need["prove"] or need["holds"]:
        argv += ["--repo", repo, "--branch", branch]
    argv += (["--prove"] if need["prove"] else []) + (["--holds"] if need["holds"] else [])
    argv += ["--target", target] if need["target"] else []
    PROGRESS.step("checking the release range with the release checker of %s" % need["source"][:12])
    code, lines = run_checker(rc, history, argv)
    notes = []
    if code == 0 and need["target"]:
        versions = [VERSION_ONLY.match(ln) for ln in lines if ln.startswith("version: ")]
        if len(versions) == 1 and versions[0]:
            _, notes = run_checker(rc, history, ["notes", "--from", need["notes_from"], "--to", need["to"],
                                                 "--changelog", need["changelog"], "--version",
                                                 versions[0].group(1)])
    recorded = {}
    for sha in need["versions"]:
        c, found = run_checker(rc, history, ["version", "--target", target, "--at", sha])
        recorded[sha] = found[0] if c == 0 and len(found) == 1 and SEMVER_ONLY.fullmatch(found[0]) else ""
    return {"code": code, "lines": lines, "checker": True}, notes, recorded


VERSION_ONLY = re.compile(r"version: ([0-9]+\.[0-9]+\.[0-9]+) ")


def run_json(argv, cwd, what):
    """The one JSON object a pinned plan or record run prints on stdout, run with PLAN_PATH, a home of its own and no
    SSH socket, so it reaches no SSH and no GitHub login. Its stderr is shown only as a short, checked line."""
    env = {k: os.environ[k] for k in DEPLOY_ENV_KEEP if k in os.environ}
    env.update(PATH=PLAN_PATH, HOME=cwd, TMPDIR=cwd, GIT_CONFIG_GLOBAL=os.devnull, GIT_CONFIG_NOSYSTEM="1",
               GIT_TERMINAL_PROMPT="0")
    try:
        p = subprocess.run(argv, cwd=cwd, env=env, stdin=subprocess.DEVNULL, stdout=subprocess.PIPE,
                           stderr=subprocess.PIPE, timeout=PLAN_LIMIT)
    except (OSError, subprocess.SubprocessError):
        raise Stop("%s did not run to its end; nothing more was done" % what, 1)
    err = p.stderr.decode("utf-8", "replace").strip().splitlines()
    shown = short(err[-1]) if err and not CONTROL.search(err[-1]) else "no message"
    if p.returncode != 0 or len(p.stdout) > PLAN_OUT_MAX:
        raise Stop("%s ended with exit %d (%s); nothing more was done" % (what, p.returncode, shown), 1)
    try:
        out = json_total(p.stdout)
    except (UnicodeDecodeError, ValueError):
        out = None
    if not isinstance(out, dict):
        raise Stop("%s gave no JSON object; nothing more was done" % what, 1)
    return out


def _lines(value):
    if not isinstance(value, list) or not all(isinstance(x, str) for x in value):
        raise Stop("an answer of the recipe's plan or record has lines that are not text; nothing more was done", 1)
    return value


def deploy_issue_find(github, marker, label):
    """The number and URL of the one open issue whose body starts with the marker, among the open issues with
    `label`; (None, None) when there is none."""
    what = "reading the open issues labelled %s" % label
    listed = github._json([], ["issue-list", "--state", "open", "--label", label, "--limit", "100"], what)
    if not isinstance(listed, list):
        raise GitHubError("%s: the answer is not a list" % what)
    for i in listed:
        n = i.get("number") if isinstance(i, dict) else None
        if not _int(n):
            continue
        view = github._json([], ["issue-view", str(n)], "reading issue #%d" % n)
        body = view.get("body") if isinstance(view, dict) else None
        if isinstance(body, str) and body.startswith("<!-- %s -->" % marker):
            url = view.get("url") if isinstance(view.get("url"), str) else "#%d" % n
            return n, url
    return None, None


def deploy_issue_open(github, marker, title, body, labels):
    """Opens, or updates the body of, the one issue that starts with the marker; returns its URL or a note."""
    if not MARKER_NAME.fullmatch(marker) or not isinstance(title, str) or not isinstance(body, str) or \
            not labels or not all(isinstance(x, str) and DEPLOY_LABEL.fullmatch(x) for x in labels):
        raise Stop("the recipe asked for an issue this command does not open; nothing more was done", 1)
    full = "<!-- %s -->\n%s" % (marker, body)
    try:
        n, url = deploy_issue_find(github, marker, labels[0])
        if n:
            github._post([], ["issue-body", str(n)], full, "updating issue #%d" % n)
            return url
        on = ["issue-create", "--title", short(title, 250)]
        for label in labels:
            on += ["--label", label]
        try:
            out = github._post([], on, full, "opening an issue")
        except GitHubError:
            out = github._post([], ["issue-create", "--title", short(title, 250)], full, "opening an issue")
        found = [ln.strip() for ln in out.splitlines() if ln.strip().startswith("https://")]
        return found[-1] if found else "(opened; its link was not shown)"
    except GitHubError as e:
        return "(could not open or update the issue through the broker: %s; the text is above)" % e


def tag_ticket_path(repo):
    return os.path.join(deploy_home(), ".factory", "run", "tag-%s.json" % repo.replace("/", "__"))


def tag_ticket_write(repo, tag, sha):
    """The one-call ticket the broker's tag-create asks for: this release's tag and commit, in ~/.factory/run/ (a
    folder the agents' sandbox cannot write and their file tools may not edit), valid for TAG_TICKET_TTL seconds.
    Returns its path; the caller removes it after the call, and the broker removes it when it used it."""
    path = tag_ticket_path(repo)
    os.makedirs(os.path.dirname(path), mode=0o700, exist_ok=True)
    if os.path.lexists(path):
        os.unlink(path)
    data = {"repo": repo, "tag": tag, "sha": sha, "expires": int(time.time()) + TAG_TICKET_TTL}
    try:
        _private_write(path, json.dumps(data).encode("utf-8"), 0o600)
    except BaseException:
        # Created but not fully written (a full disk): no partial ticket stays behind.
        tag_ticket_remove(path)
        raise
    return path


def tag_ticket_remove(path):
    """Removes the ticket. Returns None, or why it could not be removed (the broker refuses a used or expired ticket
    anyway, so a leftover is worth a warning, never a stop)."""
    try:
        os.unlink(path)
    except FileNotFoundError:
        pass
    except OSError as e:
        return e.strerror or e.__class__.__name__
    return None


def deploy_github_steps(github, repo, steps, released=None):
    """record's GitHub steps through the broker. Returns (lines to show, whether every step that must happen did).
    `released` is the commit this run's apply reported as released (None after anything else): a version tag is
    written only on it, through a ticket that names that tag and commit for the broker's one tag-create call."""
    lines, complete = [], True
    if not isinstance(steps, list):
        raise Stop("the recipe's record names its GitHub steps in a shape this command does not read", 1)
    for s in steps:
        op = s.get("op") if isinstance(s, dict) else None
        if op == "open":
            url = deploy_issue_open(github, s.get("marker"), s.get("title"), s.get("body"), s.get("labels"))
            lines.append("Issue: %s" % url)
        elif op == "close" and isinstance(s.get("marker"), str) and HOLD_MARKER.fullmatch(s["marker"]) and \
                isinstance(s.get("comment"), str):
            # Commented, closed while it still carries the label the broker's issue-close checks, then out of the
            # person's queue. A held issue that is already gone needs nothing.
            url, closed = None, False
            try:
                n, url = deploy_issue_find(github, s["marker"], "status:needs-human")
                if n:
                    github.comment(n, s["comment"])
                    github._run([], ["issue-close", str(n), "--marker", s["marker"]], "closing issue #%d" % n)
                    closed = True
                    github.edit_labels(n, (), ("status:needs-human",))
                    lines.append("The held issue %s is answered and closed." % url)
            except GitHubError as e:
                if closed:
                    lines.append("The held issue %s is answered and closed, but its status:needs-human label could not "
                                 "be removed through the broker (%s); remove the label on GitHub." % (url, e))
                else:
                    lines.append("The held issue %s could not be answered and closed through the broker (%s); close "
                                 "it on GitHub." % (url or "", e))
        elif op == "tag" and isinstance(s.get("tag"), str) and VERSION_TAG.fullmatch(s["tag"]) and \
                isinstance(s.get("sha"), str) and SHA.fullmatch(s["sha"]):
            if released is None or s["sha"] != released:
                complete = False
                lines.append("NOT RECORDED: the recipe's record asked for the version tag %s on %s, which is not the "
                             "commit this run released; nothing was tagged." % (s["tag"], s["sha"]))
                continue
            try:
                ticket = tag_ticket_write(repo, s["tag"], s["sha"])
            except OSError as e:
                complete = False
                lines.append("NOT RECORDED: the version tag %s on %s (the ticket for the broker could not be written "
                             "in %s: %s). The release is live and healthy without a version; record it yourself, in "
                             "your own terminal: gh api repos/%s/git/refs -f ref=refs/tags/%s -f sha=%s"
                             % (s["tag"], s["sha"], os.path.dirname(tag_ticket_path(repo)),
                                e.strerror or e.__class__.__name__, repo, s["tag"], s["sha"]))
                continue
            try:
                github._run([], ["tag-create", s["tag"], s["sha"]], "writing the version tag %s" % s["tag"])
                lines.append("Version recorded: the tag %s on %s." % (s["tag"], s["sha"]))
            except GitHubError as e:
                complete = False
                lines.append("NOT RECORDED: the version tag %s on %s (%s). The release is live and healthy without a "
                             "version; record it yourself, in your own terminal: gh api repos/%s/git/refs -f "
                             "ref=refs/tags/%s -f sha=%s" % (s["tag"], s["sha"], e, repo, s["tag"], s["sha"]))
            finally:
                why = tag_ticket_remove(ticket)
                if why:
                    lines.append("Warning: the ticket %s could not be removed (%s); remove it yourself: rm %s"
                                 % (ticket, why, shlex.quote(ticket)))
        else:
            raise Stop("the recipe's record names a GitHub step this command does not take; nothing more was done", 1)
    return lines, complete


def machine_deploy(project, github, target, environment, action, version, pinned, tip):
    """Runs a machine deploy or rollback as the section's comment says, and returns the exit code to end with."""
    what = "%s %s" % (target, environment)
    repo, verb = project.repo(), "deploy" if action == "deploy" else "rollback"
    if version is not None and not SHA.fullmatch(version):
        raise Stop("%s: a machine rollback restores a release named by its full 40-character SHA; nothing was run"
                   % what, 64)
    if not os.path.isabs(sys.executable or ""):
        raise Stop("%s: python3 has no absolute path here; nothing was run" % what, 1)
    if not os.path.isabs(BUILD_SANDBOX) or not os.access(BUILD_SANDBOX, os.X_OK):
        raise Stop("%s: sandbox-exec is not at %s, and the secret phase runs only in its sandbox; nothing was run"
                   % (what, BUILD_SANDBOX), 3)
    sock = agent_socket()
    if not sock:
        raise Stop("%s: %s" % (what, MACHINE_NO_AGENT), 3)
    github = DeployGitHub(project)
    if github.mode != "on":
        raise Stop("%s: the broker no longer says agent-token mode on for this project, and a machine deploy or "
                   "rollback runs only there (D2); nothing was run" % what, 3)
    collect = {}
    rc = machine_status(project, target, environment, pinned, collect)
    if rc != 0 or collect.get("outcome") != "validated":
        raise Stop("%s: the device's status cannot be read, so nothing is planned; nothing more was run" % what, 1)
    status = status_fields(collect["shown"])
    work = private_folder()
    built = None
    try:
        checkout, scripts = pinned_copy(work, target, pinned)
        script = os.path.join(scripts, pinned["script"])
        try:
            github._run([], ["fetch", "--version-tags", target], "fetching the version tags of %s" % target)
        except GitHubError as e:
            raise Stop("%s: %s, so the version would count from stale tags; nothing more was run" % (what, e), 1)
        history = deploy_history(project.root, tip, target, work, what)
        facts = {"action": verb, "sha": tip["commit"], "to": version or "", "status": status}

        def plan():
            path = os.path.join(work, "facts.json")
            if os.path.lexists(path):
                os.unlink(path)
            _private_write(path, json.dumps(facts).encode("utf-8"), 0o400)
            return run_json([sys.executable, "-I", script, "plan", "--checkout", checkout, "--target", target,
                             "--history", history, "--facts", path], work, "%s: the recipe's plan" % what)
        PROGRESS.step("planning the %s" % verb)
        out = plan()
        if out.get("stage") == "check":
            findings, notes, recorded = deploy_check(github, history, out, repo, tip["branch"], target, what)
            facts.update(findings=findings, notes=notes, versions=recorded)
            out = plan()
        if out.get("stage") != "done" or out.get("outcome") not in DEPLOY_OUTCOMES:
            raise Stop("%s: the recipe's plan gave no decision this command reads; nothing more was done" % what, 1)
        for line in _lines(out.get("lines", [])):
            say(line)
        if out["outcome"] == "nothing-to-do":
            return 0
        if out["outcome"] == "refused":
            return 3
        if out["outcome"] == "held":
            issue = out.get("issue") if isinstance(out.get("issue"), dict) else {}
            say("Held: %s" % deploy_issue_open(github, issue.get("marker"), issue.get("title"), issue.get("body"),
                                               issue.get("labels")))
            return 0
        plan_apply, plan_record = out.get("apply"), out.get("record")
        known = deploy_apply_known(plan_apply, verb, tip["commit"], status, what)
        if verb == "deploy":
            PROGRESS.step("building the release")
            built = machine_build(repo, target, environment, tip, pinned["settings"], pinned["build"])
            run_folder = built["run"]
        else:
            built = {"run": build_run("%s__%s" % CONTAINED_REPO.fullmatch(repo).groups())}
            run_folder = built["run"]
        applied = os.path.join(run_folder, "apply")
        os.mkdir(applied, 0o700)
        a_checkout, a_scripts = pinned_copy(applied, target, pinned)
        plan_path = os.path.join(applied, "plan.json")
        _private_write(plan_path, json.dumps(plan_apply).encode("utf-8"), 0o400)
        argv = [sys.executable, "-I", os.path.join(a_scripts, pinned["script"]), "apply", "--checkout", a_checkout,
                "--target", target, "--plan", plan_path]
        if verb == "deploy":
            argv += ["--release-tree", built["release"], "--release-manifest", built["manifest"]]
        env = deploy_env()
        env["SSH_AUTH_SOCK"] = sock
        home = deploy_home()
        result = {}
        PROGRESS.step("running the %s on the device (its output goes to your log only)" % verb)
        run_contained(argv, repo, target, environment, verb, known, child_env=env, collect=result,
                      sandbox=lambda cwd, tmp: [BUILD_SANDBOX, "-p", apply_profile(home, cwd, tmp, sock)])
        outcome = result.get("outcome")
        after = None
        if outcome not in ("released", "rolled-back"):
            again = {}
            machine_status(project, target, environment, pinned, again)
            after = status_fields(again["shown"]) if again.get("outcome") == "validated" else None
        path = os.path.join(work, "record.json")
        _private_write(path, json.dumps({"record": plan_record, "outcome": outcome, "after": after}).encode("utf-8"),
                       0o400)
        rec = run_json([sys.executable, "-I", script, "record", "--checkout", checkout, "--target", target, "--facts",
                        path], work, "%s: the recipe's record" % what)
        for line in _lines(rec.get("lines", [])):
            say(line)
        released = result.get("sha") if verb == "deploy" and outcome == "released" else None
        lines, complete = deploy_github_steps(github, repo, rec.get("github", []), released)
        for line in lines:
            say(line)
        code = rec.get("exit")
        code = code if code in (0, 1, 3) else 1
        return 1 if code == 0 and not complete else code
    finally:
        _remove_tree(work)
        if built is not None:
            _remove_tree(built["run"])


def deploy_apply_known(p, verb, tip, status, what):
    """The SHAs apply's result may name, from plan's apply facts, after checking them against what this command
    knows: a deploy releases the verified tip and expects what the device said is live, and may revert only to that;
    a rollback expects that live release and returns to one the device keeps."""
    keys = {"deploy": ("action", "expect", "revert", "sha"), "rollback": ("action", "expect", "to")}[verb]
    if not isinstance(p, dict) or sorted(p) != list(keys) or p.get("action") != verb or \
            not all(isinstance(p[k], str) for k in keys):
        raise Stop("%s: the recipe's plan gave no apply step this command runs; nothing was run" % what, 1)
    live = status["live"]
    if verb == "deploy":
        ok = p["sha"] == tip and p["expect"] in ("", live) and p["revert"] in ("", live) and \
            (p["revert"] == "" or p["expect"] == live)
        known = [s for s in (p["sha"], p["revert"]) if s]
    else:
        ok = bool(live) and p["expect"] == live and SHA.fullmatch(p["to"]) is not None and p["to"] != live and \
            any(p["to"].startswith(r) for r in status["releases"])
        known = [p["to"]]
    if not ok:
        raise Stop("%s: the recipe's plan does not match what the device and the default branch say; nothing was run"
                   % what, 1)
    return known


def cmd_deploy(args):
    usage = COMMANDS["deploy"][1]
    if args[:1] in (["-h"], ["--help"]):
        say(usage)
        return 0
    target, env, action, version, approve = deploy_args(args, usage)
    if approve:
        refusal = store_refusal(env, None, action) or APPROVAL_REFUSED
        raise Stop("%s %s: %s" % (target, env, refusal), 3)
    return deploy_run(target, env, action, version)


# --- machine-status: the deploy escape's only command (D3) ----------------------------------------------------------
#
# `factory machine-status <target> <env>` runs a machine recipe's fixed, read-only status verb and nothing else: the
# same steps as `factory deploy <target> <env> --status`, with no word of its arguments that could choose another
# action. It takes exactly two plain names (no option at all, so no --rollback, --approve or anything else), and it
# refuses a recipe that does not run on the machine. machine/factory-machine-status, installed next to this file in
# ~/.factory/bin, starts it from a fixed PATH, and that tool is the one command the deploy escape lets out of the
# agents' sandbox (machine/claude-deploy-escape.json): unlike `factory deploy *`, it has no path to a deploy, a
# rollback or an approval, whatever its arguments say.
MACHINE_STATUS_ONLY = ("factory machine-status reads only the status of a recipe that runs on the machine; this "
                       "target's recipe runs in CI (factory deploy <target> <env> --status lists its runs). Nothing "
                       "was run")


def cmd_machine_status(args):
    usage = COMMANDS["machine-status"][1]
    if args in (["-h"], ["--help"]):
        say(usage)
        return 0
    if len(args) != 2 or not all(CONTAINED_NAME.fullmatch(a) for a in args):
        raise Stop("takes exactly a target and an environment, plain names, and no option (it runs the status verb "
                   "and nothing else); usage: %s" % usage, 64)
    return deploy_run(args[0], args[1], "status", None, status_only=True)


def deploy_run(target, env, action, version, status_only=False):
    """factory deploy's steps 3 to 7 for an action already parsed (the section's comment); `status_only`: the
    machine-status command, which runs the machine status verb or refuses."""
    project = Project(env=deploy_env())
    t = deploy_target(project.config(), target, env, "factory.yaml")
    store = _doctor.recipe_store(project.root, t["recipe"])
    refusal = store_refusal(env, store, action)
    if refusal:
        raise Stop("%s %s: %s" % (target, env, refusal), 3)
    github = GitHub(project, env=deploy_env(), broker=deploy_broker())
    require_not_paused(project, github, env=deploy_env())
    work = private_folder()
    tip, pinned = {}, None
    try:
        branch, t, manifest = deploy_settings(project, github, target, env, t["recipe"], work, tip)
        if status_only and (action != "status" or manifest["runs_on"] != "machine"):
            raise Stop("%s %s: %s" % (target, env, MACHINE_STATUS_ONLY), 3)
        if manifest["runs_on"] == "machine":
            if action != "status":
                machine_gate(github, project.repo(), target, env, t["recipe"], manifest)
            pinned = status_inputs(target, env, t["recipe"], manifest, tip, action)
    finally:
        shutil.rmtree(work, ignore_errors=True)
    store = manifest.get("store", False)
    refusal = store_refusal(env, store, action)
    if refusal:
        raise Stop("%s %s: %s" % (target, env, refusal), 3)
    if manifest["runs_on"] == "machine":
        if action == "status":
            return machine_status(project, target, env, pinned)
        if status_only:
            raise Stop("%s %s: %s" % (target, env, MACHINE_STATUS_ONLY), 3)
        return machine_deploy(project, github, target, env, action, version, pinned, tip)
    return deploy_ci(project, github, target, env, branch, t["recipe"], manifest, store, action, version)


# --- review-checkout: may this pull request's head be checked out and run here ---------------------------------------
# A review runs the project's commands from the pull request's own files, with this account's rights, and so do a
# validation, a fix round and the lead's own runs of a head (a narrow heavy run, evidence by hand). So the decision
# comes first and from code the pull request cannot have changed:
#   - the checkout this runs in is on a commit of the default branch with a clean tree (require_default_checkout(),
#     before anything of the checkout is read), so the factory.yaml it reads is the default branch's own. That is the
#     second guard for the tool itself: a pull request's copy of it would not ask. The first is the reviewer's own, with
#     plain git, before it runs any file of the worktree (the reviewer agent's step 0, and its brief). That proof also
#     lists ignored files in .factory/bin, since Python would load a cached module there that git status does not show;
#   - GitHub's answer must say the pull request is open, its head is the SHA the caller expects, and the head is in
#     project.repo and not a fork. An answer that leaves one of these out is refused, never read as "not a fork"
#     (factory verify's refuse_fork() leaves that case to its branch check; here both must hold);
#   - the fetched head is that SHA, and it is the tip of the pull request's branch on origin. The newest answer on the
#     head is read after the fetch: origin's own list of its branches, or, with --from, the pull request itself.
# Nothing else is read: no label and no comment lets a head through. The checkout is of the SHA, never of a ref. A push
# after the last read cannot be seen; the decision and the checkout are for the SHA alone, so the new head is another
# decision. It posts nothing.
#
# Git's configuration can name programs that git itself starts, and such a setting may point at a pull request's file.
# The git calls before the decision (rev-parse, config, remote get-url, ls-tree, merge-base, status, ls-remote, fetch)
# start none but the ones left on here on purpose, and one list decides (quiet_git(), refuse_git_programs()):
#   - switched off: the hooks folder (core.hooksPath), the file system monitor, the housekeeping after a fetch (it can
#     start gc.recentObjectsHook), a fetch in submodules, and a remote helper (ext::, remote.<name>.vcs) that no
#     protocol.<name>.allow permits by name. git status does not look inside submodules, whose own configuration counts;
#   - refused: a hook that the configuration itself defines (hook.<name>.command, git 2.54 and later), which the hooks
#     folder does not govern, core.alternateRefsCommand, and protocol.allow=always, which would let every remote helper
#     through again;
#   - left on: what a fetch needs to reach GitHub (core.sshCommand, credential.helper, core.askPass), what runs only for
#     another kind of origin (core.gitProxy for git://; remote.<name>.uploadpack and uploadpack.packObjectsHook for a
#     folder, which only protocol.file.allow permits), and filter drivers (filter.<name>.clean, smudge, process). Before
#     the decision a filter can run where git status compares a changed file, and where the caller makes the worktree
#     this decides from; after it, in the checkout, whose files the tests need as they are. A pull request selects a
#     driver in its .gitattributes but cannot define one, so a driver that runs before the decision reaches a file of a
#     pull request only by a path that somebody wrote into the configuration on purpose.
#
# Which copy of this tool decides: one of this repository's own, which stands on the default branch as above. One
# exception: a repository whose default branch has no factory at all, where the factory comes in with the pull request
# itself (factory-init's install pull request). There the copy of the factory source the install ran from decides, and
# makes the same checks and refusals.
#   - It decides only when it is shown to be from elsewhere (require_source_copy()): in no checkout at all, as a
#     plugin's install folder is, or in a checkout whose one origin address is a github.com one, in a shape known here,
#     that git does not replace, of a repository that GitHub calls by another name. What is not shown is refused, with
#     the cause. Two things are not shown by this. A copy in a folder with no .git above it says nothing about where it
#     is from: there only the instruction holds, which names the source's path. And origin's address says which
#     repository a checkout is of, not that nobody brought other files into it.
#   - "No factory at all" is read from the default branch's own commit (factory_signs(): git ls-tree), never from a
#     file of the work tree or of the pull request, a label or a comment: first from refs/remotes/origin/HEAD, then
#     again, after the fetch, from the branch that GitHub names as the default one, at the commit GitHub gives for it
#     (require_no_factory()). A read that fails stops the run.
#   - The repository's name is origin's, by the same reading. Here an address that git replaces (url.<base>.insteadOf,
#     as people use to fetch by ssh) is taken as written: the name only says what GitHub is asked about, and what was
#     fetched counts only when its commits are the ones in GitHub's answers, the default branch's and the head's.
#   - Where the default branch has a factory, a copy from outside the repository is refused, so the exception serves no
#     other review.
#   - Agent-token mode must be off, as a first install needs it to be. --fix starts from a new worktree of the default
#     branch there, since no other checkout has a copy to decide with.
#
# --check decides and checks nothing out: for a child without network, whose lead decides before the start, and for the
# lead's own runs of a head, each in a worktree it makes of the SHA after the decision.
# --fix: for a fix round, which ends on the pull request's branch, able to push. A builder often goes on in the worktree
# it built in, which stands on the pull request's own commits, so that checkout cannot be asked to be the default
# branch's. The copy of this tool that decides can: --fix runs the copy of another checkout of the same repository, and
# that one must pass require_default_checkout(). Settings, the pause and the plain GitHub reads are that checkout's;
# until the decision, the builder's worktree is only asked where it is and, with --from, for its own fetch and export.
# Then its branch moves forward to the SHA and never back: commits of its own are refused, never dropped.
# --from <file>: agent-token mode on, for a sandboxed agent, whose broker calls only work as its own plain commands
# (as factory-pause status --from). It runs fetch --pr <P>, then pr-view <P> --out <name>, and passes the file pr-view
# printed. The read comes last, so a head that moved before or between the two is seen: the answer must name the
# expected SHA, and the fetch must have brought that SHA as the pull request's head and as its branch. A file written
# before this checkout's last fetch (its FETCH_HEAD) is refused, which stops the two in the wrong order and an old file
# used again after a new fetch. It does not stop two calls made at the same moment, nor a file whose time was changed. The
# pause is the caller's own check there, for the same reason. As in factory-pause, the checks on the file stop a stray or
# stale one, not one the agent forged.

REVIEW_EXPORT_MINUTES = 5
REVIEW_EXPORT_BYTES = 8 * 1024 * 1024
REVIEW_NEXT = ("nothing of the pull request was checked out. This is no review, no validation and no evidence, so "
               "post no record: give the lead this reason. Safe next steps: read the diff only (gh pr diff, or the "
               "broker's pr-diff), or leave its checks to isolated hosted runners; after a push, start again on the new "
               "head. No comment or label changes this answer")


def review_checkout_args(args, usage):
    """(pull request, expected head SHA, "--check", "--fix" or None, export file or None)"""
    n = head = source = how = None
    rest = list(args)
    while rest:
        a = rest.pop(0)
        if a in ("-h", "--help"):
            say(usage)
            raise Stop("", 0)
        if a in ("--check", "--fix") and how is None:
            how = a
        elif a == "--head" and head is None and rest and SHA.fullmatch(rest[0]):
            head = rest.pop(0)
        elif a == "--from" and source is None and rest and rest[0]:
            source = rest.pop(0)
        elif n is None and re.fullmatch(r"#?[1-9][0-9]{0,9}", a):
            n = int(a.lstrip("#"))
        else:
            raise Stop("unknown or incomplete argument (not shown; --head takes the full 40-character SHA); usage: %s"
                       % usage, 64)
    if n is None or head is None:
        raise Stop("the pull request and its expected head are needed; usage: %s" % usage, 64)
    return n, head, how, source


QUIET_GIT = (("core.hooksPath", "/dev/null"), ("core.fsmonitor", "false"), ("maintenance.auto", "false"),
             ("fetch.recurseSubmodules", "false"))
GIT_PROGRAMS = ((r"^(hook\..*\.command|core\.alternaterefscommand)$",),       # a key, and the value it counts with
                (r"^protocol\.allow$", "^[Aa][Ll][Ww][Aa][Yy][Ss]$"))


def quiet_git(root):
    """Switch off, for every git this run starts, what the comment above lists: QUIET_GIT, added to the git settings the
    environment may hold already, and GIT_PROTOCOL_FROM_USER=0. Read back: a git that does not take them from there
    runs nothing here."""
    count = os.environ.get("GIT_CONFIG_COUNT") or "0"
    if not re.fullmatch(r"[0-9]{1,3}", count):
        raise Stop("GIT_CONFIG_COUNT is not a number, so git's hooks cannot be switched off")
    for i, (key, value) in enumerate(QUIET_GIT, int(count)):
        os.environ["GIT_CONFIG_KEY_%d" % i], os.environ["GIT_CONFIG_VALUE_%d" % i] = key, value
    os.environ["GIT_CONFIG_COUNT"] = str(int(count) + len(QUIET_GIT))
    os.environ["GIT_PROTOCOL_FROM_USER"] = "0"
    for key, value in QUIET_GIT:
        if git(root, "config", "--get", key, what="git's hooks and monitor cannot be switched off") != value:
            raise Stop("git does not take %s=%s from its environment" % (key, value))


def refuse_git_programs(root):
    """Refuse a checkout whose git configuration defines, or lets through, a program (GIT_PROGRAMS) that cannot be
    switched off for every name and git version. An older git does not know these hooks and is refused alike: one rule
    for all versions."""
    found = set()
    for wanted in GIT_PROGRAMS:
        try:
            p = subprocess.run(["git", "config", "--name-only", "--get-regexp", *wanted], cwd=root,
                               stdin=subprocess.DEVNULL, stdout=subprocess.PIPE, stderr=subprocess.DEVNULL, timeout=60)
        except (OSError, subprocess.SubprocessError):
            p = None
        if p is None or p.returncode not in (0, 1):
            raise Stop("git's configuration cannot be read, so it is not known which programs git would start")
        found.update(p.stdout.decode("utf-8", "replace").split("\n"))
    found.discard("")
    if found:
        raise Stop("refused: git's configuration defines a program that git starts by itself, or lets every one through "
                   "(%s), here before the decision. `git config --show-origin --get-regexp "
                   "'^hook|^core.alternate|^protocol.allow'` says where it is set: a person removes it, or moves a hook "
                   "into the hooks folder, which is switched off here" % short(", ".join(sorted(found))), 3)


def require_default_checkout(root):
    """Refuse a checkout whose files are not the default branch's: HEAD no commit of origin's default branch, as this
    checkout names it (refs/remotes/origin/HEAD, in full, so no tag or branch of that name stands in), or a changed or
    untracked file."""
    try:
        rc = subprocess.run(["git", "merge-base", "--is-ancestor", "HEAD", "refs/remotes/origin/HEAD"], cwd=root,
                            stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL,
                            timeout=60).returncode
    except (OSError, subprocess.SubprocessError):
        rc = None
    if rc == 1:
        raise Stop("refused: this checkout is not on a commit of the default branch, so its files may be the pull "
                   "request's own: run this from a new worktree of the default branch", 3)
    if rc != 0:
        raise Stop("git cannot tell whether this checkout is on the default branch (does it have refs/remotes/origin/HEAD? "
                   "`git remote set-head origin --auto` sets it)")
    if git(root, "status", "--porcelain", "--untracked-files=all", "--ignore-submodules=dirty",
           what="git status failed"):
        raise Stop("refused: this checkout has uncommitted or untracked files", 3)


FACTORY_SIGNS = ("factory.yaml", ".factory", "core/bin/factory")     # a project's two, and the factory repo's own tool


def factory_signs(root, ref):
    """Those of FACTORY_SIGNS that the commit `ref` holds, in any letter case, since a Mac opens factory.yaml for
    Factory.yaml too. Replace refs, which could show other files, do not count."""
    paths = git(root, "--no-replace-objects", "ls-tree", "-r", "-z", "--full-tree", "--name-only", ref + "^{commit}",
                raw=True, what="git cannot tell whether the default branch has a factory (does this checkout have %s? "
                               "`git remote set-head origin --auto` sets refs/remotes/origin/HEAD)" % ref)
    paths = [p.lower() + "/" for p in paths.decode("utf-8", "replace").split("\0")]
    return [sign for sign in FACTORY_SIGNS if any(p.startswith(sign + "/") for p in paths)]


def tool_checkout():
    """The folder above this copy of the tool that holds a .git, or None. Stop when git does not read that very folder
    as a checkout (it passes over a broken .git, and answers for the one above it)."""
    at = os.path.realpath(HERE)
    while not os.path.lexists(os.path.join(at, ".git")):
        if os.path.dirname(at) == at:
            return None
        at = os.path.dirname(at)
    what = "the checkout that this copy of the tool is in cannot be read"
    try:                        # the same folder, not the same text: on a Mac a path may be typed in another letter case
        same = os.path.samefile(git(at, "rev-parse", "--show-toplevel", what=what), at)
    except OSError:
        same = False
    if not same:
        raise Stop(what)
    return at


def github_origin(root, rewritten):
    """(owner/name, None) when origin has one address and it is a github.com one in a shape REMOTE_REPO knows, else
    (None, why not). `rewritten`: whether an address that git replaces by another (url.<base>.insteadOf) is taken as written.
    The address is never printed, since it may hold a credential."""
    try:
        p = subprocess.run(["git", "config", "-z", "--get-all", "remote.origin.url"], cwd=root, stdin=subprocess.DEVNULL,
                           stdout=subprocess.PIPE, stderr=subprocess.DEVNULL, timeout=60)
    except (OSError, subprocess.SubprocessError):
        p = None
    if p is None or p.returncode not in (0, 1):
        return None, "git cannot read origin's address"
    urls = p.stdout.decode("utf-8", "replace").split("\0")[:-1]
    if not urls:
        return None, "it has no origin"
    if len(urls) > 1:
        return None, "origin has more than one address"
    m = REMOTE_REPO.fullmatch(urls[0])
    if not m:
        return None, ("origin's address is not one this tool knows: https://github.com/<owner>/<name>, "
                      "git@github.com:<owner>/<name> or ssh://git@github.com/<owner>/<name>, the host in small "
                      "letters")
    if not rewritten and git(root, "remote", "get-url", "--all", "origin",
                             what="git cannot say where origin is") != urls[0]:
        return None, "git replaces origin's address by another one (url.<base>.insteadOf)"
    return m.group(1), None


def require_source_copy(project, github):
    """A repository with no factory on its default branch: this copy of the tool decides only when it is shown to be
    from elsewhere. It is a source's (in core/bin; an installed copy is in .factory/bin), and it is in no checkout at all,
    or in one whose origin names a repository that GitHub calls by another name than this one. Everything else is
    refused."""
    top, why = tool_checkout(), None
    if os.path.basename(os.path.dirname(os.path.realpath(HERE))) != "core":
        why = "it is not in a source's core/bin"
    elif top is not None and git_dirs(top)[1] == git_dirs(project.root)[1]:
        why = "it is in a worktree of this repository"
    elif top is not None:
        name, unknown = github_origin(top, False)
        if name is None:
            why = "it is in a checkout of which nobody can tell the repository: %s" % unknown
        elif github.repo_name(name).lower() == github.repo_name(project.repo()).lower():
            why = "it is in another clone of this repository"
    if why is not None:
        raise Stop("refused: the default branch has no factory yet, and this copy of the tool can be the pull request's "
                   "own: %s. Run the copy of the factory source that the install ran from (<source>/core/bin/factory): "
                   "the plugin's install folder, or a clone whose origin is that source's own github.com address" % why, 3)


def require_no_factory(root, github):
    """After the fetch: the default branch that GitHub names is here at the commit GitHub gives for it, and that commit
    holds no factory. So neither a checkout that is behind nor an origin that git takes from elsewhere counts."""
    default = github.default_branch()
    ref = "refs/remotes/origin/%s" % default
    if factory_signs(root, ref):
        raise Stop("refused: the default branch has a factory by now, so its own copy of this tool decides: start again "
                   "from a new worktree of it", 3)
    if git(root, "rev-parse", "--verify", "-q", ref + "^{commit}") != github.branch_head(default):
        raise Stop("refused: the default branch fetched here is not at the commit GitHub gives for it: it just moved, or "
                   "origin's address leads elsewhere. Start again", 3)


def review_export(root, path):
    """The JSON in `path`, a broker export of this checkout: a regular file of this user, not a symlink, written in the
    last REVIEW_EXPORT_MINUTES and not before this checkout's last fetch, directly in the folder the broker names after
    the checkout (its open_export())."""
    tag = hashlib.sha256(root.encode("utf-8", "surrogateescape")).hexdigest()[:12]
    base = re.sub(r"[^A-Za-z0-9_-]", "-", os.path.basename(root))[:40].strip("-") or "checkout"
    folder = os.path.dirname(path)
    if not os.path.isabs(path) or os.path.realpath(folder) != folder or os.path.basename(folder) != "%s-%s" % (base, tag):
        raise GitHubError("the --from file is not directly in this checkout's broker export folder (%s-%s)" % (base, tag))
    try:
        fetched = os.stat(os.path.join(root, git(root, "rev-parse", "--git-path", "FETCH_HEAD"))).st_mtime_ns
    except (OSError, Stop):
        raise GitHubError("this checkout has made no fetch: fetch the pull request first, then read it")
    try:
        st = os.stat(folder)
        if st.st_uid != os.getuid() or st.st_mode & 0o022:
            raise GitHubError("the --from file's folder is not a private folder of this user")
        fd = os.open(path, os.O_RDONLY | os.O_NOFOLLOW | os.O_NONBLOCK)
        with os.fdopen(fd, "rb") as f:
            st = os.fstat(fd)
            age = time.time() - st.st_mtime
            if not stat.S_ISREG(st.st_mode) or st.st_uid != os.getuid():
                raise GitHubError("the --from file is not a regular file of this user")
            if not -60 <= age <= REVIEW_EXPORT_MINUTES * 60:
                raise GitHubError("the --from file was not written in the last %d minutes: read the pull request again"
                                  % REVIEW_EXPORT_MINUTES)
            if st.st_mtime_ns < fetched:
                raise GitHubError("the --from file is older than this checkout's last fetch, so the head may have moved "
                                  "since: read the pull request again, after the fetch")
            data = f.read(REVIEW_EXPORT_BYTES + 1)
    except OSError:
        raise GitHubError("the --from file cannot be read")
    if len(data) > REVIEW_EXPORT_BYTES:
        raise GitHubError("the --from file is too large")
    try:
        return json_total(data.decode("utf-8"))
    except ValueError:
        raise GitHubError("the --from file is not JSON")


def trusted_review_head(project, github, n, expected, source, caller):
    """The pull request (GitHub.pr_head_of()) when its head may run here, as the comment above says; else Stop or
    GitHubError, with nothing checked out. `caller`: the checkout whose broker calls wrote `source`."""
    root = project.root
    if source is None:
        pr = github.pr_head(n)
    else:
        pr = github.pr_head_of(review_export(caller, source), n, "reading pull request #%d from the --from file" % n)
    if pr["state"] != "OPEN":
        raise Stop("refused: pull request #%d is %s" % (n, pr["state"].lower()), 3)
    refuse_fork(project, pr)
    if pr["fork"] is not False or pr["head_repo"] is None:
        raise Stop("refused: GitHub's answer does not say which repository the head of #%d is in" % n, 3)
    if pr["head"] != expected:
        raise Stop("refused: the head of #%d is %s, not the expected %s: the pull request moved"
                   % (n, pr["head"], expected), 3)
    if source is None:
        github.fetch_pr(n)
        remote = github.heads()
    else:
        remote = {}
        try:
            remote[pr["branch"]] = git(root, "rev-parse", "--verify", "-q", "refs/remotes/origin/%s^{commit}" % pr["branch"])
        except Stop:
            pass                # not among origin's fetched branches: require_branch_tip() refuses it
    require_fetched_head(root, pr, "start again on the new head")
    require_branch_tip(pr, remote)
    return pr


@contextlib.contextmanager
def review_refusals(n):
    """Every reason not to go on carries REVIEW_NEXT: what did not happen, and what the caller and the lead do."""
    try:
        yield
    except Stop as e:
        raise Stop("%s; %s" % (e.message.replace("; nothing ran", ""), REVIEW_NEXT), e.code)
    except GitHubError as e:
        raise Stop("cannot tell whether the head of #%d may run here: %s; %s" % (n, e, REVIEW_NEXT))


def git_dirs(root):
    """(git directory, common git directory) of a checkout, resolved; they are the same in the main checkout."""
    dirs = git(root, "rev-parse", "--path-format=absolute", "--git-dir", "--git-common-dir",
               what="this is not a git checkout").splitlines()
    if len(dirs) != 2:
        raise Stop("git does not say which checkout this is")
    return tuple(os.path.realpath(d) for d in dirs)


def deciding_checkout(caller):
    """--fix: the checkout this copy of the tool is in, one of the caller's repository (cmd_review_checkout() saw to that),
    which must be another one than the caller's."""
    top = os.path.realpath(git(HERE, "rev-parse", "--show-toplevel", what="this copy of the tool is in no git checkout"))
    if top == caller:
        raise Stop("refused: --fix decides with the default branch's copy of this tool, never with the copy of the "
                   "worktree it changes: run the copy of a new worktree of the default branch of this repository, from "
                   "your own worktree", 3)
    return top


def checkout_fix_branch(root, pr):
    """Put the worktree on the pull request's branch at its verified head, with its upstream, and return what to say.
    Where another worktree has that branch (a builder that was replaced), it is a local branch of the next free name:
    <branch>-resume, <branch>-resume-2 and so on.
    Only forwards, so commits the head does not have are never dropped. They stay on top when this worktree is on the
    branch already and it holds the head: the builder's own work, not pushed yet. Any others are refused: a local
    branch of that name may also be something else, and only the builder can tell."""
    upstream, branch, head = pr["branch"], pr["branch"], pr["head"]
    if git(root, "status", "--porcelain", "--untracked-files=no", what="git status failed"):
        raise Stop("refused: this worktree has uncommitted changes: commit them, then run this again", 3)
    here = git(root, "rev-parse", "--symbolic-full-name", "HEAD", what="HEAD cannot be read")
    used = git(root, "worktree", "list", "--porcelain", what="the worktrees cannot be read").splitlines()
    names = [branch, branch + "-resume"] + ["%s-resume-%d" % (branch, i) for i in range(2, 100)]
    mine = [b for b in names if here == "refs/heads/" + b]
    free = [b for b in names if "branch refs/heads/" + b not in used]
    if not mine + free:
        raise Stop("every name from %s to %s is in use by another worktree" % (names[0], names[-1]))
    branch = (mine + free)[0]
    ref = "refs/heads/%s" % branch
    local = git(root, "for-each-ref", "--format=%(objectname)", ref, what="the local branches cannot be read")
    extra = 0
    if local:
        behind, extra = (int(git(root, "rev-list", "--count", a, "^" + b, what="the local branch cannot be compared"))
                         for a, b in ((head, local), (local, head)))
        if extra and (behind or here != ref):
            raise Stop("refused: the local branch %s has commits that %s does not have. The head itself is verified: when "
                       "those commits are your own, switch to the branch, merge the head into it (git merge %s) and run "
                       "this again" % (branch, head[:12], head), 3)
        if here != ref:
            git(root, "switch", "--quiet", "--no-guess", branch, what="switching to %s failed" % branch)
        if behind:
            git(root, "merge", "--quiet", "--ff-only", head, what="moving %s forward to %s failed" % (branch, head[:12]))
    else:
        git(root, "switch", "--quiet", "--no-track", "-c", branch, head, what="making the branch %s failed" % branch)
    if git(root, "rev-parse", "HEAD", what="HEAD cannot be read") != (local if extra else head) or \
            git(root, "rev-parse", "--symbolic-full-name", "HEAD", what="HEAD cannot be read") != ref:
        raise Stop("the worktree is not on %s at %s" % (branch, head[:12]))
    try:                        # a sandbox may refuse to write the repository's config; the broker pushes by name
        git(root, "branch", "--quiet", "--set-upstream-to=refs/remotes/origin/%s" % upstream, branch)
    except Stop:
        tracks = "no upstream could be set"
    else:
        tracks = "its upstream is origin/%s" % upstream
    return "on branch %s at %s%s, and %s; push with git push origin HEAD:%s" % (
        branch, head, " with %d commits of your own on top" % extra if extra else "", tracks, upstream)


def cmd_review_checkout(args):
    usage = COMMANDS["review-checkout"][1]
    n, expected, how, source = review_checkout_args(args, usage)
    project = Project()
    root = project.root
    with review_refusals(n):
        quiet_git(root)
        refuse_git_programs(root)
        if how != "--check":
            own, common = git_dirs(root)
            if own == common:
                raise Stop("refused: this is the main checkout; this works in a worktree of its own", 3)
        signs = factory_signs(root, "refs/remotes/origin/HEAD")
        top = tool_checkout()
        if signs and (top is None or git_dirs(top)[1] != git_dirs(root)[1]):
            raise Stop("refused: the default branch has a factory (%s), so its own copy of this tool decides, never one "
                       "from outside: run the copy of a new worktree of the default branch of this repository"
                       % ", ".join(signs), 3)
        if signs and how == "--fix":
            project = Project(deciding_checkout(root))
            refuse_git_programs(project.root)       # a worktree can have settings of its own
        require_default_checkout(project.root)
        if signs:
            use_remote_repo(project)
        else:
            name, why = github_origin(root, True)
            if name is None:
                raise Stop("refused: the default branch has no factory yet, and nobody can tell which repository this is: "
                           "%s" % why, 3)
            project._config = {"project": {"repo": name}}
        github = GitHub(project)
        if not signs:
            if github.mode != "off":
                raise Stop("refused: the default branch has no factory yet, and a first install is made with agent-token "
                           "mode off", 3)
            require_source_copy(project, github)
    if source is not None and github.mode != "on":
        raise Stop("--from is for agent-token mode, which is off here; run it without --from", 64)
    if source is None:
        require_not_paused(project, github)
    with review_refusals(n):
        pr = trusted_review_head(project, github, n, expected, source, root)
        if not signs:
            require_no_factory(root, github)
    trusted = "trusted: head %s of #%d is the tip of %s in %s" % (pr["head"], n, pr["branch"], project.repo())
    if how == "--check":
        say(trusted)
        say("check only: nothing was checked out; this holds for that SHA alone, and a later push needs a new check")
        return 0
    if how == "--fix":
        try:
            where = checkout_fix_branch(root, pr)
        except Stop as e:
            raise Stop("%s; run nothing of this worktree before its branch holds that head" % e.message, e.code)
        say(trusted)
        say("%s; a push by someone else needs a new check" % where)
        return 0
    partly = ("; this worktree may hold part of the pull request: run nothing in it, post no record and tell the lead")
    try:
        git(root, "checkout", "--quiet", "--detach", pr["head"], what="the checkout of %s failed" % pr["head"][:12])
        if git(root, "rev-parse", "HEAD", what="the checkout cannot be read") != pr["head"] or \
                git(root, "status", "--porcelain", "--untracked-files=all", what="the checkout cannot be read"):
            raise Stop("the checkout is not a clean tree of %s" % pr["head"][:12])
    except Stop as e:
        raise Stop(e.message + partly, e.code)
    say(trusted)
    say("checked out %s, detached, with git's hooks off; a later push needs a new check in a new worktree" % pr["head"])
    return 0


# --- help and the table ----------------------------------------------------------------------------------------------

def cmd_help(args):
    width = max(len(name) for name in COMMANDS)
    for name in sorted(COMMANDS):
        if name != "help":
            say("  %s  %s" % (name.ljust(width), COMMANDS[name][2]))
    return 0


# name -> (function, usage, one-line summary). Parts 3-5 add their subcommands here.
COMMANDS = {
    "help": (cmd_help, "factory help", "this list"),
    "ready": (cmd_ready, "factory ready [--json]",
              "the open issues that can start now, in pick order, with tier, milestone and owned paths"),
    "unblock": (cmd_unblock, "factory unblock [--apply] [--json]",
                "the status:blocked issues whose blockers are all done; --apply moves them to status:ready"),
    "claim": (cmd_claim, "factory claim <N>",
              "move issue N to status:in-progress, after the claim checks (refuses while paused)"),
    "verify": (cmd_verify, "factory verify [<P> --why <reason>]  or  factory verify --no-heavy",
               "run setup, verify and the checks PR P's files need on a clean tree of its head; post the local "
               "evidence on P, with the reason, when all pass (refuses while paused); without P, the checkout's HEAD "
               "and its local diff, posting nothing; --no-heavy (without P only) leaves each heavy check to the gate "
               "and says so"),
    "review-checkout": (cmd_review_checkout, "factory review-checkout <P> --head <SHA> [--check | --fix] [--from <file>]",
                        "for a reviewer, a validator, a fix round and the lead's own runs, before anything of PR P runs: "
                        "confirm from GitHub and origin that P is open, "
                        "not a fork, and that its head is <SHA> and the tip of its branch in this repository, then "
                        "check that commit out in this worktree with git's hooks off. Refuses (exit 3) or cannot tell "
                        "(exit 1) with the reason and the next step, and posts nothing. Run it from a clean worktree of "
                        "the default branch. --check decides only; --fix, run from a builder's own worktree with the "
                        "tool of a new worktree of the default branch, ends on P's branch at <SHA>, with its upstream; "
                        "while the default branch has no factory at all, the factory source's tool decides, from a new "
                        "worktree of the default branch; "
                        "--from judges a broker pr-view export, for a "
                        "sandboxed agent in agent-token mode, which fetches P, then reads it, and checks the pause "
                        "itself"),
    "lock": (cmd_lock, "factory lock heavy -- <command> [<argument>...]  or  factory lock heavy --wait-only "
             "[--hold <minutes>]  or  factory lock heavy --give-back",
             "run the command while holding one of the machine's heavy slots (machine.limits.heavy), waiting in line; "
             "--wait-only waits in line, then holds the ticket for up to --hold minutes (default 10, at most 15) for a "
             "run that names its claim (FACTORY_LOCK_HEAVY_CLAIM, printed): only factory lock heavy -- <command> or "
             "factory verify takes it, a plain command with the claim set does not; at the bound with no claim it "
             "is given back and recorded as expired unclaimed; a new --wait-only from the same folder gives back that "
             "folder's held ticket first; after a --wait-only exit 3 (an older ticket of the same folder holds the "
             "slot) its own claim is dead: use the older ticket's claim if you still have it, else give that ticket "
             "back with its claim, or run --wait-only again, which gives it back first; --give-back, with the claim "
             "set, gives the ticket back now"),
    "stop": (cmd_stop, "factory stop <run id>",
             "stop one run of factory verify or factory lock heavy -- <command> by the run id its start line printed: "
             "SIGINT to that run's own process, which ends its command's process group, then SIGTERM after "
             "FACTORY_STOP_GRACE seconds (default 30), never SIGKILL; refused for an unknown or ended run, a run "
             "started in another worktree, and a pid that is no longer that run's (exit 3)"),
    "gate": (cmd_gate, "factory gate <P> [--record] [--override-running <P2>]...  or  factory gate <P> --status",
             "check merge-gate rules 1-5 on PR P's head: print pass, or each rule that fails and why; --record then "
             "writes the gate record after checking that nothing moved or is running (refuses while paused), reads it "
             "back and sets the commit status factory/gate on the head, linking it. It names each other PR of the repo "
             "whose factory verify runs on this machine, since merging P voids that run; --record refuses while one "
             "runs, unless --override-running names it. --status sets factory/gate again for the latest gate record, "
             "when it names P's head and the default branch's tip (after a failed status, or a hand gate)"),
    "markers": (cmd_markers, "factory markers [<P>...]  or  factory markers --draft [--design] <file>  or  factory "
                "markers --posted [--design] <P> <comment>",
                "read every open PR's description and comments (or PR P's) with the default branch's release checker, "
                "as the gate reads markers, and name each place to edit; posts nothing (run it after a merge that "
                "changes the release checker). --draft checks a review comment's file before it is posted: where its "
                "marker sits, its tag, every key and each count; --posted checks the same on the posted comment (an "
                "id or its link) read back from PR P, and that it was never edited; --design checks a designer "
                "review's record instead"),
    "status": (cmd_status, "factory status [--dry-run] [--note \"<section>: <text>\"]...",
               "build the status update from the board, validate it and post it on the status issue; while the "
               "factory is paused too, with the **Paused** line first; it posts nothing when the pause cannot be read"),
    "handoff-due": (cmd_handoff_due, "factory handoff-due",
                    "whether the lead's handoff is due by time (over 2 days since its Lead handoff record, else the "
                    "first status comment, as factory status counts them): exit 3 due, 0 not due, 1 cannot tell, "
                    "one line; two reads, posts nothing. A status issue body that was edited gives one more line, on "
                    "stderr (factory status too): advice, no exit code changes"),
    "handoff": (cmd_handoff, "factory handoff plan --highest <k>|none [--runtime <adapter>]  or  factory handoff check "
                "[<comment id or link>] [--title \"<this thread's title>\"] [--runtime <adapter>]",
                "the lead's handoff record on the status issue; both only read and post nothing. plan prints a new "
                "record to fill in, with the next lead's number (one above the highest in the latest record and in the "
                "lead thread titles, which --highest gives), title and launch id; exit 3 when the latest handoff is "
                "still pending or does not say how it ended. check names each part of a posted record (default: the "
                "latest) to repair, exit 2, and compares the planned title with --title; it is advice and never changes "
                "who leads. It proves the form only: not that the compound run happened, nor that a thread was renamed"),
    "deploy": (cmd_deploy, "factory deploy <target> <env> [--rollback [<version>] | --status]",
               "a ci recipe: start its workflow on the default branch and follow the run GitHub names for the "
               "start to its end (--rollback likewise; --status lists the latest runs). A machine recipe: --status, "
               "the core's installed status verb, its answer filtered to a fixed shape; deploy and rollback in "
               "agent-token mode on only, from your own terminal: plan, a sandboxed build, the secret phase with its "
               "output in your log only, record. Refuses --approve (a person approves through the recipe's own "
               "path), a machine deploy or rollback in mode off, a store target's rollback, and anything while "
               "paused"),
    "machine-status": (cmd_machine_status, "factory machine-status <target> <env>",
                       "a machine recipe's fixed, read-only status verb and nothing else (the deploy escape's one "
                       "command, through ~/.factory/bin/factory-machine-status): no option, no other action"),
    "build-probe": (cmd_build_probe, "factory build-probe <absolute path of ~/.factory/bin/factory-isolation-check>",
                    "the isolation check's build probe (macOS, the person, outside every sandbox): runs the check in "
                    "the sandbox a machine build runs in, started as a build is, and says whether a unix socket or a "
                    "localhost port it listens on was reached"),
    "apply-probe": (cmd_apply_probe, "factory apply-probe <absolute path of ~/.factory/bin/factory-isolation-check>",
                    "the isolation check's apply probe (macOS, the person, outside every sandbox): runs the check "
                    "through the launch path and the sandbox profile a machine deploy's secret phase runs under, with "
                    "launchd's ssh-agent socket, and says whether a unix socket it listens on was reached"),
}


def main(argv):
    if _doctor is None:
        note("factory: factory-doctor.py is missing or broken next to factory.py; restore the core with factory update")
        return 1
    if not argv:
        argv = ["help"]
    name, args = argv[0], argv[1:]
    if name not in COMMANDS:
        note("factory: unknown subcommand (not shown); run factory help")
        return 64
    try:
        return COMMANDS[name][0](args)
    except Stop as e:
        if e.message:
            note("factory %s: %s" % (name, e.message))
        return e.code
    except GitHubError as e:
        note("factory %s: %s; nothing more was done" % (name, e))
        return 1


def guarded(argv):
    try:
        return main(argv)
    except KeyboardInterrupt:
        return 130
    except BaseException:  # noqa: B036 (one fixed line, never a traceback with values in it)
        try:
            sys.stderr.write("factory: internal error; report it to the factory repo\n")   # out: a fixed message
        except BaseException:  # noqa: B036
            pass
        return 70


if __name__ == "__main__":
    sys.exit(guarded(sys.argv[1:]))
