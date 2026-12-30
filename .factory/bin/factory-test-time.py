#!/usr/bin/env python3
"""factory test-time: where the CI minutes go, what grows and what fails, from the project's GitHub Actions history.

    factory test-time [--days N] [--logs N] [--top N] [--run ID] [--repo OWNER/NAME] [--json]

It reads the workflow runs created in the last N days (default 28; 1 to 180) and in the N days before them, for the
change, and prints Markdown: the total, a table per job, per step and per test suite (the heaviest first, --top rows
each, default 15), the minutes per pull request, and what it could not read. It uses no model, and it only reads: no
call that writes to GitHub, and no file in the project.

What a minute is: the time a job or step ran, from its start to its end. The time a job waited for a runner is never in
it. Jobs that run side by side each count their own minutes, so the total is more than the time on the clock.

What is counted where:
  - Minutes and Share: the jobs that finished green or failed (GitHub's success and neutral; failure and timed_out).
    A run counts in the period it was created in.
  - Every attempt counts. A re-run costs minutes again, so each attempt's jobs are in the minutes and in Runs and
    Failed. GitHub copies the jobs a partial re-run did not run again into the new attempt; a copy counts once.
    The result of a run ("Runs" line), and so of its pull request, is its last attempt's.
  - Cancelled: a job that was stopped after it began. Its minutes are on a line of their own, never in the tables, and
    it is no failure. GitHub also calls a job it stopped at its time limit cancelled, so a job with many of them may be
    too slow rather than replaced by a newer push.
  - A job that never started (cancelled or refused before it had a runner or a step) and a skipped job cost nothing. The
    times GitHub gives the first kind are its wait, and are not counted.
  - A run still going is not counted at all, its earlier attempts included; it is named, and joins once it ends.
  - Avg and Change: the average minutes of the green executions only, since a failed one may stop early, against the
    same average in the period before. Both averages show in brackets how many green executions they rest on; a change
    that rests on a few says little.
  - Failed: failed executions out of all that finished (green or failed).

Per suite. A step has its own time, so a project with one step per suite needs nothing more: read the step table. Where
one step runs several suites, the split comes from the job's log, by GitHub's own log groups:

    echo "::group::<suite name>"; <run the suite>; echo "::endgroup::"

The time between the two lines is the suite's. Groups do not nest, as on GitHub: a group that starts ends the one
before it. A failed suite is counted when the job prints an error line that starts with the suite's name after its group
began: echo "::error::<suite name> failed". A group is one suite by its name within its workflow, whichever job ran it.
An action's own groups are listed the same way, since a log does not tell them apart; the group the runner opens for
each step ("Run ...", under a second) is left out. "In suites" in the job table is the part of the job's time that its
groups hold; "no groups" means the job cannot be split further than its steps.

Logs are large, so they are read for a sample: --logs runs per period (default 30, 0 for none, at most 1000), spread
evenly over the runs that have a minute or more of finished jobs in a workflow with at least 5% of the period's minutes.
A run in which a job never started is not in the sample, since gh gives no log of it. The suite table is about those
runs only, and says how many it used. The log is that of a run's last attempt.

Per pull request. All the runs of its pushes in the period together, every attempt; cancelled jobs are named apart. A run
is a pull request's when its event is pull_request, pull_request_target or push and its branch (and the repository the
branch is in) is the pull request's, the newest one opened before the run. A push run counts only while that pull
request was open; before that, it is no pull request's. With the agent-token mode on this part says "cannot check": the
broker does not give the repository a run's branch is in, nor when a pull request was closed. A pull_request run that fits none, or fits two that were open
at once, is named and left out. A pull request with a run that is still going or was not read is left out too, since
its minutes are not whole.

What could not be read is never counted as zero:
  - The run list is read whole, or nothing is told. At a rate limit, or when more than 20 runs cannot be read, the
    command stops and says "cannot tell".
  - A run whose jobs could not be read, and a job or step without a usable start and end, is named. The minutes are then
    "at least", and the change of every job and step it can touch is "cannot tell". The change of the total is told
    only when the missing part cannot turn it around. The suites of a job without a usable start and end are still
    counted, by the times in its log.
  - A finished job that GitHub gives no steps for: the change of that job's steps is "cannot tell", since
    their averages lack it. The averages stay visible.
  - A cancelled job without a usable start and end: only the cancelled minutes are "at least". They are in no table and
    no change, so those stay as they are. Its pull request is left out, as its minutes are not whole.
  - A log counts as gone only when GitHub says so of the run or its log; any other failure is a read that failed.
  - A suite's change is "cannot tell" when a log of its workflow in either period's sample could not be read, an
    expired one too. "none before" means no green execution to compare with.

GitHub access follows the agent-token mode as every factory command does (reference/github-access.md): gh when it is
off, the broker's verbs when it is on, nothing when it is staged or unknown. With the mode on, three things cannot be
checked, and the report says so: the broker gives a run's last attempt only; no runner of a job, so one that lost its
runner and its steps counts as never started; and not what the minutes per pull request need (above). --repo names the repository when there is no
factory.yaml, with the mode off only. With the mode off, ten runs cost one call, and a re-run or a run with a job that
never started one more; with it on, each run costs a few, so a long period in a busy repository can reach GitHub's hourly
limit (a smaller --days costs less). A log costs a few.

--run ID reads that one run instead of a period, with its log: no change, no pull requests.

--json prints the same numbers as one JSON document (schema 1), with every job, step and suite, every string redacted
and minutes to one decimal:

  {"schema": 1, "repo", "days", "run" (the --run id, or null), "since", "until", "error": null, or why nothing can be
   told (then every field below is null), "now": {period}, "before": {period} or null, "total_change",
   "jobs": [{"workflow", "job", row, "in_suites": the percentage, "no groups" or "not read"}],
   "steps": [{"workflow", "job", "step", row}],
   "suites": {"error", "logs_read": [now, before], "jobs_without_groups": [...], "rows": [{"workflow", "suite", row}]},
   "pull_requests": {"error", "now": {...}, "before": {...}} or null, "not_read": [text], "commands": N}

  row: "minutes", "share" (percent), "runs", "failed", "average" and "average_before" (null without a
  green execution), "green" and "green_before" (how many green executions each rests on), "change" (percent, or null) and "change_note" (why there is no number, or null); a job also has
  "cancelled".

Exit codes: 0 printed (logs GitHub no longer has and runs still going are named, and are no error; nor is what the
agent-token mode cannot check); 1 a read could not finish, that of one log too (the rest is still printed), or
factory.yaml or the mode failed; 64 bad usage; 70 internal error.

Names of jobs, steps and suites are untrusted text: they are redacted, stripped of control and formatting characters,
cut in the middle when long, and printed as inline code. Standard library only; Python 3.8 or later on macOS and Linux.
The clock is the system's, or FACTORY_USAGE_NOW (UTC, YYYY-MM-DDTHH:MM:SSZ) when set.
"""

