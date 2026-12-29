#!/usr/bin/env python3
"""factory metrics: what merged work cost, per tier, from GitHub and the machine's usage ledger.

    factory metrics [--days N] [--until DAY] [--repo OWNER/NAME] [--project NAME] [--post | --json [--windows W]]

It prints one short Markdown table, readable on a phone, for one project over the last N UTC days (default 30, today
included; 1 to 365), or over the N UTC days that end with DAY (--until YYYY-MM-DD, a UTC day up to today; the window
then ends at the end of that day, or at the clock when DAY is today):

  - one row per tier and a totals row, from the pull requests merged in the window that close an issue of the
    project: merged issues (the tier is the issue's tier:* label now, so an escalated issue counts on its last tier),
    fix rounds (model-policy.md rule 3: every `### Fix round <n> (...)` report on the pull request except an
    adaptation), the P0-P2 findings of each pull request's first review record (`<!-- factory:review ... -->`, the
    reviewer's comment format), and the model fit lines (model-policy.md › Model fit report) as right / too weak /
    more than needed, counted on the tier each line names. A pull request that closes issues of several tiers counts
    its rounds and findings once, on the highest of them; each distinct issue counts once, on its own tier, even when
    several merged pull requests close it (a reopened issue);
  - per merged issue: fix rounds and first-review findings;
  - usage, from the machine's ledger (factory-usage's own open_at, read_fd, parse and weights, read by descriptor
    under its shared lock; nothing is created or written): the runs of this project that started in the window, their
    weighted hours and the hours per merged issue, and the usage-limit hits per provider on this machine (every
    project: a limit is the provider's, not a project's). The ledger names a project by the name its starter gave: factory.yaml's project.name and the name
    part of project.repo both count, or --project NAME. With --until or --windows, a window whose first UTC day comes
    before the ledger's first record (the day this machine started recording) cannot be told: the usage line says
    cannot tell and why, never 0. After that first record a day with no run is a real 0: every run is recorded in the
    one append-only ledger. A run without --until or --windows counts as it always did.
    A run that was open for more than 5 hours (factory-usage's OPEN_RUN_HOURS; from its start to its end, or to the
    clock while it has none) has hours nobody can tell: it was ended long after its agent stopped, or never. The run
    is counted, its hours are in no figure, and a line of its own says how many there are and names them (the oldest
    UNCOUNTED_SHOWN); when no run of the window can be told, the usage line says cannot tell, never 0 hours. The bound
    is the one at which `factory-usage slots` calls an open run stale, so a run counts the same before and after
    someone ends it, and one bound holds everywhere. It sits above real work: of some 3,700 ended runs in one
    machine's ledger 99% took at most 3.2 hours and 99.5% at most 4.8. A real run that did take longer is
    left out too, and named;
  - the model fit lines again per work kind, the numbers the lead's tier-table proposals rest on;
  - "Compound due": every issue merged in the window that has a factory-compound trigger but no compound record
    (`<!-- factory:compound incident=#N ... -->`, factory-compound › Record and report) in a comment on the issue or
    on a merged pull request of the window that closes it, or "none". The triggers (factory-lead › Compound check): a
    review record with verdict needs-rework on such a pull request, an escalation record on the issue (board.md ›
    Escalation record: a comment line that begins with the lead's or the solo session's prefix and "escalated to"), or
    two or more fix rounds that count (model-policy.md rule 3) on one such pull request. Records and reports in a
    fenced block are examples and do not count. A compound record counts only whole and as the comment's first line,
    where factory-compound puts it: the tag with incident, a known outcome and form, and its closing "-->", alone on
    that line; one in a quote, in backticks, later in the text or unfinished is talk about a record, not one. Each
    issue is read with its comments; a comment list that cannot be read makes the whole GitHub part "cannot tell",
    this line included.

Fail closed: a GitHub read that cannot finish (an error, an answer of an unexpected shape such as a merged pull
request without a readable closingIssuesReferences list or entry, a single UTC day with 1000 or more merged pull
requests, which cannot be read whole) prints the table with
"cannot tell" in place of every GitHub number and the reason, and exits 1; a number is never guessed or counted from
part of the data. A ledger that cannot be read (a torn or unknown line, an unsafe path, machine.yaml not valid, its
lock file missing, the ledger or its lock removed while it is read) puts
"cannot tell" and the reason on the usage line only. No ledger on this machine says so. A pull request without a
readable first review record, and a line that looks like a model fit line but is not in the policy's form, are
counted and named on their own line, never guessed.

--post posts the table as one new comment on the status issue (the one open issue labelled factory:status), after
the emergency-stop check, and only when every GitHub number was read; without it nothing is written anywhere. GitHub
access follows the agent-token mode as every factory command does (reference/github-access.md): plain gh with -R
when it is off, the broker's verbs when it is on, nothing when it is staged or unknown. --repo names the repository
when there is no factory.yaml, with the mode off only (the broker always uses the repository it registered).

--json prints the same numbers as one JSON document instead of the table, for a program that reads them (the factory
dashboard's detail view); it never posts, so it does not go with --post. The document (schema 1), every string redacted
as the table is:

  {"schema": 1, "project": <the ledger name the table's title shows>, "repo": "OWNER/NAME", "days": N,
   "since": "YYYY-MM-DD" (the window's first UTC day), "until": "YYYY-MM-DDTHH:MM:SSZ" (the clock the window ends at),
   "github": {"error": null, or why no GitHub number can be told (then every other github value is null),
              "tiers": [{"tier", "issues", "fix_rounds", "findings", "fit": {"right", "too weak", "more than needed"}}]
                       (the table's rows, in its order), "total": {the totals row, without "tier"},
              "per_issue": {"fix_rounds", "findings"} (one decimal, as the table prints them; null with no merged
                           issue), "no_review_record": [PR numbers], "compound_due": [{"issue", "triggers": [...]}],
              "fit_by_kind": [{"kind", "fit": {...}}], "fit_unparsed": [{"pr", "lines"}]},
   "usage": {"state": "read", "none" (no ledger) or "error", "error": why, or null, "runs", "weighted_hours" (one
             decimal), "hours_per_issue" (one decimal, null with no merged issue or when GitHub cannot tell),
             "limits": {provider: hits}, "uncounted": {"runs": how many of "runs" were open too long for their hours to
             be told (they are in no hours figure), "over_hours": the bound, "ids": their run ids, all of them, oldest
             first}; each null unless the state is "read"}}

It exits as the table does: 1, with the document still printed, when a GitHub read could not finish.

--windows W (with --json only; 1 to 12) adds "windows": the documents of W windows of N days one after the other,
oldest first, the last one ending where the window above ends. Each is exactly the document `factory metrics --days N
--until <its last day> --json` prints (the last one: the same command as this one without --windows), and the
document's own fields are the last window's. With --until or --windows each document's usage also holds "coverage",
when the ledger has records: "none" (the window ends before the ledger's first record: no history at all), "partial"
(it starts before that record) or "full"; a window that is not "full" says cannot tell on its usage line. The merged
pull requests are read once for all of them and each pull
request's and issue's comments once; a GitHub read that cannot finish makes every window cannot tell. A window other
than the last needs each pull request's merge day: mergedAt, or the merge commit's day when mergedAt is not given.

Exit codes: 0 printed (and posted with --post); 1 a read could not finish, or factory.yaml, the mode or the post
failed; 3 refused (paused, the stop cannot be read, no single status issue); 64 bad usage; 70 internal error.

Everything printed goes through factory.py's say() and note() (redacted, control characters replaced). Standard
library only; Python 3.8 or later on macOS and Linux. It reads factory.py, factory-usage.py and factory-doctor.py next
to it; the clock is the system's, or FACTORY_USAGE_NOW (UTC, YYYY-MM-DDTHH:MM:SSZ) when set, as factory-usage reads it.
"""

import datetime
import fcntl
import importlib.util
import json
import os
import re
import sys
import warnings

warnings.simplefilter("ignore")
HERE = os.path.dirname(os.path.abspath(__file__))
sys.dont_write_bytecode = True

USAGE = "factory metrics [--days N] [--until DAY] [--repo OWNER/NAME] [--project NAME] [--post | --json [--windows W]]"
SCHEMA = 1
UNCOUNTED_SHOWN = 5   # the runs without countable hours that the table names; the rest are a number
DAYS_DEFAULT, DAYS_MAX = 30, 365
WINDOWS_MAX = 12
DAY_FORM = re.compile(r"[0-9]{4}-[0-9]{2}-[0-9]{2}")
TIER_ORDER = ("deep", "standard", "light")
CANNOT = "cannot tell"
ADAPTATION = re.compile(r"^### Fix round [1-9][0-9]* \(adaptation:", re.MULTILINE)
FENCE = re.compile(r"^ {0,3}(`{3,}|~{3,})")
MARKER = re.compile(r"<!-- factory:review ([^>]*)-->")
COMPOUND = re.compile(r"<!-- factory:compound incident=#([1-9][0-9]*) outcome=(?:written|proposed|upstream|none) "
                      r"form=(?:check|watched|rule|cause|none) -->")
ESCALATION = re.compile(r"^\U0001F916 (?:Lead|Solo): escalated to ", re.MULTILINE)


def _load(name, file):
    spec = importlib.util.spec_from_file_location(name, os.path.join(HERE, file))
    mod = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(mod)
    return mod


fac = _load("factory_tool", "factory.py")
usage_mod = _load("factory_usage", "factory-usage.py")
say, note, Stop, GitHubError = fac.say, fac.note, fac.Stop, fac.GitHubError
PROGRESS = fac.PROGRESS   # factory-progress.py's lines on stderr, the same object as factory.py's


# --- arguments ------------------------------------------------------------------------------------------------------