import collections
import concurrent.futures
import datetime
import importlib.util
import json
import os
import re
import statistics
import sys
import threading
import unicodedata
import warnings

warnings.simplefilter("ignore")
HERE = os.path.dirname(os.path.abspath(__file__))
sys.dont_write_bytecode = True

USAGE = "factory test-time [--days N] [--logs N] [--top N] [--run ID] [--repo OWNER/NAME] [--json]"
SCHEMA = 1
LIMITS = {"--days": (28, 1, 180), "--logs": (30, 0, 1000), "--top": (15, 1, 200)}
WORKERS = 6                 # reads side by side; each is one gh (or broker) process that mostly waits for GitHub
PAGE = 100
SEARCH_CAP = 1000           # GitHub gives at most this many runs for one created: window; a larger one is halved
PAGES_MAX = 100
BROKER_RUNS = 9999          # the broker's run-list takes no larger limit
FAILED_READS_MAX = 20
# With the mode off, the jobs of BATCH runs are read in one GraphQL query (a tenth of the calls; larger ones time out). A
# run that ran more than once, with a job that has no steps, or whose answer is cut or odd, is read on its own.
BATCH, BATCH_JOBS, BATCH_STEPS = 10, 40, 50
BATCH_QUERY = ("query($ids: [ID!]!) { nodes(ids: $ids) { ... on WorkflowRun { databaseId checkSuite { checkRuns(first: %d, "
               "filterBy: {checkType: ALL}) { totalCount nodes { name status conclusion startedAt completedAt "
               "steps(first: %d) { totalCount nodes { name conclusion startedAt completedAt } } } } } } } }"
               % (BATCH_JOBS, BATCH_STEPS))
MIN_SHARE, MIN_SECONDS = 0.05, 60
NAME_MAX = 72
RATE = re.compile(r"rate limit|HTTP 429", re.IGNORECASE)
# An answer: GitHub has the log no more. A 404 counts only when it names the run or a log: gh reads the workflow and the
# jobs as well, and a 404 there says nothing about the log.
GONE = re.compile(r"HTTP 410|log not found|HTTP 404[^\n]*/actions/(?:runs/[0-9]+(?:/attempts/[0-9]+)?(?:/logs)?|"
                  r"jobs/[0-9]+/logs)(?:[?)\s]|$)", re.IGNORECASE)
TIME = re.compile(r"([0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2})(?:\.([0-9]{1,9}))?Z")
LOG_LINE = re.compile(r"﻿?([0-9T:.-]{19,30}Z) (.*)", re.DOTALL)
CANNOT = "cannot tell"
NO_PULLS = ("cannot check with the agent-token mode on: the broker does not give the repository a run's branch is in, or "
            "when a pull request was closed, so a run cannot be matched to its pull request")
OK, FAILED, CANCELLED, SKIPPED, NEVER, UNREAD = "ok", "failed", "cancelled", "skipped", "never", "unread"
STATES = {"success": OK, "neutral": OK, "failure": FAILED, "timed_out": FAILED, "cancelled": CANCELLED,
          "stale": CANCELLED, "skipped": SKIPPED, "startup_failure": NEVER, "action_required": NEVER}
PR_EVENTS = ("pull_request", "pull_request_target")


def _load(name, file):
    spec = importlib.util.spec_from_file_location(name, os.path.join(HERE, file))
    mod = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(mod)
    return mod


fac = _load("factory_tool", "factory.py")
usage_mod = _load("factory_usage", "factory-usage.py")
say, note, Stop, GitHubError = fac.say, fac.note, fac.Stop, fac.GitHubError
PROGRESS = fac.PROGRESS


class Whole(GitHubError):
    """A read the whole report rests on did not finish: nothing can be told."""


# --- arguments ------------------------------------------------------------------------------------------------------

def parse_args(args):
    opts = {k: v[0] for k, v in LIMITS.items()}
    opts.update({"--run": None, "--repo": None, "--json": False})
    i = 0
    while i < len(args):
        a = args[i]
        if a in ("-h", "--help"):
            sys.stdout.write(__doc__)
            raise Stop("", 0)
        if a == "--json":
            opts[a] = True
        elif a in opts:
            if i + 1 >= len(args):
                raise Stop("%s needs a value; usage: %s" % (a, USAGE), 64)
            i += 1
            v = args[i]
            if a in LIMITS:
                _, low, high = LIMITS[a]
                if not re.fullmatch(r"0|[1-9][0-9]{0,3}", v) or not low <= int(v) <= high:
                    raise Stop("%s is a whole number from %d to %d" % (a, low, high), 64)
                opts[a] = int(v)
            elif a == "--run":
                if not re.fullmatch(r"[1-9][0-9]{0,19}", v):
                    raise Stop("--run is a workflow run's number", 64)
                opts[a] = int(v)
            else:
                if not re.fullmatch(r"[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+", v):
                    raise Stop("--repo is OWNER/NAME", 64)
                opts[a] = v
        else:
            raise Stop("unknown argument (not shown); usage: %s" % USAGE, 64)
        i += 1
    return opts


class ArgProject(fac.Project):
    """The checkout, with the repository from --repo instead of factory.yaml when one was given."""

    def __init__(self, repo):
        fac.Project.__init__(self)
        self._repo = repo

    def repo(self):
        return self._repo or fac.Project.repo(self)


# --- times ----------------------------------------------------------------------------------------------------------

def when(text):
    """A GitHub time as seconds since 1970 (with its fraction), or None: missing, not a time, or gh's year 1 for none."""
    m = TIME.fullmatch(text) if isinstance(text, str) else None
    if not m:
        return None
    try:
        t = datetime.datetime.strptime(m.group(1), "%Y-%m-%dT%H:%M:%S").replace(tzinfo=datetime.timezone.utc)
    except ValueError:
        return None
    return t.timestamp() + float("0." + (m.group(2) or "0")) if t.year >= 1970 else None


def stamp(t):
    return t.strftime("%Y-%m-%dT%H:%M:%SZ")


def span(start, end):
    """The seconds from start to end, or None when either is missing or they are the wrong way round."""
    a, b = when(start), when(end)
    return b - a if a is not None and b is not None and b >= a else None


# --- GitHub ---------------------------------------------------------------------------------------------------------

def field(obj, *names):
    """The first of `names` the object has: REST and gh's --json spell the same field differently."""
    for n in names:
        if n in obj:
            return obj[n]
    return None


def text_or(v, default=""):
    return v if isinstance(v, str) else default