def parse_args(args):
    opts = {"days": DAYS_DEFAULT, "repo": None, "project": None, "post": False, "json": False, "until": None,
            "windows": None}
    i = 0
    while i < len(args):
        a = args[i]
        if a in ("-h", "--help"):
            sys.stdout.write(__doc__)
            raise Stop("", 0)
        if a == "--post":
            opts["post"] = True
        elif a == "--json":
            opts["json"] = True
        elif a in ("--days", "--repo", "--project", "--until", "--windows"):
            if i + 1 >= len(args):
                raise Stop("%s needs a value; usage: %s" % (a, USAGE), 64)
            i += 1
            v = args[i]
            if a == "--days":
                if not re.fullmatch(r"[1-9][0-9]{0,2}", v) or int(v) > DAYS_MAX:
                    raise Stop("--days is a whole number from 1 to %d" % DAYS_MAX, 64)
                opts["days"] = int(v)
            elif a == "--until":
                try:
                    opts["until"] = datetime.date.fromisoformat(v) if DAY_FORM.fullmatch(v) else None
                except ValueError:
                    opts["until"] = None
                if opts["until"] is None:
                    raise Stop("--until is a UTC day, YYYY-MM-DD", 64)
            elif a == "--windows":
                if not re.fullmatch(r"[1-9][0-9]?", v) or int(v) > WINDOWS_MAX:
                    raise Stop("--windows is a whole number from 1 to %d" % WINDOWS_MAX, 64)
                opts["windows"] = int(v)
            elif a == "--repo":
                if not re.fullmatch(r"[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+", v):
                    raise Stop("--repo is OWNER/NAME", 64)
                opts["repo"] = v
            else:
                if not re.fullmatch(usage_mod.FIELD["project"], v) or v == "-":
                    raise Stop("--project is a project name as the ledger holds it (letters, digits, . _ -)", 64)
                opts["project"] = v
        else:
            raise Stop("unknown argument (not shown); usage: %s" % USAGE, 64)
        i += 1
    if opts["post"] and opts["json"]:
        raise Stop("--json prints the numbers and never posts; it does not go with --post; usage: %s" % USAGE, 64)
    if opts["windows"] is not None and not opts["json"]:
        raise Stop("--windows goes with --json only; usage: %s" % USAGE, 64)
    return opts


class ArgProject(fac.Project):
    """The checkout, with the repository from --repo instead of factory.yaml when one was given."""

    def __init__(self, repo):
        fac.Project.__init__(self)
        self._repo = repo

    def repo(self):
        return self._repo or fac.Project.repo(self)

    def name(self):
        """factory.yaml's project.name, or None (also without a factory.yaml when --repo was given)."""
        if self._repo and not os.path.isfile(os.path.join(self.root, "factory.yaml")):
            return None
        project = self.config().get("project")
        n = project.get("name") if isinstance(project, dict) else None
        return n if isinstance(n, str) and n else None


# --- GitHub ---------------------------------------------------------------------------------------------------------

def fenced_out(body):
    """A comment without its fenced code blocks (an unclosed fence runs to the end): an example is not a record.
    HTML comments stay, since a review record is one."""
    out, fence = [], None
    for line in body.splitlines():
        m = FENCE.match(line)
        if fence is None:
            if m:
                fence = m.group(1)
            else:
                out.append(line)
        elif m and m.group(1)[0] == fence[0] and len(m.group(1)) >= len(fence) and not line[m.end():].strip():
            fence = None
    return "\n".join(out)


def counted_rounds(comments):
    """Fix rounds that count (model-policy.md rule 3): every fix-round report but an adaptation."""
    n = 0
    for body in comments:
        text = fac.report_text(body)
        if fac.FIX_ROUND.search(text) and not ADAPTATION.search(text):
            n += 1
    return n


def first_findings(comments):
    """P0+P1+P2 of the earliest review record on the pull request, or None when there is none or it is not readable."""
    for body in comments:
        for m in MARKER.finditer(fenced_out(body)):
            fields = dict(kv.split("=", 1) for kv in m.group(1).split() if "=" in kv)
            vals = [fields.get(k, "") for k in ("p0", "p1", "p2")]
            if not all(re.fullmatch(r"[0-9]{1,4}", v) for v in vals):
                return None
            return sum(int(v) for v in vals)
    return None


def needs_rework(comments):
    """True when a review record on the pull request, outside fenced blocks, has verdict needs-rework."""
    for body in comments:
        for m in MARKER.finditer(fenced_out(body)):
            if "verdict=needs-rework" in m.group(1).split():
                return True
    return False


def escalated(comments):
    """True when an issue comment, outside fenced blocks, is an escalation record (board.md › Escalation record)."""
    return any(ESCALATION.search(fenced_out(body)) for body in comments)


def compounded(comments):
    """The issue numbers that compound records in these comments name. A record counts only as a comment's whole
    first line (factory-compound › Record and report): quoted, in backticks, further down or unfinished, it is talk
    about a record, never one."""
    out = set()
    for body in comments:
        m = COMPOUND.fullmatch(body.split("\n", 1)[0].rstrip("\r \t"))
        if m:
            out.add(int(m.group(1)))
    return out