class CIGitHub(fac.GitHub):
    """The reads of CI history, in both columns of reference/github-access.md (Workflow runs). Reads only."""

    def __init__(self, project):
        fac.GitHub.__init__(self, project)
        self.commands, self._lock = 0, threading.Lock()

    def _run(self, off, on, what, timeout=None):
        with self._lock:
            self.commands += 1
        try:
            return fac.GitHub._run(self, off, on, what, timeout)
        except GitHubError as e:
            if RATE.search(str(e)):
                raise Whole("GitHub's rate limit is reached; run it again later, or with a smaller --days")
            raise

    def _get(self, path, what):
        return self._json(self._gh("api", "-H", "Accept: application/vnd.github+json", path), [], what)

    def _run_of(self, r, what):
        """One run of a list or a view, checked."""
        rid = field(r, "id", "databaseId") if isinstance(r, dict) else None
        name = field(r, "workflowName", "name") if rid is not None else None
        attempt = r.get("run_attempt", 1) if rid is not None else None
        if not fac._int(rid) or not isinstance(name, str) or not isinstance(r.get("status"), str) or \
                not fac._int(attempt) or attempt < 1:
            raise GitHubError("%s: a run has an unexpected shape" % what)
        repo = r.get("head_repository")
        return {"id": rid, "node": text_or(r.get("node_id")), "workflow": name, "status": r["status"].lower(), "attempt": attempt,
                "conclusion": text_or(r.get("conclusion")).lower(), "event": text_or(r.get("event")),
                "branch": field(r, "head_branch", "headBranch"),
                "head_repo": text_or(repo.get("full_name")).lower() if isinstance(repo, dict) else None,
                "created": when(field(r, "created_at", "createdAt"))}

    def _window(self, start, end):
        """Mode off: every run created from start to end (both whole seconds, inclusive). None when the pages did not
        add up to GitHub's own count."""
        what, found, count = "reading the workflow runs", {}, 0
        for page in range(1, SEARCH_CAP // PAGE + 1):
            data = self._get("repos/%s/actions/runs?per_page=%d&page=%d&created=%s..%s"
                             % (self.repo, PAGE, page, stamp(start), stamp(end)), what)
            batch = data.get("workflow_runs") if isinstance(data, dict) else None
            count = data.get("total_count") if isinstance(data, dict) else None
            if not isinstance(batch, list) or not fac._int(count):
                raise GitHubError("%s: the answer has no list of runs and their count" % what)
            if count > SEARCH_CAP:
                if end - start < datetime.timedelta(seconds=2):
                    raise GitHubError("%s: more than %d in one second" % (what, SEARCH_CAP))
                mid = start + datetime.timedelta(seconds=int((end - start).total_seconds()) // 2)
                a = self.window(start, mid)
                b = self.window(mid + datetime.timedelta(seconds=1), end)
                return a + b
            for r in batch:
                run = self._run_of(r, what)
                found[run["id"]] = run
            if len(batch) < PAGE:
                break
        return list(found.values()) if len(found) == count else None

    def window(self, start, end):
        for _ in range(2):      # a run can appear in GitHub's index between two pages: read such a window once more
            runs = self._window(start, end)
            if runs is not None:
                return runs
        raise GitHubError("reading the workflow runs: the pages do not add up to GitHub's count")

    def runs(self, start, end):
        """Every run created from start to end, whole."""
        if self.mode == "off":
            runs = self.window(start, end)
        else:
            what, limit = "reading the workflow runs", SEARCH_CAP
            while True:
                data = self._json([], ["run-list", "--limit", str(limit)], what)
                if not isinstance(data, list):
                    raise GitHubError("%s: the answer is not a list" % what)
                runs = [self._run_of(r, what) for r in data]
                times = [r["created"] for r in runs if r["created"] is not None]
                if len(runs) < limit or (times and min(times) < start.timestamp()):
                    break
                if limit >= BROKER_RUNS:
                    raise GitHubError("%s: %d or more, which cannot be read whole" % (what, BROKER_RUNS))
                limit = min(limit * 3, BROKER_RUNS)
            runs = list({r["id"]: r for r in runs}.values())
        if any(r["created"] is None for r in runs):
            raise GitHubError("reading the workflow runs: a run has no time it was created")
        return [r for r in runs if start.timestamp() <= r["created"] <= end.timestamp()]

    def one_run(self, rid):
        what = "reading workflow run %d" % rid
        data = self._get("repos/%s/actions/runs/%d" % (self.repo, rid), what) if self.mode == "off" else \
            self._json([], ["run-view", str(rid)], what)
        run = self._run_of(data, what)
        if run["id"] != rid:
            raise GitHubError("%s: the answer is another run" % what)
        return run

    def jobs(self, rid):
        """The jobs of a run, checked and judged; every attempt with the mode off, the last one with it on. None when
        one has not ended (the run was started again since the list was read)."""
        what, raw = "reading the jobs of run %d" % rid, []
        if self.mode == "off":
            for page in range(1, PAGES_MAX + 1):
                data = self._get("repos/%s/actions/runs/%d/jobs?filter=all&per_page=%d&page=%d"
                                 % (self.repo, rid, PAGE, page), what)
                batch = data.get("jobs") if isinstance(data, dict) else None
                if not isinstance(batch, list) or not fac._int(data.get("total_count")):
                    raise GitHubError("%s: the answer has no list of jobs and their count" % what)
                raw += batch
                if len(batch) < PAGE:
                    break
            if len(raw) != data["total_count"]:
                raise GitHubError("%s: %d read, but GitHub counts %d" % (what, len(raw), data["total_count"]))
        else:
            data = self._json([], ["run-view", str(rid)], what)
            raw = data.get("jobs") if isinstance(data, dict) else None
            if not isinstance(raw, list):
                raise GitHubError("%s: the answer has no list of jobs" % what)
        return judge_jobs(raw, what)

    def jobs_of(self, runs):
        """{run id: its jobs as jobs() gives them, or the GitHubError} of several runs."""
        out = {}
        if self.mode == "off" and len(runs) > 1:
            try:
                out = self._batch(runs)
            except Whole:
                raise
            except GitHubError:
                pass
        for r in runs:
            if r["id"] not in out:
                out[r["id"]] = twice(self.jobs, r["id"])
        return out

    def _batch(self, runs):
        """The runs of one query whose answer is whole and plain; the others are left out, for jobs() to read."""
        what, ids, out = "reading the jobs of %d runs" % len(runs), {r["id"] for r in runs}, {}
        args = ["api", "graphql", "-f", "query=" + BATCH_QUERY]
        for r in runs:
            args += ["-f", "ids[]=" + r["node"]]
        data = self._json(self._gh(*args), [], what)
        nodes = data.get("data") if isinstance(data, dict) else None
        nodes = nodes.get("nodes") if isinstance(nodes, dict) else None
        for n in nodes if isinstance(nodes, list) else []:
            try:
                rid, checks = n["databaseId"], n["checkSuite"]["checkRuns"]
                if rid not in ids or checks["totalCount"] != len(checks["nodes"]):
                    continue
                raw = []
                for c in checks["nodes"]:
                    steps = c["steps"]["nodes"]
                    result = c["conclusion"].lower()
                    # Without steps it is a job that never started, one whose runner was lost, or a reporter's check,
                    # which is no job. GraphQL does not say which; jobs() does.
                    if c["steps"]["totalCount"] != len(steps) or (not steps and STATES.get(result) != SKIPPED):
                        raise ValueError
                    raw.append({"name": c["name"], "status": c["status"], "conclusion": result, "steps": steps,
                                "startedAt": c["startedAt"], "completedAt": c["completedAt"]})
                out[rid] = judge_jobs(raw, what)
            except (AttributeError, GitHubError, KeyError, TypeError, ValueError):
                continue
        return out

    def log(self, rid):
        return self._run(self._gh("run", "view", str(rid), "-R", self.repo or "", "--log"), ["run-log", str(rid)],
                         "reading the log of run %d" % rid)

    def pulls(self, since):
        """The pull requests updated since a time: number, branch, head_repo, opened, closed (None while open). Mode off
        only: the broker gives no head repository of a run and no closing time of a pull request, so with the mode on
        whose run it is cannot be checked."""
        what, out = "reading the pull requests", {}
        for page in range(1, PAGES_MAX + 1):
            batch = self._get("repos/%s/pulls?state=all&sort=updated&direction=desc&per_page=%d&page=%d"
                              % (self.repo, PAGE, page), what)
            if not isinstance(batch, list):
                raise GitHubError("%s: the answer is not a list" % what)
            oldest = None
            for p in batch:
                head = p.get("head") if isinstance(p, dict) else None
                oldest = when(p.get("updated_at")) if isinstance(head, dict) else None
                opened, closed = (when(p.get(k)) for k in ("created_at", "closed_at")) if oldest else (None, None)
                if not oldest or not opened or not fac._int(p.get("number")) or \
                        (p.get("closed_at") is not None and closed is None):
                    raise GitHubError("%s: one has an unexpected shape" % what)
                repo = head.get("repo")
                out[p["number"]] = {"number": p["number"], "branch": head.get("ref"), "opened": opened,
                                    "closed": closed,
                                    "head_repo": text_or(repo.get("full_name")).lower() if isinstance(repo, dict)
                                    else None}
            if len(batch) < PAGE or oldest < since:
                return list(out.values())
        raise GitHubError("%s: more than %d pages, which cannot be read whole" % (what, PAGES_MAX))


def judge_jobs(raw, what):
    """[{name, attempt, state, seconds, steps: [(name, state, seconds)]}] of a run's jobs, copies left out; None when a
    job has not ended."""
    jobs, seen = [], {}
    for j in raw:
        if not isinstance(j, dict) or not isinstance(j.get("name"), str) or not isinstance(j.get("status"), str) or \
                not isinstance(j.get("steps"), list) or not fac._int(j.get("run_attempt", 1)):
            raise GitHubError("%s: a job has an unexpected shape" % what)
    for j in sorted(raw, key=lambda j: j.get("run_attempt", 1)):
        if j["status"].lower() != "completed":
            return None
        result = text_or(j.get("conclusion")).lower()
        state = STATES.get(result)
        if state is None:
            raise GitHubError("%s: a job has a result this command does not know" % what)
        start, end = field(j, "started_at", "startedAt"), field(j, "completed_at", "completedAt")
        attempt, key = j.get("run_attempt", 1), (j["name"], result, start, end)
        # A partial re-run copies the jobs it did not run again: the same name, result, start and end in an earlier attempt.
        copy = seen.setdefault(key, attempt) < attempt and when(start) is not None
        if state in (FAILED, CANCELLED, NEVER) and not j["steps"] and not j.get("runner_name"):
            state = NEVER
        elif state == NEVER:
            raise GitHubError("%s: a job with steps has the result %s" % (what, result))
        seconds, steps = None, []
        if state in (OK, FAILED, CANCELLED):
            seconds = span(start, end)
            if seconds is None and state != CANCELLED:      # a cancelled one is in no table: only its minutes are missing
                state = UNREAD
        if state in (OK, FAILED):
            for s in j["steps"]:
                if not isinstance(s, dict) or not isinstance(s.get("name"), str):
                    raise GitHubError("%s: a step has an unexpected shape" % what)
                st = STATES.get(text_or(s.get("conclusion")).lower())
                if st in (OK, FAILED, None):
                    sec = span(field(s, "started_at", "startedAt"), field(s, "completed_at", "completedAt"))
                    steps.append((s["name"], UNREAD if sec is None or st is None else st, sec))
        # untimed: it finished green or failed, but how long it ran is not known; its log may still tell its suites' times.
        jobs.append({"name": j["name"], "attempt": attempt, "state": state, "seconds": seconds, "steps": steps,
                     "copy": copy, "untimed": state == UNREAD})
    return jobs


def log_groups(text):
    """{job: {group name: [seconds, failed, whether one of them had no usable start and end]}} from a run's log as gh
    prints it: job, step and line, separated by tabs, the line starting with its time."""
    jobs, current = {}, {}

    def close(job, t):
        name, began = current.pop(job)
        if t is None or began is None or t < began:
            jobs[job].setdefault(name, [0.0, False, False])[2] = True
        elif not (name.startswith("Run ") and t - began < 1):      # the group the runner opens for each step
            jobs[job].setdefault(name, [0.0, False, False])[0] += t - began

    for line in text.split("\n"):
        parts = line.rstrip("\r").split("\t", 2)
        if len(parts) != 3:
            continue
        job = jobs.setdefault(parts[0], {})
        m = LOG_LINE.fullmatch(parts[2])
        if not m or not m.group(2).startswith("##["):
            continue
        t, body = when(m.group(1)), m.group(2)
        if body.startswith("##[group]"):
            if parts[0] in current:
                close(parts[0], t)
            current[parts[0]] = (body[len("##[group]"):].strip() or "(no name)", t)
        elif body.startswith("##[endgroup]") and parts[0] in current:
            close(parts[0], t)
        elif body.startswith("##[error]"):
            said = body[len("##[error]"):].strip()
            names = list(job) + ([current[parts[0]][0]] if parts[0] in current else [])
            hit = [n for n in names if said.startswith(n) and not re.match(r"[\w./-]", said[len(n):len(n) + 1])]
            if hit:
                job.setdefault(max(hit, key=len), [0.0, False, False])[1] = True
    for job in list(current):
        close(job, None)
    return jobs


def twice(read, item):
    """read(item), or the GitHubError it gave twice: a single lost answer must not cost a trend."""
    for attempt in (1, 2):
        try:
            return read(item)
        except Whole:
            raise
        except GitHubError as e:
            if attempt == 2 or GONE.search(str(e)):
                return e


def side_by_side(groups, read, text, most=None):
    """The {run id: answer} that read(group) gives for each group of runs, together, WORKERS groups at a time. Whole
    stops every read that has not begun, and so do more than `most` runs that could not be read."""
    out, stop, total = {}, threading.Event(), sum(len(g) for g in groups)

    def one(group):
        if stop.is_set():
            return {}
        try:
            return read(group)
        except Whole:
            stop.set()
            raise

    with concurrent.futures.ThreadPoolExecutor(WORKERS) as pool:
        try:
            for f in concurrent.futures.as_completed([pool.submit(one, g) for g in groups]):
                out.update(f.result())
                bad = [e for e in out.values() if isinstance(e, GitHubError)]
                if most is not None and len(bad) > most:
                    raise Whole("more than %d runs could not be read (%s)" % (most, bad[0]))
                PROGRESS.count(text, len(out), total)
        finally:
            stop.set()
    return out


# --- counting -------------------------------------------------------------------------------------------------------

class Row:
    """One job, step or suite over a period, in seconds."""

    def __init__(self):
        self.seconds, self.green, self.runs, self.failed, self.cancelled = 0.0, [], 0, 0, 0
        self.unread = False

    def add(self, state, seconds):
        if state == UNREAD:
            self.unread = True
        elif state == CANCELLED:
            self.cancelled += 1
        else:
            self.seconds += seconds
            self.runs += 1
            if state == OK:
                self.green.append(seconds)
            else:
                self.failed += 1

    def average(self):
        return sum(self.green) / len(self.green) if self.green else None


class Period:
    def __init__(self, runs):
        self.runs = sorted(runs, key=lambda r: (r["created"] or 0, r["id"]))
        self.jobs, self.steps = collections.defaultdict(Row), collections.defaultdict(Row)
        self.suites, self.in_suites = collections.defaultdict(Row), {}
        self.seconds, self.finished, self.cancelled, self.cancelled_seconds, self.never = 0.0, 0, 0, 0.0, 0
        self.bad_times = self.bad_steps = self.bad_groups = self.no_log = self.no_steps = self.bad_cancelled = 0
        self.going, self.unread, self.empty, self.gone_logs, self.failed_logs = [], [], [], [], []
        self.read = {}              # run id: its jobs
        self.unread_flows, self.log_flows = set(), set()
        self.stepless = set()       # (workflow, job) of a finished job whose steps are not known
        self.logs_read, self.logs_seconds, self.logs_whole = [], 0.0, True

    def whole(self):
        return not (self.going or self.unread or self.bad_times)

    def count(self, answers):
        for r in self.runs:
            rid = r["id"]
            if r["status"] != "completed" or (rid in answers and answers[rid] is None):
                self.going.append(rid)
                continue
            jobs = answers.get(rid, [])
            if isinstance(jobs, GitHubError) or (not jobs and STATES.get(r["conclusion"]) == OK):
                self.unread.append(rid)     # a green run had jobs: an answer without any is not whole
                self.unread_flows.add(r["workflow"])
                continue
            self.read[rid] = jobs
            if not jobs and r["conclusion"] != "skipped":
                self.empty.append(rid)
            for j in jobs:
                if j["copy"] or j["state"] == SKIPPED:
                    continue
                if j["state"] == NEVER:
                    self.never += 1
                    continue
                key = (r["workflow"], j["name"])
                self.jobs[key].add(j["state"], j["seconds"])
                if j["state"] in (OK, FAILED) and not j["steps"]:
                    self.no_steps += 1
                    self.stepless.add(key)
                if j["state"] == UNREAD:
                    self.bad_times += 1
                    self.stepless.add(key)
                elif j["state"] == CANCELLED:
                    self.cancelled += 1
                    self.cancelled_seconds += j["seconds"] or 0
                    self.bad_cancelled += j["seconds"] is None
                else:
                    self.seconds += j["seconds"]
                    self.finished += 1
                    for name, state, seconds in j["steps"]:
                        self.steps[key + (name,)].add(state, seconds)
                        self.bad_steps += state == UNREAD

    def sample(self, n):
        """At most n run ids for the logs, spread evenly over the runs worth splitting. gh gives no log of a run in
        which a job never started, so such a run is left out. A run with an untimed job is always worth it: how much it
        weighs is not known."""
        flows, each, untimed = collections.Counter(), {}, set()
        for r in self.runs:
            each[r["id"]] = s = sum(j["seconds"] for j in self.read.get(r["id"], ())
                                    if j["state"] in (OK, FAILED) and not j["copy"])
            jobs = self.read.get(r["id"], ())
            last = max((j["attempt"] for j in jobs), default=1)
            if any(j["state"] == NEVER and j["attempt"] == last for j in jobs):
                each[r["id"]] = 0
            elif any(j["untimed"] and j["attempt"] == last for j in jobs):
                untimed.add(r["id"])
            flows[r["workflow"]] += s
        ids = [r["id"] for r in self.runs if r["id"] in untimed or (
            each[r["id"]] >= MIN_SECONDS and flows[r["workflow"]] >= MIN_SHARE * self.seconds)]
        return ids if len(ids) <= n else [ids[int((i + 0.5) * len(ids) / n)] for i in range(n)]

    def count_logs(self, logs):
        flow = {r["id"]: r["workflow"] for r in self.runs}
        spent = collections.defaultdict(lambda: [0.0, 0.0, 0])
        for rid in sorted(logs):
            if not isinstance(logs[rid], dict):
                (self.gone_logs if GONE.search(str(logs[rid])) else self.failed_logs).append(rid)
                self.log_flows.add(flow[rid])
                continue
            self.logs_read.append(rid)
            last = max(j["attempt"] for j in self.read[rid])
            states = collections.defaultdict(set)
            for j in self.read[rid]:
                if j["attempt"] == last:
                    states[j["name"]].add(OK if j["untimed"] else j["state"])
            suites = {}
            for name in states:
                if not states[name] <= {OK, FAILED}:
                    continue
                if name not in logs[rid]:       # the run's log lacks this job's
                    self.no_log += 1
                    self.log_flows.add(flow[rid])
                    continue
                got = logs[rid][name]
                held = sum(g[0] for g in got.values())
                times = [j["seconds"] for j in self.read[rid] if j["attempt"] == last and j["name"] == name]
                if None in times:       # untimed: its suites have their own times; the job ran at least as long
                    self.logs_whole = False
                    self.logs_seconds += held
                else:
                    self.logs_seconds += sum(times)
                    cell = spent[(flow[rid], name)]
                    cell[0] += sum(times)
                    cell[1] += held
                    cell[2] += len(got)
                for g, (sec, bad, lost) in got.items():
                    s = suites.setdefault(g, [0.0, False, False])
                    s[0], s[1], s[2] = s[0] + sec, s[1] or bad, s[2] or lost
            for g, (sec, bad, lost) in suites.items():
                self.suites[(flow[rid], g)].add(UNREAD if lost else FAILED if bad else OK, sec)
                self.bad_groups += lost
        for key, (total, held, groups) in spent.items():
            self.in_suites[key] = "no groups" if not groups else min(100.0, 100.0 * held / total) if total else 100.0

    def per_pull(self, pulls):
        """(minutes per pull request, the unmatched pull_request runs, how many were left out as not whole)."""
        by_branch = collections.defaultdict(list)
        for p in pulls:
            by_branch[p["branch"]].append(p)
        out, partial, unmatched = {}, set(), 0
        for r in self.runs:
            pr_event = r["event"] in PR_EVENTS
            if not pr_event and r["event"] != "push":
                continue
            if r["id"] in self.read and all(j["state"] in (SKIPPED, NEVER) for j in self.read[r["id"]]):
                continue        # it cost nothing
            fits = by_branch.get(r["branch"], []) if r["branch"] else []
            # A deleted fork has no name on either side, so two of them cannot be told apart: no match.
            fits = [p for p in fits if p["head_repo"] and p["head_repo"] == r["head_repo"] and p["opened"] <= r["created"]]
            live = [p for p in fits if p["closed"] is None or p["closed"] >= r["created"]]
            fits = live or ([max(fits, key=lambda p: p["opened"])] if fits and pr_event else [])
            if len(fits) != 1:
                unmatched += pr_event
                continue
            n = fits[0]["number"]
            if r["id"] not in self.read or any(
                    j["state"] == UNREAD or (j["state"] == CANCELLED and j["seconds"] is None) for j in self.read[r["id"]]):
                partial.add(n)
                continue
            cell = out.setdefault(n, {"seconds": 0.0, "cancelled": 0.0})
            for j in self.read[r["id"]]:
                if not j["copy"] and j["state"] in (OK, FAILED, CANCELLED):
                    cell["cancelled" if j["state"] == CANCELLED else "seconds"] += j["seconds"]
        for n in partial:
            out.pop(n, None)
        return {n: c for n, c in out.items() if c["seconds"] or c["cancelled"]}, unmatched, len(partial)


def change(now, before, blocked):
    """(percent, None) or (None, why there is no number) for a row against the period before."""
    if before is None:
        return None, "none before"
    if blocked or now.unread or before.unread:
        return None, CANNOT
    a, b = now.average(), before.average()
    if b is None:
        return None, "none before"
    if a is None:
        return None, "none green"
    return (100.0 * (a / b - 1), None) if b >= 3 else (None, "too short")


def total_change(now, before):
    """The change of the total, told only when what is missing cannot turn it around: a missing part of this period can
    only raise it, a missing part of the period before can only lower it."""
    if not before.seconds:
        return None, "nothing to compare with" if before.whole() else CANNOT
    pct = 100.0 * (now.seconds / before.seconds - 1)
    if now.whole() and before.whole():
        return pct, None
    if (pct > 0 and before.whole()) or (pct < 0 and now.whole()):
        return pct, "at least"
    return None, "%s: a run was not read, or is still going" % CANNOT


# --- output ---------------------------------------------------------------------------------------------------------

def clean(value):
    """Untrusted text as one redacted line without control, formatting or unpaired surrogate characters."""
    kinds = ((unicodedata.category(c), c) for c in fac.one_line(value))
    return fac.redact("".join(" " if k in ("Cc", "Zl", "Zp") else "" if k in ("Cf", "Cs", "Co", "Cn") else c
                              for k, c in kinds)).strip()


def cell(*names):
    """Names as one inline code cell of a Markdown table; a long name is cut in the middle, where the least is told."""
    out = []
    for n in names:
        n = clean(n).replace("|", "/").replace("`", "'") or "(no name)"
        if len(n) > NAME_MAX:
            n = n[:NAME_MAX // 2 - 2] + "..." + n[-(NAME_MAX // 2 - 1):]
        out.append(n)
    return "`%s`" % " > ".join(out)


def mins(seconds):
    return "%.1f" % (seconds / 60.0)


def many(n, thing):
    return "%d %s%s" % (n, thing, "" if n == 1 else "s")


def signed(pct, why):
    if pct is None:
        return why
    return "%+.0f%%" % pct if why is None else "%s %+.0f%%" % (why, pct)


def rows_of(now, before, blocked, total):
    """[(key, Row, share, the Row before or None, percent, why)], the heaviest first."""
    out = []
    for key, r in now.items():
        old = before.get(key, Row()) if before is not None else None
        pct, why = change(r, old, blocked(key)) if before is not None else (None, "-")
        out.append((key, r, 100.0 * r.seconds / total if total else 0.0, old, pct, why))
    return sorted(out, key=lambda x: (-x[1].seconds, x[0]))


def average(row):
    """A row's average and, in brackets, how many green executions it rests on."""
    return "%s (%d)" % (mins(row.average()), len(row.green)) if row is not None and row.green else "-"


def table(head, rows, top, extra=None):
    out = ["| %s | Minutes | Share | Runs | Avg (green) | Before (green) | Change | Failed |%s" % (
        head, " Cancelled | In suites |" if extra else ""),
           "| --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: |%s" % (" ---: | ---: |" if extra else "")]
    for key, r, share, old, pct, why in rows[:top]:
        out.append("| %s | %s | %.1f%% | %d | %s | %s | %s | %d |%s" % (
            cell(*key), mins(r.seconds), share, r.runs, average(r), average(old), signed(pct, why), r.failed,
            " %d | %s |" % (r.cancelled, extra(key)) if extra else ""))
    rest = rows[top:]
    if rest:
        out.append("| %d more | %s | %.1f%% | %d | - | - | - | %d |%s" % (
            len(rest), mins(sum(r[1].seconds for r in rest)), sum(r[2] for r in rest), sum(r[1].runs for r in rest),
            sum(r[1].failed for r in rest), " %d | - |" % sum(r[1].cancelled for r in rest) if extra else ""))
    grew = sorted((r for r in rows if r[4] is not None and r[4] >= 10 and r[1].average() - r[3].average() >= 6),
                  key=lambda r: r[3].average() - r[1].average())
    if any(r[5] != "-" for r in rows):
        out += ["", "Grew most (average and green executions, at least 10%% and 0.1 min): %s." % ("; ".join(
            "%s %s to %s min, %s" % (cell(*r[0]), average(r[3]), average(r[1]), signed(r[4], None))
            for r in grew[:3]) or "none")]
    return out


def named(ids):
    return ", ".join(str(i) for i in ids[:10]) + (" and %d more" % (len(ids) - 10) if len(ids) > 10 else "")


def not_read(p, which):
    """The lines that name what a period's numbers do not hold."""
    out = []
    if p.going:
        out.append("%s: %d still going, not counted: %s." % (which, len(p.going), named(p.going)))
    if p.unread:
        out.append("%s: the jobs of %d could not be read: %s." % (which, len(p.unread), named(p.unread)))
    if p.bad_times:
        out.append("%s: no usable start and end for %s." % (which, many(p.bad_times, "finished job")))
    if p.bad_cancelled:
        out.append("%s: no usable start and end for %s." % (which, many(p.bad_cancelled, "cancelled job")))
    if p.no_steps:
        out.append("%s: no steps given for %s." % (which, many(p.no_steps, "finished job")))
    if p.bad_steps:
        out.append("%s: no usable result, start and end for %s." % (which, many(p.bad_steps, "finished step")))
    if p.failed_logs:
        out.append("%s: reading the logs of %d failed: %s." % (which, len(p.failed_logs), named(p.failed_logs)))
    if p.gone_logs:
        out.append("%s: GitHub no longer has the logs of %d (expired or deleted): %s." % (
            which, len(p.gone_logs), named(p.gone_logs)))
    if p.no_log:
        out.append("%s: the run's log lacks %s." % (which, many(p.no_log, "finished job")))
    if p.bad_groups:
        out.append("%s: no usable start and end for %s." % (which, many(p.bad_groups, "log group")))
    return out


def pull_numbers(p, pulls):
    each, unmatched, partial = p.per_pull(pulls)
    out = {"count": len(each), "unmatched_runs": unmatched, "left_out": partial}
    for key in ("seconds", "cancelled"):
        vals = {n: c[key] for n, c in each.items()}
        top = max(vals, key=lambda n: (vals[n], n)) if vals else None
        out[key] = {"median": statistics.median(vals.values()) if vals else None,
                    "highest": vals[top] if vals else None, "highest_pr": top}
    return out


def results(p):
    """How the finished runs ended, by their last attempt."""
    c = collections.Counter(STATES.get(r["conclusion"], "other") for r in p.runs if r["status"] == "completed")
    return {"green": c[OK], "failed": c[FAILED], "cancelled": c[CANCELLED], "skipped": c[SKIPPED],
            "other": c[NEVER] + c["other"]}


def one(seconds):
    return None if seconds is None else round(seconds / 60.0, 1)


def pulls_doc(n):
    out = {k: n[k] for k in ("count", "unmatched_runs", "left_out")}
    for key, name in (("seconds", "minutes"), ("cancelled", "cancelled_minutes")):
        out[name] = {"median": one(n[key]["median"]), "highest": one(n[key]["highest"]),
                     "highest_pr": n[key]["highest_pr"]}
    return out


def period_doc(p):
    return {"minutes": one(p.seconds), "whole": p.whole(), "jobs": p.finished, "runs": len(p.runs),
            "results": results(p), "cancelled_jobs": p.cancelled, "cancelled_minutes": one(p.cancelled_seconds),
            "never_started_jobs": p.never, "runs_without_jobs": len(p.empty), "going": p.going, "unread": p.unread,
            "jobs_without_time": p.bad_times, "cancelled_jobs_without_time": p.bad_cancelled,
            "steps_without_time": p.bad_steps, "jobs_without_steps": p.no_steps, "logs_gone": p.gone_logs,
            "logs_failed": p.failed_logs}


def rows_doc(rows, names):
    out = []
    for key, r, share, old, pct, why in rows:
        doc = dict(zip(names, (clean(k) for k in key)))
        doc.update(minutes=one(r.seconds), share=round(share, 1), runs=r.runs, failed=r.failed,
                   average=one(r.average()), green=len(r.green),
                   average_before=one(old.average()) if old else None, green_before=len(old.green) if old else None,
                   change=None if pct is None else round(pct, 1),
                   change_note=None if why == "-" else why)
        out.append(doc)
    return out


# --- the command ----------------------------------------------------------------------------------------------------

def cmd_test_time(args):
    opts = parse_args(args)
    project = ArgProject(opts["--repo"])
    github = CIGitHub(project)
    if opts["--repo"] and github.mode != "off":
        raise Stop("--repo works with the agent-token mode off only; the broker uses the repository it registered", 64)
    repo = project.repo()
    try:
        end = usage_mod.now().replace(microsecond=0)
    except usage_mod.Fail as e:
        raise Stop(str(e), 64)
    days, one_id = opts["--days"], opts["--run"]
    second = datetime.timedelta(seconds=1)
    start = end - datetime.timedelta(days=days) + second
    doc = {"schema": SCHEMA, "repo": clean(repo), "days": None if one_id else days, "run": one_id,
           "since": None if one_id else stamp(start), "until": None if one_id else stamp(end), "error": None}
    title = "## Test time: %s, %s" % (clean(repo), "run %d" % one_id if one_id else "last %d days (%s to %s)"
                                      % (days, start.strftime("%Y-%m-%d"), end.strftime("%Y-%m-%d")))
    code, log_error, pull_error = 0, None, None

    # The runs and their jobs. Without them nothing can be told.
    try:
        if one_id:
            periods = [Period([github.one_run(one_id)])]
        else:
            PROGRESS.step("reading the workflow runs of the last %d days, and of the %d before" % (days, days))
            split = start - datetime.timedelta(days=days)
            both = github.runs(split, end)
            periods = [Period([r for r in both if r["created"] >= start.timestamp()]),
                       Period([r for r in both if r["created"] < start.timestamp()])]
        # A run whose only attempt was skipped ran no job: no call for it.
        todo = [r for p in periods for r in p.runs if r["status"] == "completed"
                and not (r["conclusion"] == "skipped" and r["attempt"] == 1)]
        plain = [r for r in todo if r["attempt"] == 1 and r["node"]]
        groups = [plain[i:i + BATCH] for i in range(0, len(plain), BATCH)]
        groups += [[r] for r in todo if not (r["attempt"] == 1 and r["node"])]
        answers = side_by_side(groups, github.jobs_of, "reading the jobs of %d runs" % len(todo), FAILED_READS_MAX)
        if one_id and isinstance(answers.get(one_id), GitHubError):
            raise answers[one_id]
        for p in periods:
            p.count(answers)
    except GitHubError as e:
        why = clean(e)
        if opts["--json"]:
            doc.update({k: None for k in ("now", "before", "total_change", "jobs", "steps", "suites", "pull_requests",
                                          "not_read")}, error=why, commands=github.commands)
            sys.stdout.write(json.dumps(doc, sort_keys=True) + "\n")    # out: strings cleaned and redacted
        else:
            for ln in (title, "", "%s: %s." % (CANNOT[0].upper() + CANNOT[1:], why)):
                say(ln)
        raise Stop("a GitHub read could not finish (%s); no number is told" % why, 1)
    now, before = periods[0], periods[1] if len(periods) > 1 else None
    if any(p.unread for p in periods):
        code = 1

    # The logs, for the suites only.
    samples = [p.sample(opts["--logs"]) if opts["--logs"] else [] for p in periods]
    ids = [i for s in samples for i in s]
    if ids:
        try:
            logs = side_by_side([[i] for i in ids], lambda g: {g[0]: twice(lambda i: log_groups(github.log(i)), g[0])},
                                "reading the logs of %d sampled runs" % len(ids))
            for p, s in zip(periods, samples):
                p.count_logs({i: logs[i] for i in s})
                code = 1 if p.failed_logs else code
        except GitHubError as e:
            log_error, code = clean(e), 1

    # The pull requests.
    pulls = None
    if not one_id and github.mode != "off":
        pull_error = NO_PULLS
    elif not one_id:
        try:
            PROGRESS.step("reading the pull requests")
            found = github.pulls((start - datetime.timedelta(days=days)).timestamp())
            pulls = [pull_numbers(p, found) for p in periods]
        except GitHubError as e:
            pull_error, code = clean(e), 1

    flows = set().union(*(p.unread_flows for p in periods))
    log_flows = flows.union(*(p.log_flows for p in periods))
    job_rows = rows_of(now.jobs, before and before.jobs, lambda k: k[0] in flows, now.seconds)
    stepless = set().union(*(p.stepless for p in periods))
    step_rows = rows_of(now.steps, before and before.steps, lambda k: k[0] in flows or k[:2] in stepless, now.seconds)
    suite_rows = rows_of(now.suites, before and before.suites, lambda k: k[0] in log_flows, now.logs_seconds)
    no_groups = sorted(k for k, v in now.in_suites.items() if v == "no groups")

    def split_of(key):
        v = now.in_suites.get(key, "not read")
        return v if isinstance(v, str) else "%.0f%%" % v

    missing = not_read(now, "Runs of this period" if before else "This run")
    if before:
        missing += not_read(before, "Runs of the period before")
    if github.mode != "off":
        missing.append("Cannot check with the agent-token mode on: the earlier attempts of a re-run (their minutes and "
                       "failures are not in these numbers), whether a job without steps had a runner (it counts as "
                       "never started), and the minutes per pull request.")
    for i, n in enumerate(pulls or []):
        which = ("this period", "the period before")[i]
        if n["unmatched_runs"]:
            missing.append("Pull requests, %s: %s without one single pull request that fits." % (
                which, many(n["unmatched_runs"], "run")))
        if n["left_out"]:
            missing.append("Pull requests, %s: %d left out, with a run still going or not read." % (which, n["left_out"]))
    tot = total_change(now, before) if before else (None, None)

    if opts["--json"]:
        jobs = rows_doc(job_rows, ("workflow", "job"))
        for d, r in zip(jobs, job_rows):
            v = now.in_suites.get(r[0], "not read")
            d["cancelled"], d["in_suites"] = r[1].cancelled, v if isinstance(v, str) else round(v, 1)
        doc.update(now=period_doc(now), before=period_doc(before) if before else None,
                   total_change={"percent": None if tot[0] is None else round(tot[0], 1), "note": tot[1]},
                   jobs=jobs, steps=rows_doc(step_rows, ("workflow", "job", "step")),
                   suites={"error": log_error, "logs_read": [len(p.logs_read) for p in periods],
                           "jobs_without_groups": [" > ".join(clean(x) for x in k) for k in no_groups],
                           "rows": rows_doc(suite_rows, ("workflow", "suite")) if not log_error else None},
                   pull_requests=None if one_id else {"error": pull_error, "now": pulls_doc(pulls[0]) if pulls else None,
                                                      "before": pulls_doc(pulls[1]) if pulls else None},
                   not_read=missing, commands=github.commands)
        sys.stdout.write(json.dumps(doc, sort_keys=True) + "\n")        # out: strings cleaned and redacted
    else:
        out = [title, ""]
        least = "" if now.whole() else "at least "
        out.append("**Total: %s%s min** in %s of %s." % (
            least, mins(now.seconds), many(now.finished, "finished job"), many(len(now.runs), "run")))
        if before:
            out.append("The %d days before: %s%s min in %s of %s. Change: %s." % (
                days, "" if before.whole() else "at least ", mins(before.seconds), many(before.finished, "finished job"),
                many(len(before.runs), "run"), signed(*tot)))
        res = results(now)
        out.append("Runs, by their last attempt: %s." % ", ".join("%d %s" % (res[k], k) for k in (
            "green", "failed", "cancelled", "skipped", "other")))
        out.append("Not in the tables: %s, stopped after %s%s min in all; %s that never started (no minutes)%s." % (
            many(now.cancelled, "cancelled job"), "at least " if now.bad_cancelled else "", mins(now.cancelled_seconds),
            many(now.never, "job"),
            "; %s without any job" % many(len(now.empty), "run") if now.empty else ""))
        if job_rows:
            out += ["", "### Per job", ""] + table("Workflow > job", job_rows, opts["--top"], split_of)
        if step_rows:
            out += ["", "### Per step", ""] + table("Workflow > job > step", step_rows, opts["--top"])
        out += ["", "### Per suite", ""]
        if log_error:
            out.append("%s: %s." % (CANNOT[0].upper() + CANNOT[1:], log_error))
        elif not opts["--logs"]:
            out.append("Not split: no log was read (--logs 0).")
        elif not any(samples):
            out.append("Not split: no run has a log to read (a minute or more of finished jobs, and no job that never started).")
        else:
            out.append("From the logs of %s (%s%s min)%s, by log group; Minutes and Share are of those runs only." % (
                many(len(now.logs_read), "run"), "" if now.logs_whole else "at least ", mins(now.logs_seconds),
                " and %d of the period before" % len(before.logs_read) if before else ""))
            if suite_rows:
                out += [""] + table("Workflow > suite", suite_rows, opts["--top"])
            if no_groups:
                out += ["", "Cannot be split further than their steps (no log groups): %s." % ", ".join(
                    cell(*k) for k in no_groups[:10]) + (" And %d more." % (len(no_groups) - 10)
                                                         if len(no_groups) > 10 else "")]
        if not one_id:
            out += ["", "### Per pull request", ""]
            if pull_error == NO_PULLS:
                out.append(NO_PULLS[0].upper() + NO_PULLS[1:] + ".")
            elif pull_error:
                out.append("%s: %s." % (CANNOT[0].upper() + CANNOT[1:], pull_error))
            for i, n in enumerate(pulls or []):
                which = ("This period", "The period before")[i]
                if not n["count"]:
                    out.append("- %s: no pull request with CI minutes." % which)
                    continue
                s, c = n["seconds"], n["cancelled"]
                out.append("- %s, %s: median %s min, highest %s (#%d). Cancelled jobs on top: median %s, "
                           "highest %s (#%d)." % (which, many(n["count"], "pull request"), mins(s["median"]), mins(s["highest"]),
                                                  s["highest_pr"], mins(c["median"]), mins(c["highest"]),
                                                  c["highest_pr"]))
        out += ["", "### Not read", ""] + (["- " + m for m in missing] or ["Nothing: every read finished."])
        for ln in out:
            say(ln)
    note("factory test-time: %d read commands" % github.commands)
    if code:
        raise Stop("a GitHub read could not finish; the report names what it cannot tell", code)
    return 0


def main(argv):
    if fac._doctor is None:
        note("factory test-time: factory-doctor.py is missing or broken; restore the core with factory update")
        return 1
    try:
        return cmd_test_time(argv)
    except Stop as e:
        if e.message:
            note("factory test-time: %s" % e.message)
        return e.code
    except GitHubError as e:
        note("factory test-time: %s" % e)
        return 1


if __name__ == "__main__":
    try:
        for stream in (sys.stdout, sys.stderr):
            stream.reconfigure(errors="backslashreplace")
        code = main(sys.argv[1:])
        sys.stdout.flush()
    except KeyboardInterrupt:
        code = 130
    except BaseException:  # noqa: B036 (one fixed line, never a traceback with values in it)
        try:
            sys.stderr.write("factory test-time: internal error; report it to the factory repo\n")   # out: fixed
        except BaseException:  # noqa: B036
            pass
        code = 70
    sys.exit(code)