def tier_of(issue):
    tiers = fac.tiers_of(issue)
    return tiers[0][len("tier:"):] if len(tiers) == 1 else ("no tier" if not tiers else "several tiers")


def rank(tier):
    return TIER_ORDER.index(tier) if tier in TIER_ORDER else len(TIER_ORDER)


REF_NAME = re.compile(r"[A-Za-z0-9_.-]+")


def closes_here(p, repo):
    """The issue numbers of this repository a merged pull request closes, from closingIssuesReferences, checked whole:
    a missing field, or an entry whose number and repository cannot both be read, is a GitHubError, never skipped."""
    refs = p.get("closingIssuesReferences")
    what = "merged PR #%d: closingIssuesReferences" % p["number"]
    if not isinstance(refs, list):
        raise GitHubError("%s is missing or not a list" % what)
    owner, name = (x.lower() for x in repo.split("/"))
    out = set()
    for ref in refs:
        if not isinstance(ref, dict) or not fac._int(ref.get("number")) or ref["number"] < 1:
            raise GitHubError("%s holds an entry without an issue number" % what)
        url = ref.get("url")
        if url is not None:
            m = fac.ISSUE_URL.fullmatch(url) if isinstance(url, str) else None
            if not m or int(m.group(3)) != ref["number"]:
                raise GitHubError("%s holds an entry whose url is not that issue's" % what)
            ro, rn = m.group(1), m.group(2)
        else:
            r = ref.get("repository")
            o = r.get("owner") if isinstance(r, dict) else None
            ro = o.get("login") if isinstance(o, dict) else None
            rn = r.get("name") if isinstance(r, dict) else None
            if not (isinstance(ro, str) and REF_NAME.fullmatch(ro) and isinstance(rn, str) and REF_NAME.fullmatch(rn)):
                raise GitHubError("%s holds an entry without its repository" % what)
        if ro.lower() == owner and rn.lower() == name:
            out.add(ref["number"])
    return out


class ReadOnce:
    """The run's GitHub reads, each issue with its comments and each pull request's comments read once, however many
    windows count them; everything else goes to the reader itself."""

    def __init__(self, github):
        self._github, self._issues, self._comments, self._days = github, {}, {}, {}

    def __getattr__(self, name):
        return getattr(self._github, name)

    def issue(self, n, comments=False):
        key = (n, comments)
        if key not in self._issues:
            self._issues[key] = self._github.issue(n, comments=comments)
        return self._issues[key]

    def pr_comments(self, p):
        if p not in self._comments:
            self._comments[p] = self._github.pr_comments(p)
        return self._comments[p]

    def merge_day(self, p):
        """The UTC day (date) a merged pull request merged: its mergedAt, else its merge commit's day; GitHubError
        when neither can be read (as `factory status` reads it)."""
        n = p["number"]
        if n not in self._days:
            day = p.get("mergedAt")[:10] if isinstance(p.get("mergedAt"), str) else ""
            if not DAY_FORM.fullmatch(day):
                mc = p.get("mergeCommit") if isinstance(p.get("mergeCommit"), dict) else {}
                sha = mc.get("oid")
                if not isinstance(sha, str) or not fac.SHA.fullmatch(sha):
                    raise GitHubError("merged PR #%d has neither a merge date nor a readable merge commit" % n)
                day = self._github.commit_day(sha)
            try:
                self._days[n] = datetime.date.fromisoformat(day)
            except ValueError:
                raise GitHubError("merged PR #%d: its merge day cannot be read" % n)
        return self._days[n]


def github_numbers(github, merged):
    """Every GitHub number of the table for the pull requests `merged` (the window's, read whole), or raise
    GitHubError/Stop: nothing is returned from part of the data. Each distinct issue counts once, on its tier, however
    many merged pull requests close it; rounds and findings count per pull request."""
    repo = github.project.repo()
    rows, kinds, no_record, unparsed, tier_by_issue = {}, {}, [], [], {}
    triggers, done = {}, set()   # issue -> the compound triggers seen; issues with a compound record

    def row(t):
        return rows.setdefault(t, {"issues": 0, "rounds": 0, "findings": 0, "fit": dict.fromkeys(fac.FIT_VERDICTS, 0)})

    for k, p in enumerate(sorted(merged, key=lambda p: p["number"]), 1):
        PROGRESS.count("reading %d merged pull request%s and their issues" % (len(merged), "" if len(merged) == 1
                                                                            else "s"), k, len(merged))
        numbers = sorted(closes_here(p, repo))
        if not numbers:
            continue
        tiers = []
        for n in numbers:
            if n not in tier_by_issue:
                issue = github.issue(n, comments=True)
                tier_by_issue[n] = tier_of(issue)
                row(tier_by_issue[n])["issues"] += 1
                done |= compounded(issue["comments"]) & {n}
                if escalated(issue["comments"]):
                    triggers.setdefault(n, set()).add("escalation")
            tiers.append(tier_by_issue[n])
        comments = github.pr_comments(p["number"])
        top = min(tiers, key=rank)
        rounds = counted_rounds(comments)
        row(top)["rounds"] += rounds
        found_here = compounded(comments)
        for n in numbers:
            if n in found_here:
                done.add(n)
            if needs_rework(comments):
                triggers.setdefault(n, set()).add("needs-rework")
            if rounds >= 2:
                triggers.setdefault(n, set()).add("%d fix rounds" % rounds)
        f = first_findings(comments)
        if f is None:
            no_record.append(p["number"])
        else:
            row(top)["findings"] += f
        found, bad = fac.model_fits(comments)
        for kind, _role, tier, verdict in found:
            row(tier)["fit"][verdict] += 1
            kinds.setdefault(kind, dict.fromkeys(fac.FIT_VERDICTS, 0))[verdict] += 1
        if bad:
            unparsed.append((p["number"], bad))
    due = [(n, sorted(triggers[n])) for n in sorted(triggers) if n not in done]
    return {"rows": rows, "kinds": kinds, "no_record": no_record, "unparsed": unparsed, "due": due}


# --- the ledger -----------------------------------------------------------------------------------------------------

class _Machine:
    """What factory-usage's settings() reads from its Store: machine_text(), through Store's own method, with only the
    already opened ~/.factory descriptor set. Store is never entered: entering it creates a missing folder or lock."""

    def __init__(self, factory_fd):
        self._store = usage_mod.Store(False)
        self._store.factory = factory_fd

    def machine_text(self):
        return self._store.machine_text()


def read_ledger():
    """(settings, records, problems) of the ledger, read only, or a string: why it cannot tell. HOME, ~/.factory,
    ~/.factory/usage, the lock and the ledger are opened one below the other by descriptor with factory-usage's
    open_at, creation off (no link followed, nothing made, the files read-only); the shared lock is taken on the
    lock's descriptor and held while machine.yaml and the ledger are read. A part that is missing by then (removed
    after the first look) is cannot tell, never an empty ledger and never a lock made in its place."""
    fds = []

    def keep(fd, missing):
        if fd is None:
            raise usage_mod.Fail(missing)
        fds.append(fd)
        return fd
    gone = "the usage ledger was removed while it was read; run factory metrics again"
    try:
        try:
            home = keep(usage_mod.paths_mod.open_home("the ledger (~/.factory/usage/)"), "HOME cannot be opened")
        except usage_mod.paths_mod.Unsafe as e:
            raise usage_mod.Fail(str(e))
        factory = keep(usage_mod.open_at(home, ".factory", "~/.factory", True, False), gone)
        usage = keep(usage_mod.open_at(factory, "usage", "~/.factory/usage", True, False), gone)
        lock = keep(usage_mod.open_at(usage, usage_mod.LOCK, "~/.factory/usage/" + usage_mod.LOCK, False, False),
                    "the usage ledger has no lock file; factory-usage makes one on its next run")
        try:
            fcntl.flock(lock, fcntl.LOCK_SH)
        except OSError as e:
            raise usage_mod.Fail("cannot lock the ledger (%s)" % e.__class__.__name__)
        settings = usage_mod.settings(_Machine(factory), os.path.join(HERE, "..", "defaults.yaml"))
        where = "~/.factory/usage/" + usage_mod.LEDGER
        ledger = keep(usage_mod.open_at(usage, usage_mod.LEDGER, where, False, False), gone)
        records, problems = usage_mod.parse(usage_mod.read_fd(ledger, where))
    except usage_mod.Fail as e:
        return str(e)
    except OSError as e:
        return "the ledger cannot be read (%s)" % e.__class__.__name__
    finally:
        for fd in reversed(fds):
            os.close(fd)    # closing the lock's descriptor releases the shared lock
    return settings, records, problems


def load_ledger():
    """read_ledger()'s answer, None when there is no ledger, or a string: why it cannot tell."""
    home = os.environ.get("HOME") or ""
    if not home or not os.path.lexists(os.path.join(home, ".factory", "usage", usage_mod.LEDGER)):
        return None
    got = read_ledger()
    if isinstance(got, str):
        return got
    if got[2]:
        return "the ledger has unreadable lines (%s); factory-usage --help says how to fix them" % got[2][0]
    return got


def coverage_of(got, start, end):
    """How much of the window the ledger saw: "none" (it ends before the ledger's first record), "partial" (it starts
    before it), "full", or None when there is no readable ledger record to tell from."""
    if got is None or isinstance(got, str):
        return None
    records = got[1]
    if not records:
        return "none"
    first = min(r["at"] for r in records).date()
    return "none" if end.date() < first else "partial" if start.date() < first else "full"


def ledger_numbers(names, start, end, got=None, coverage=False, clock=None):
    """(runs, weighted hours, {provider: limit hits}, uncounted) of the window from the ledger, None when there is no
    ledger, or a string: why it cannot tell. Read with read_ledger() (never written) and factory-usage's parse, settings and
    weight; `got` is load_ledger()'s answer when the caller read it already. With `coverage` (--until, --windows), a
    window whose first UTC day comes before the ledger's first record cannot be told: the ledger was not recording yet,
    so its runs are unknown, never 0. Without it the window counts as it always did. `clock` is the time now, which a
    window in the past ends before (`end` when not given). uncounted: the records of the runs open for more than
    OPEN_RUN_HOURS, oldest first; `runs` holds them, the hours do not."""
    if got is None:
        got = load_ledger()
    if got is None or isinstance(got, str):
        return got
    settings, records, _problems = got
    if coverage and not records:
        return "the usage ledger holds no record yet"
    if coverage and coverage_of(got, start, end) != "full":
        first = min(r["at"] for r in records).date()
        return "the usage ledger starts on %s, after this window's first day %s" % (first, start.strftime("%Y-%m-%d"))
    runs, hours, limits, uncounted = 0, 0.0, {}, []
    cap = datetime.timedelta(hours=usage_mod.OPEN_RUN_HOURS)
    for r in records:
        if r["kind"] == "limit" and start <= r["at"] <= end:
            limits[r["provider"]] = limits.get(r["provider"], 0) + 1
        elif r["kind"] == "start" and r["project"] in names and start <= r["at"] <= end:
            runs += 1
            stop = r.get("end") or clock or end
            if stop - r["at"] > cap:
                uncounted.append(r)
                continue
            stop = min(stop, end)
            hours += max(0.0, (stop - r["at"]).total_seconds() / 3600.0) * usage_mod.weight(
                settings, r["model"], r["effort"])
    for p in usage_mod.providers(settings, records):
        limits.setdefault(p, 0)
    uncounted.sort(key=lambda r: (r["at"], r["line"]))
    if runs and len(uncounted) == runs:
        return "%s of this window; no other run to count" % uncounted_text(uncounted)
    return runs, hours, limits, uncounted


def uncounted_text(uncounted):
    """How many runs were open too long for their hours to be told, and which (the oldest UNCOUNTED_SHOWN)."""
    n = len(uncounted)
    named = ["%s %s %s" % (r["id"], "no role" if r["role"] == "-" else r["role"], r["at"].strftime("%Y-%m-%d"))
             for r in uncounted[:UNCOUNTED_SHOWN]]
    more = ", and %d more" % (n - UNCOUNTED_SHOWN) if n > UNCOUNTED_SHOWN else ""
    return "%d run%s open for more than %d h (%s%s)" % (n, "" if n == 1 else "s", usage_mod.OPEN_RUN_HOURS,
                                                       ", ".join(named), more)


# --- the table ------------------------------------------------------------------------------------------------------

def fit_cell(c):
    return "%d/%d/%d" % tuple(c[v] for v in fac.FIT_VERDICTS)


def per(n, d):
    return "%.1f" % (n / d) if d else "-"


def empty_row():
    return {"issues": 0, "rounds": 0, "findings": 0, "fit": dict.fromkeys(fac.FIT_VERDICTS, 0)}


def tier_rows(gh):
    """([(tier, row)] in the table's order (every tier with a count, and deep, standard and light always), the totals
    row)."""
    rows = gh["rows"]
    out, total = [], empty_row()
    for t in sorted(set(rows) | set(TIER_ORDER), key=lambda t: (rank(t), t)):
        r = rows.get(t) or empty_row()
        out.append((t, r))
        for k in ("issues", "rounds", "findings"):
            total[k] += r[k]
        for v in fac.FIT_VERDICTS:
            total["fit"][v] += r["fit"][v]
    return out, total


def table(title, days, gh, gh_error, ledger, ledger_name, until=None):
    out = ["## Metrics: %s, %s %d day%s%s" % (title, "last" if until is None else "the", days, "" if days == 1 else "s",
                                              "" if until is None else " to %s" % until), ""]
    out += ["| Tier | Issues | Fix rounds | P0-P2 | Fit r/w/m |", "| --- | ---: | ---: | ---: | :---: |"]
    total = None
    if gh is None:
        out.append("| all | %s | %s | %s | %s |" % ((CANNOT,) * 4))
        out += ["", "GitHub: %s (%s); no GitHub number is shown." % (CANNOT, fac.one_line(gh_error))]
        out.append("Compound due: %s (%s)." % (CANNOT, fac.one_line(gh_error)))
    else:
        tiers, total = tier_rows(gh)
        for t, r in tiers:
            out.append("| %s | %d | %d | %d | %s |" % (t, r["issues"], r["rounds"], r["findings"], fit_cell(r["fit"])))
        out.append("| **total** | %d | %d | %d | %s |" % (total["issues"], total["rounds"], total["findings"],
                                                          fit_cell(total["fit"])))
        out += ["", "Per merged issue: %s fix rounds, %s P0-P2 findings in the first review."
                % (per(total["rounds"], total["issues"]), per(total["findings"], total["issues"]))]
        if gh["no_record"]:
            out.append("No readable first review record: %s (their findings are not in P0-P2)."
                       % ", ".join("PR #%d" % p for p in gh["no_record"]))
        out.append("Compound due: %s." % (", ".join("#%d (%s)" % (n, ", ".join(t)) for n, t in gh["due"]) or "none"))
    if ledger is None:
        out.append("Usage: no usage ledger on this machine.")
    elif isinstance(ledger, str):
        out.append("Usage: %s (%s)." % (CANNOT, fac.one_line(ledger)))
    else:
        runs, hours, limits, uncounted = ledger
        each = per(hours, total["issues"]) if total else CANNOT
        out.append("Usage (this machine, project %s): %d run%s, %.1f weighted h, %s h per merged issue."
                   % (ledger_name, runs, "" if runs == 1 else "s", hours, each))
        if uncounted:
            out.append("Hours cannot tell: %s; ended late or never, so in no hours above." % uncounted_text(uncounted))
        out.append("Usage-limit hits (this machine, every project): %s."
                   % (", ".join("%s %d" % (p, limits[p]) for p in sorted(limits)) or "none"))
    out += ["", "Model fit by work kind (right/too weak/more than needed):"]
    if gh is None:
        out.append("- %s" % CANNOT)
    else:
        out += ["- %s: %s" % (k, fit_cell(c)) for k, c in sorted(gh["kinds"].items())] or ["- none"]
        if gh["unparsed"]:
            nu = sum(b for _, b in gh["unparsed"])
            out.append("- not parsed: %d line%s (%s)" % (nu, "" if nu == 1 else "s",
                                                         ", ".join("PR #%d" % p for p, _ in gh["unparsed"])))
    return "\n".join(out) + "\n"


def per_number(n, d):
    """per() as a number: the same one decimal the table prints, or None where it prints "-"."""
    return float(per(n, d)) if d else None


def redacted(value):
    """A JSON value with every string passed through the same cleaning and redaction as the table's lines."""
    if isinstance(value, str):
        return fac.redact(fac.one_line(value))
    if isinstance(value, list):
        return [redacted(v) for v in value]
    if isinstance(value, dict):
        return {redacted(k): redacted(v) for k, v in value.items()}
    return value


def json_doc(title, repo, days, start, end, gh, gh_error, ledger, coverage=None):
    """The --json document (schema in the module's text): the numbers table() prints, from the same reads."""
    def row(r):
        return {"issues": r["issues"], "fix_rounds": r["rounds"], "findings": r["findings"], "fit": dict(r["fit"])}

    github = {"error": None, "tiers": None, "total": None, "per_issue": None, "no_review_record": None,
              "compound_due": None, "fit_by_kind": None, "fit_unparsed": None}
    total = None
    if gh is None:
        github["error"] = gh_error or CANNOT
    else:
        tiers, total = tier_rows(gh)
        github.update(
            tiers=[dict(row(r), tier=t) for t, r in tiers], total=row(total),
            per_issue={"fix_rounds": per_number(total["rounds"], total["issues"]),
                       "findings": per_number(total["findings"], total["issues"])},
            no_review_record=list(gh["no_record"]),
            compound_due=[{"issue": n, "triggers": list(t)} for n, t in gh["due"]],
            fit_by_kind=[{"kind": k, "fit": dict(c)} for k, c in sorted(gh["kinds"].items())],
            fit_unparsed=[{"pr": p, "lines": b} for p, b in gh["unparsed"]])
    usage = {"state": "read", "error": None, "runs": None, "weighted_hours": None, "hours_per_issue": None,
             "limits": None, "uncounted": None}
    if ledger is None:
        usage["state"] = "none"
    elif isinstance(ledger, str):
        usage.update(state="error", error=ledger)
    else:
        runs, hours, limits, uncounted = ledger
        usage.update(uncounted={"runs": len(uncounted), "over_hours": usage_mod.OPEN_RUN_HOURS,
                                "ids": [r["id"] for r in uncounted]},
                     runs=runs, weighted_hours=float("%.1f" % hours), limits=dict(limits),
                     hours_per_issue=per_number(hours, total["issues"]) if total else None)
    if coverage is not None:
        usage["coverage"] = coverage
    return redacted({"schema": SCHEMA, "project": title, "repo": repo, "days": days,
                     "since": start.strftime("%Y-%m-%d"), "until": end.strftime("%Y-%m-%dT%H:%M:%SZ"),
                     "github": github, "usage": usage})


# --- the command ----------------------------------------------------------------------------------------------------

def cmd_metrics(args):
    opts = parse_args(args)
    project = ArgProject(opts["repo"])
    github = fac.StatusGitHub(project)
    if opts["repo"] and github.mode != "off":
        raise Stop("--repo works with the agent-token mode off only; the broker uses the repository it registered", 64)
    repo = project.repo()
    names = {opts["project"]} if opts["project"] else {n for n in (project.name(), repo.split("/")[1]) if n}
    ledger_name = opts["project"] or project.name() or repo.split("/")[1]

    try:
        clock = usage_mod.now()
    except usage_mod.Fail as e:
        raise Stop(str(e), 64)
    until = opts["until"]
    if until is not None and until > clock.date():
        raise Stop("--until is a UTC day up to today (%s)" % clock.strftime("%Y-%m-%d"), 64)
    days, count = opts["days"], opts["windows"] or 1
    last_day = until or clock.date()
    # The windows, oldest first: (start, end, whether it ends at the clock). Each is what --until <its last day> gives.
    windows = []
    for k in range(count - 1, -1, -1):
        day = last_day - datetime.timedelta(days=days * k)
        at_clock = day == clock.date()
        end = clock if at_clock else datetime.datetime(day.year, day.month, day.day, 23, 59, 59,
                                                       tzinfo=datetime.timezone.utc)
        windows.append(((end - datetime.timedelta(days=days - 1)).replace(hour=0, minute=0, second=0), end, at_clock))
    start, end = windows[-1][0], windows[-1][1]

    ghs, gh_error = [None] * count, None
    reader = ReadOnce(github)
    try:
        since = windows[0][0].strftime("%Y-%m-%d")
        PROGRESS.step("reading the pull requests merged since %s" % since)
        merged = reader.merged_since(since)   # the windows read whole, as `factory status` reads it; a part is refused
        for i, (w_start, w_end, at_clock) in enumerate(windows):
            if count == 1 and at_clock:
                part = merged   # one window to the clock: every pull request the search gave, as it always was
            else:
                part = [p for p in merged if w_start.date() <= reader.merge_day(p)
                        and (at_clock or reader.merge_day(p) <= w_end.date())]
            ghs[i] = github_numbers(reader, part)
    except (GitHubError, Stop) as e:
        gh_error = getattr(e, "message", None) or str(e)
        ghs = [None] * count
    PROGRESS.step("reading the usage ledger")
    got = load_ledger()
    windowed = until is not None or opts["windows"] is not None   # the coverage rule is the window interface's only
    ledgers = [ledger_numbers(names, w_start, w_end, got, windowed, clock) if got is not None else None
               for w_start, w_end, _ in windows]
    covers = [coverage_of(got, w_start, w_end) if windowed else None for w_start, w_end, _ in windows]
    gh, ledger = ghs[-1], ledgers[-1]
    if opts["json"]:
        doc = json_doc(ledger_name, repo, days, start, end, gh, gh_error, ledger, covers[-1])
        if opts["windows"] is not None:
            doc["windows"] = [json_doc(ledger_name, repo, days, w[0], w[1], ghs[i], gh_error, ledgers[i], covers[i])
                              for i, w in enumerate(windows)]
        sys.stdout.write(json.dumps(doc, sort_keys=True, ensure_ascii=True) + "\n")   # out: strings redacted above
        if isinstance(ledger, str):
            note("factory metrics: the usage line cannot tell: %s" % ledger)
        if gh is None:
            raise Stop("a GitHub read could not finish (%s); the document says so in github.error" % gh_error, 1)
        return 0
    text = fac.redact(table(ledger_name, days, gh, gh_error, ledger, ledger_name, until))
    for ln in text.rstrip("\n").split("\n"):
        say(ln)
    if isinstance(ledger, str):
        note("factory metrics: the usage line cannot tell: %s" % ledger)
    if gh is None:
        raise Stop("a GitHub read could not finish (%s); the table says cannot tell%s"
                   % (gh_error, "; nothing was posted" if opts["post"] else ""), 1)
    if not opts["post"]:
        return 0

    status = github.labelled(fac.STATUS_LABEL, limit=10)
    if len(status) != 1:
        raise Stop("%s open issue is labelled %s; nothing was posted"
                   % ("no" if not status else "more than one", fac.STATUS_LABEL), 3)
    s = status[0]["number"]
    fac.require_not_paused(project, github)
    PROGRESS.step("posting the metrics on the Factory status issue")
    try:
        answer = github.comment(s, text)
    except GitHubError as e:
        raise Stop("the metrics were not posted: %s" % e)
    note("factory metrics: %s" % fac.posted_line("posted the metrics on the Factory status issue", project, s, answer))
    return 0


def main(argv):
    if fac._doctor is None:
        note("factory metrics: factory-doctor.py is missing or broken; restore the core with factory update")
        return 1
    try:
        return cmd_metrics(argv)
    except Stop as e:
        if e.message:
            note("factory metrics: %s" % e.message)
        return e.code
    except GitHubError as e:
        note("factory metrics: %s; nothing was posted" % e)
        return 1


if __name__ == "__main__":
    try:
        code = main(sys.argv[1:])
    except KeyboardInterrupt:
        code = 130
    except BaseException:  # noqa: B036 (one fixed line, never a traceback with values in it)
        try:
            sys.stderr.write("factory metrics: internal error; report it to the factory repo\n")   # out: fixed
        except BaseException:  # noqa: B036
            pass
        code = 70
    sys.exit(code)
