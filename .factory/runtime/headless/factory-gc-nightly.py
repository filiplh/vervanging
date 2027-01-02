"""factory-gc-nightly: the machine's nightly worktree clean-up (runtime/headless.md › The nightly clean-up).

    python3 -I -B factory-gc-nightly.py run [--projects DIR] [--core DIR|--no-core] [--timeout-minutes M]
                                            [--grace-seconds S] [--dry-run]
    python3 -I -B factory-gc-nightly.py last [--dry-run] | plist [...] | install [...] | uninstall
    python3 -I -B factory-gc-nightly.py enroll [...] | trusted | revoke NAME

Which repositories: every entry of the projects folder (links followed) that holds factory.yaml and
.factory/core.lock, as the dashboard finds them, plus the core repo this file runs from (or --core). Nothing else.

Finding one never allows running its tools: the owner enrolls each project once (enroll), and before every run
factory-trust.py checks its folder, its repository and its tools against the release of the core it has installed. What
runs is a private copy of that release's tools. A repository that is refused gets no call and an error that says why.

Per repository, from its root checkout, after its emergency stop says "not paused":
  1. <gc> --apply --remove-worktrees --include-detached --min-age 4320   (quarantine what is idle 3 days)
  2. <gc> --purge-quarantine --apply --min-age 10080                   (delete what has rested 7 days)
where <gc> is the factory-gc of the core version the repository has installed, or the core's own for the core.
factory gc judges every worktree itself (clean, not in use, every commit on GitHub, PR merged or closed) and never
touches the main checkout or the checkout it runs from. When a call's time is nearly up it is asked to stop between two
worktrees: that is no error, and the record says how many are done and how many are left. A paused factory (factory-pause status exit 3), or one whose
pause cannot be read (exit 1, twice), is skipped. An error in one repository never stops the others.

Output: a log and a last-run record (JSON) under ~/.factory/gc-nightly/. Standard library only.
"""
import fcntl
import functools
import hashlib
import importlib.util
import json
import os
import plistlib
import re
import shlex
import shutil
import signal
import stat
import subprocess
import sys
import tempfile
import time
from datetime import datetime

PROG = "factory-gc-nightly"
HERE = os.path.dirname(os.path.realpath(__file__))
SCRIPT = os.path.join(HERE, PROG)
LABEL = "local.factory-gc-nightly"
DEFAULT_AT = "06:15"            # after the night hunts' usual windows (shifts.night), before a working day starts
# Per factory-gc call, on a clock that stands still while the machine sleeps (time.monotonic, on macOS and Linux): a
# limit on work, so a machine that sleeps through the night does not lose its turn. At the limit less STOP_MARGIN (or
# a quarter of a short limit) gc is asked to stop between two worktrees; at the limit itself it is stopped.
DEFAULT_TIMEOUT_MINUTES = 180
STOP_MARGIN = 15 * 60           # seconds: the longest one worktree may take, with a wide margin
STOP_ENV = "FACTORY_GC_STOP_FILE"  # an older factory-gc does not know it, and then only the limit itself holds
DEFAULT_GRACE_SECONDS = 60      # after a time-out: SIGTERM, then SIGKILL to what is left of the group
DRAIN_SECONDS = 10              # the longest wait for the last output, or for the group after SIGKILL
QUARANTINE = ["--apply", "--remove-worktrees", "--include-detached", "--min-age", "4320"]
PURGE = ["--purge-quarantine", "--apply", "--min-age", "10080"]
FACTORY_FILES = ("factory.yaml", os.path.join(".factory", "core.lock"))
LOG_CAP = 1024 * 1024           # bytes; a bigger log is renamed to <log>.1 (one kept) at the start of a run
RECORD_SCHEMA = 1

DONE, ERROR, BUSY, BAD = 0, 1, 3, 64

Q_APPLY = re.compile(r"^Moved (\d+) worktrees into quarantine in .* \((\d+) refused\)\. Nothing was deleted\.$")
Q_DRY = re.compile(r"^Dry run: (\d+) worktrees would be moved into quarantine\.")
P_APPLY = re.compile(r"^Deleted (\d+) quarantined worktrees from .* \((\d+) waiting, (\d+) kept\)\. "
                     r"Free space: (\d+) MB -> (\d+) MB\.$")
P_DRY = re.compile(r"^Dry run: (\d+) quarantined worktrees would be deleted \((\d+) waiting, (\d+) kept\)\.")
P_EMPTY = "Nothing is in quarantine."
LEFT = re.compile(r"^Stopped because the time is up: (\d+) of (\d+) worktrees are left for the next run\.$")


class Stop(Exception):
    def __init__(self, msg, code=ERROR):
        Exception.__init__(self, msg)
        self.code = code


@functools.lru_cache(maxsize=None)
def load_trust():
    """factory-trust.py next to this file: the one rule for which project tools may run, shared with the dashboard."""
    path = os.path.join(HERE, "factory-trust.py")
    if not os.path.isfile(path):
        raise Stop("factory-trust.py is missing next to it; restore the core files with factory update")
    spec = importlib.util.spec_from_file_location("factory_trust", path)
    mod = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(mod)
    return mod


def now():
    return datetime.now().astimezone().isoformat(timespec="seconds")


def home():
    h = os.environ.get("HOME")
    if not h or not os.path.isabs(h):
        raise Stop("HOME is not set to an absolute path")
    return h


def state_dir():
    return os.path.join(home(), ".factory", "gc-nightly")


def record_path(dry):
    return os.path.join(state_dir(), "last-dry-run.json" if dry else "last-run.json")


# --- writing outside a repository ---------------------------------------------------------------------------------
# Every file this tool writes or removes lives under HOME (its state folder and the launchd job); HOME itself is the
# trust root. Each command first runs a preflight (below) over every folder part, every name and every temporary name
# it will write or remove, and only then acts. A folder part that is a symlink, a file or a special file, a name that
# is a symlink, a folder, a FIFO or any other special file, and anything at all at a temporary name are refused with
# nothing done: never followed, truncated or replaced. A regular file at the tool's own name is its own earlier
# output. The same checks run again at write time, with O_EXCL and O_NOFOLLOW, for what changes in between.

def refuse(path, what, remove=False):
    if remove:
        return Stop("refuses to remove %s: %s; nothing was unloaded or removed. Move it away and run again"
                    % (path, what))
    return Stop("refuses to write %s: %s; nothing was written. Move it away and run again" % (path, what))


def kind(path):
    """None when nothing is at path; otherwise "file", "symlink", "folder" or "special file"."""
    try:
        st = os.lstat(path)
    except FileNotFoundError:
        return None
    except NotADirectoryError:  # a part of its folder turned into a file after the preflight
        raise refuse(path, "a part of its folder is not a folder")
    if stat.S_ISLNK(st.st_mode):
        return "symlink"
    if stat.S_ISREG(st.st_mode):
        return "file"
    if stat.S_ISDIR(st.st_mode):
        return "folder"
    return "special file"


def parts_below_home(path):
    """The folders from HOME down to path, HOME left out: [HOME/a, HOME/a/b, ...]."""
    base = home()
    rel = os.path.relpath(path, base)
    if rel == os.pardir or rel.startswith(os.pardir + os.sep) or os.path.isabs(rel):
        raise Stop("%s is not below HOME (%s)" % (path, base))
    parts, cur = [], base
    for part in [] if rel == os.curdir else rel.split(os.sep):
        cur = os.path.join(cur, part)
        parts.append(cur)
    return parts


def check_folders(path, remove=False):
    """Every part of folder path below HOME that exists is a real folder. Creates nothing; a missing part ends the
    walk, since nothing can be below it."""
    for cur in parts_below_home(path):
        k = kind(cur)
        if k is None:
            return
        if k != "folder":
            raise refuse(("anything below %s" if remove else "below %s") % cur, "it is a %s, not a folder" % k,
                         remove)


def check_file(path):
    """A name this tool writes: its folder parts are real folders, and nothing is there or a regular file of its own."""
    check_folders(os.path.dirname(path))
    k = kind(path)
    if k not in (None, "file"):
        raise refuse(path, "it is a %s" % k)


def tmp_name(path):
    return "%s.tmp.%d" % (path, os.getpid())


def refuse_tmp(path, tmp, what):
    return Stop("refuses to write %s: %s is already at its temporary name %s; nothing was written.\n"
                "Only this tool uses that name, for a moment while it writes (a run that stopped part-way can leave "
                "one behind): it is safe to delete." % (path, what, tmp))


def check_tmp(path):
    """The temporary name next to path: its folder parts are real folders, and nothing at all is there."""
    tmp = tmp_name(path)
    check_folders(os.path.dirname(tmp))
    k = kind(tmp)
    if k is not None:
        raise refuse_tmp(path, tmp, "a " + k)


def preflight(folders=(), files=(), replaced=()):
    """Before a command acts: the folders it makes or uses, the names it writes (logs, lock) and the names it replaces
    through a temporary name (records, the job file), all checked, nothing created."""
    for d in folders:
        check_folders(d)
    for f in list(files) + list(replaced):
        check_file(f)
    for f in replaced:
        check_tmp(f)


def ensure_dirs(path, mode=0o700):
    """Make path and its missing parents below HOME as real folders; a symlinked or special part is refused."""
    for cur in parts_below_home(path):
        k = kind(cur)
        if k is None:
            try:
                os.mkdir(cur, mode)
            except FileExistsError:
                pass
            k = kind(cur)
        if k != "folder":
            raise refuse("below %s" % cur, "it is a %s, not a folder" % k)


def open_append(path):
    """Open a log or lock file for appending, never through a symlink, a FIFO or another special file."""
    check_file(path)
    try:
        fd = os.open(path, os.O_WRONLY | os.O_APPEND | os.O_CREAT | os.O_NOFOLLOW | os.O_NONBLOCK, 0o600)
    except OSError as e:
        raise refuse(path, e.strerror or str(e))
    if not stat.S_ISREG(os.fstat(fd).st_mode):
        os.close(fd)
        raise refuse(path, "it is not a regular file")
    return os.fdopen(fd, "a", encoding="utf-8", errors="replace")


def write_new(path, data, mode=0o600):
    """Write data to path through a fresh temporary file next to it, then rename it into place."""
    check_file(path)
    tmp = tmp_name(path)
    try:
        fd = os.open(tmp, os.O_WRONLY | os.O_CREAT | os.O_EXCL | os.O_NOFOLLOW, 0o600)
        os.fchmod(fd, mode)
    except FileExistsError:
        raise refuse_tmp(path, tmp, "a %s" % (kind(tmp) or "file"))
    except OSError as e:
        raise refuse(tmp, e.strerror or str(e))
    try:
        with os.fdopen(fd, "w", encoding="utf-8") as f:
            f.write(data)
        check_file(path)
        os.replace(tmp, path)
    except BaseException:
        try:
            os.unlink(tmp)
        except OSError:
            pass
        raise


def git(path, *args):
    try:
        res = subprocess.run(["git", "-C", path] + list(args), capture_output=True, text=True, timeout=30)
    except (OSError, subprocess.SubprocessError):
        return None
    return res.stdout.strip() if res.returncode == 0 else None


def main_checkout(path):
    """The main checkout of the repository that holds path, else None."""
    common = git(path, "rev-parse", "--path-format=absolute", "--git-common-dir")
    if not common or os.path.basename(common.rstrip(os.sep)) != ".git":
        return None
    return os.path.realpath(os.path.dirname(common.rstrip(os.sep)))


def remote_repo(path):
    url = git(path, "config", "--get", "remote.origin.url") or ""
    m = re.search(r"github\.com[:/]+([A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+?)(?:\.git)?/?$", url)
    return m.group(1) if m and ".." not in m.group(1) else None


def default_core():
    """The main checkout of the repo this file is in, when it is the core repo (it holds core/bin/factory-gc)."""
    root = main_checkout(HERE)
    if root and os.path.isfile(os.path.join(root, "core", "bin", "factory-gc")):
        return root
    return None


def find_factories(projects_dir, core, known=None):
    """(factories, skipped): the dashboard's rule, minus the core repo itself. known: the trust file; an enrolled folder
    keeps the name it was enrolled as, and of two folders that name one repository it is the one taken."""
    entries = sorted(os.listdir(projects_dir))
    core_real = os.path.realpath(core) if core else None
    core_remote = remote_repo(core) if core else None
    found, skipped, seen = [], [], set()
    for entry in entries:
        if entry.startswith("."):
            continue
        path = os.path.join(projects_dir, entry)
        if not os.path.isdir(path):
            skipped.append({"entry": entry, "why": "a broken link" if os.path.islink(path) else "not a folder"})
            continue
        missing = [f for f in FACTORY_FILES if not os.path.isfile(os.path.join(path, f))]
        if missing:
            skipped.append({"entry": entry, "why": "no " + " and no ".join(missing)})
            continue
        real = os.path.realpath(path)
        if real in seen:
            skipped.append({"entry": entry, "why": "the same folder as another entry"})
            continue
        seen.add(real)
        repo = known.named(real, remote_repo(real)) if known else remote_repo(real)
        if real == core_real or (repo and repo == core_remote):
            skipped.append({"entry": entry, "why": "the core repo, cleaned as the core"})
            continue
        name = repo.split("/", 1)[1] if repo else entry
        found.append((entry, {"name": name, "repo": repo, "kind": "factory", "path": real,
                              "gc": os.path.join(real, ".factory", "bin", "factory-gc"),
                              "pause": os.path.join(real, ".factory", "bin", "factory-pause")}))
    found.sort(key=lambda x: not (known and x[1]["path"] in known.projects))
    out, remotes = [], set()
    for entry, f in found:
        if f["repo"] and f["repo"] in remotes:
            skipped.append({"entry": entry, "why": "a second checkout of %s" % f["repo"]})
            continue
        remotes.add(f["repo"])
        out.append(f)
    out.sort(key=lambda f: (f["name"].lower(), f["name"]))
    skipped.sort(key=lambda s: s["entry"])
    return out, skipped


def core_target(core):
    real = os.path.realpath(core)
    repo = remote_repo(real)
    return {"name": repo.split("/", 1)[1] if repo else os.path.basename(real), "repo": repo, "kind": "core",
            "path": real, "gc": os.path.join(real, "core", "bin", "factory-gc"),
            "pause": os.path.join(real, "core", "bin", "factory-pause")}


# --- the log ----------------------------------------------------------------------------------------------------

class Log:
    def __init__(self, path):
        self.path = path
        cap(path)
        self.f = open_append(path)

    def line(self, text):
        self.f.write("%s %s\n" % (now(), text))
        self.f.flush()

    def block(self, out):
        for ln in out.splitlines():
            self.f.write("    | %s\n" % ln)
        self.f.flush()


def cap(path):
    """Keep a file below LOG_CAP: a bigger one becomes <path>.1, replacing the older one. A symlink or special file at
    either name is refused, so rotation never moves or replaces anything but the tool's own log."""
    check_file(path)
    check_file(path + ".1")
    try:
        if os.lstat(path).st_size > LOG_CAP:
            os.replace(path, path + ".1")
    except FileNotFoundError:
        pass


# --- one call of a tool -----------------------------------------------------------------------------------------

def call_gc(argv, tools, timeout, grace):
    """call(), with a file for gc to look for between two worktrees: made when the time is nearly up. Without a place for
    that file (a full disk, which is when the clean-up is needed most) only the limit itself holds."""
    try:
        folder = tempfile.mkdtemp(prefix=PROG + ".")
    except OSError:
        return call(argv, tools, timeout, grace)
    try:
        return call(argv, tools, timeout, grace, os.path.join(os.path.realpath(folder), "stop"))
    finally:
        shutil.rmtree(folder, ignore_errors=True)


def call(argv, tools, timeout, grace=DEFAULT_GRACE_SECONDS, stop_file=None):
    """(rc, output) of argv, started in the open folder that tools were checked in. rc None: the call could not start or ran past its time (output says which). With stop_file, the
    call learns its path in STOP_ENV, and the file is made shortly before the time is up. Past its time, the
    whole process group is stopped (stop_group) and the output is drained for at most DRAIN_SECONDS, so a process
    that keeps the pipe open (in the group or out of it) never holds the run."""
    env = dict(os.environ)
    env["FACTORY_PROGRESS"] = "0"
    env.pop(STOP_ENV, None)
    margin = 0
    if stop_file:
        env[STOP_ENV] = stop_file
        margin = min(STOP_MARGIN, timeout / 4)
    try:
        p = tools.start(argv, env, stdin=subprocess.DEVNULL, stdout=subprocess.PIPE, stderr=subprocess.STDOUT,
                        start_new_session=True)
    except OSError as e:
        return None, "could not start %s: %s" % (os.path.basename(argv[1] if len(argv) > 1 else argv[0]),
                                                 e.strerror or e)
    try:
        if stop_file:
            try:
                out, _ = p.communicate(timeout=timeout - margin)
                return p.returncode, out.decode("utf-8", "replace")
            except subprocess.TimeoutExpired:
                try:
                    open(stop_file, "x").close()
                except OSError:
                    pass  # gc is not asked, and the limit itself still holds
        out, _ = p.communicate(timeout=margin or timeout)
        return p.returncode, out.decode("utf-8", "replace")
    except subprocess.TimeoutExpired:
        stop_group(p, grace)
        try:
            out, _ = p.communicate(timeout=DRAIN_SECONDS)
        except subprocess.TimeoutExpired as e:  # something outside the group still holds the pipe: let it go
            out = e.output or b""
            p.stdout.close()
            try:
                p.wait(timeout=DRAIN_SECONDS)
            except subprocess.TimeoutExpired:
                pass
        return None, out.decode("utf-8", "replace") + "\n(stopped after %g min)" % round(timeout / 60, 2)


def group_gone(p):
    p.poll()  # reap the leader, so a zombie leader does not count as a member
    try:
        os.killpg(p.pid, 0)
    except ProcessLookupError:
        return True
    except OSError:
        return False
    return False


def stop_group(p, grace):
    """SIGTERM to the process group; once grace seconds pass with any member left (the leader may be gone already),
    SIGKILL to every member. Bounded: at most grace + DRAIN_SECONDS."""
    for sig, wait in ((signal.SIGTERM, grace), (signal.SIGKILL, DRAIN_SECONDS)):
        try:
            os.killpg(p.pid, sig)
        except OSError:
            return
        end = time.monotonic() + wait
        while time.monotonic() < end:
            if group_gone(p):
                return
            time.sleep(0.1)


def last_line(out):
    lines = [ln.strip() for ln in out.splitlines() if ln.strip()]
    return lines[-1][:300] if lines else "no output"


def last_match(rx, out):
    m = None
    for ln in out.splitlines():
        m = rx.match(ln.strip()) or m
    return m


# --- one repository ---------------------------------------------------------------------------------------------

def paused(t, ask, log):
    """'go', 'paused' or 'unknown'. ask(argv) gives (rc, output) of one pause check."""
    if not os.path.isfile(t["pause"]):
        log.line("%s: factory-pause is missing (%s)" % (t["name"], t["pause"]))
        return "unknown"
    for attempt in (1, 2):
        rc, out = ask(["/bin/sh", t["pause"], "status", "-q"])
        if rc == 0:
            return "go"
        if rc == 3:
            return "paused"
        log.line("%s: pause check %d: exit %s: %s" % (t["name"], attempt, rc, last_line(out)))
    return "unknown"


def blank(t):
    """A repository's entry in the record, before anything ran (its shape: runtime/headless.md › The record)."""
    return {"name": t["name"], "repo": t["repo"], "kind": t["kind"], "path": t["path"], "gc": t["gc"],
            "started": now(), "finished": None, "status": None, "quarantined": None, "quarantine_refused": None,
            "quarantine_left": None, "purged": None, "purge_waiting": None, "purge_kept": None, "purge_left": None,
            "free_mb_before": None, "free_mb_after": None, "freed_mb": None, "errors": []}


def left_of(out):
    """How many worktrees a call did not come to because its time was up; 0 when it came to all of them."""
    m = last_match(LEFT, out)
    return int(m.group(1)) if m else 0


def said_left(r):
    """For the log: "; time was up: 135 left to quarantine, 700 left to purge", or nothing."""
    parts = ["%d left to %s" % (r[k], w) for k, w in (("quarantine_left", "quarantine"), ("purge_left", "purge")) if r[k]]
    return "; time was up: " + ", ".join(parts) if parts else ""


def clean_one(t, dry, timeout, grace, log):
    """One repository's entry. Nothing of it runs before its tools are checked; what runs then is their private copy."""
    r = blank(t)
    log.line("%s: %s (%s)" % (t["name"], t["path"], t["kind"]))
    tools = None
    try:
        with checked_tools(t) as tools, tools.copy() as folder:
            log.line("%s: its tools are those of %s; a private copy of them runs" % (
                t["name"], "core " + tools.version if tools.version else "its checked-out commit"))
            return clean_checked(dict(t, gc=os.path.join(folder, "factory-gc"),
                                      pause=os.path.join(folder, "factory-pause")), r, tools, dry, timeout, grace, log)
    except load_trust().Refused as e:
        r["errors"].append(str(e) if tools and tools.started else "no tool ran: %s" % e)
    r["status"], r["finished"] = "error", now()
    log.line("%s: error; %s" % (t["name"], r["errors"][0]))
    return r


def clean_checked(t, r, tools, dry, timeout, grace, log):
    """clean_one() with t's tools in their private copy. Refused when its folder changes meanwhile."""
    refused = load_trust().Refused

    def step(name, run):  # run()'s (rc, output), with the folder checked right before it and again after it
        try:
            tools.recheck()
        except refused as e:
            raise refused("%s: not run: %s" % (name, e))
        rc, out = run()
        try:
            tools.recheck()
        except refused as e:
            log.line("%s: %s: exit %s, not counted" % (t["name"], name, rc))
            log.block(out)
            raise refused("%s: it ran, but its answer does not count: %s" % (name, e))
        return rc, out

    def gc(name, flags):
        return step(name, lambda: call_gc(["/bin/sh", t["gc"]] + flags, tools, timeout, grace))
    tools.recheck()
    rc, top = tools.git("rev-parse", "--show-toplevel")
    if rc != 0 or os.path.realpath(os.fsdecode(top).rstrip("\n")) != t["path"]:
        r["errors"].append("not the root of a git checkout")
    elif not os.path.isfile(t["gc"]):
        r["errors"].append("the core it has installed has no factory-gc; run factory update there")
    else:
        state = paused(t, lambda argv: step("pause check", lambda: call(argv, tools, 120)), log)
        if state != "go":
            r["status"] = "paused" if state == "paused" else "pause-unknown"
            if state == "unknown":
                r["errors"].append("could not tell whether the factory is paused; skipped")
            log.line("%s: skipped (%s)" % (t["name"], r["status"]))
            r["finished"] = now()
            return r
        def strip(flags):  # a dry run: the same calls without --apply, so gc changes nothing
            return [x for x in flags if x != "--apply"] if dry else flags
        # 1. quarantine
        rc, out = gc("quarantine", strip(QUARANTINE))
        log.line("%s: factory-gc %s: exit %s" % (t["name"], " ".join(strip(QUARANTINE)), rc))
        log.block(out)
        m = last_match(Q_DRY if dry else Q_APPLY, out)
        if m:
            r["quarantined"] = int(m.group(1))
            r["quarantine_refused"] = 0 if dry else int(m.group(2))
            r["quarantine_left"] = left_of(out)
        if rc != 0 or not m:
            r["errors"].append("quarantine: exit %s: %s" % (rc, last_line(out)))
        # 2. purge, also after a failed quarantine: it only deletes what rested its time untouched
        rc, out = gc("purge", strip(PURGE))
        log.line("%s: factory-gc %s: exit %s" % (t["name"], " ".join(strip(PURGE)), rc))
        log.block(out)
        m = last_match(P_DRY if dry else P_APPLY, out)
        if m:
            r["purged"], r["purge_waiting"], r["purge_kept"] = (int(m.group(i)) for i in (1, 2, 3))
            r["purge_left"] = left_of(out)
            if not dry:
                r["free_mb_before"], r["free_mb_after"] = int(m.group(4)), int(m.group(5))
                r["freed_mb"] = r["free_mb_after"] - r["free_mb_before"]
        elif rc == 0 and any(ln.strip() == P_EMPTY for ln in out.splitlines()):
            r["purged"], r["purge_waiting"], r["purge_kept"], r["purge_left"] = 0, 0, 0, 0
            m = True
        if rc != 0 or not m:
            r["errors"].append("purge: exit %s: %s" % (rc, last_line(out)))
    r["status"] = "error" if r["errors"] else "done"
    r["finished"] = now()
    log.line("%s: %s, quarantined %s, purged %s, freed %s MB%s%s" % (
        t["name"], r["status"], r["quarantined"], r["purged"], r["freed_mb"], said_left(r),
        "".join("; " + e for e in r["errors"])))
    return r


# --- which projects may run -------------------------------------------------------------------------------------
# The trust file is the owner's: these three commands are the only code that writes it, and a run only reads it.

def checked_tools(t):
    """t's checked tools, or Refused. The trust file is read again for each repository, so a project revoked during a
    long run is not begun any more."""
    known = load_trust().read()
    return (known.check_core if t["kind"] == "core" else known.check)(t["path"])


def trust_or_none():
    trust = load_trust()
    try:
        return trust.read()
    except trust.Refused:  # said for each repository, by checked_tools
        return None


def known_trust():
    trust = load_trust()
    try:
        return trust, trust.read()
    except trust.Refused as e:
        raise Stop(str(e))


def write_trust(text):
    path = os.path.join(home(), ".factory", load_trust().FILE)
    preflight(replaced=[path])
    ensure_dirs(os.path.dirname(path))
    write_new(path, text)
    known_trust()  # what was written can be used: whole, and yours alone
    print("%s: wrote %s" % (PROG, path))


def plain(text):
    """A folder's or an entry's name for the list a person decides on: one that could fake a line of it is escaped."""
    return text if text.isprintable() else ascii(text)


def cmd_enroll(args):
    """Shows what would be enrolled, and the command that writes exactly that; with that command's --apply CODE, writes."""
    got = parse(args, {"--projects", "--core", "--only", "--apply"}, set())
    projects, core = where(got)
    if not core:
        raise Stop("enroll needs the factory repo's main checkout: run it from there, or name it with --core DIR")
    trust = load_trust()
    try:
        old = trust.read(missing_ok=True)
        source = {"root": os.path.realpath(core), "repo": trust.origin_repo(os.path.realpath(core))}
        if not source["repo"]:
            raise trust.Refused("the factory repo has no GitHub remote named origin")
        new = trust.Trust(source, dict(old.projects) if old else {})
        with new.check_core(source["root"]):
            pass
        factories, skipped = find_factories(projects, core, new)
    except trust.Refused as e:
        raise Stop("nothing can be enrolled: %s" % e)
    except OSError as e:
        raise Stop("cannot list the projects folder %s: %s" % (projects, e.strerror or e))
    only = set(got["--only"].split(",")) if "--only" in got else None
    unmatched = set(only or ())
    print("The source of the tools (the factory repo):\n  %s  %s%s" % (
        source["repo"], plain(source["root"]), "" if old and old.core == source else "  NEW"))
    print("Projects:")
    for f in factories:
        names = {f["name"], f["repo"], os.path.basename(f["path"])}
        if only is not None and not names & only:
            continue
        unmatched -= names
        had = new.projects.get(f["path"])
        try:
            entry = {"repo": trust.origin_repo(f["path"]), "since": None}
            if not entry["repo"]:
                raise trust.Refused("it has no GitHub remote named origin")
            fd = trust.open_root(f["path"])
            try:
                entry["since"] = trust.lock_version(fd)
            finally:
                os.close(fd)
            with trust.Trust(source, {f["path"]: entry}).check(f["path"]):
                pass
        except trust.Refused as e:
            print("  %s  %s  %s: %s" % (f["repo"] or plain(f["name"]), plain(f["path"]),
                                       "stays enrolled, but is refused now" if had else "CANNOT be enrolled", e))
            continue
        if (had and trust.same_repo(had["repo"], entry["repo"])
                and trust.version_key(had["since"]) <= trust.version_key(entry["since"])):
            print("  %s  %s  core %s  enrolled already" % (entry["repo"], plain(f["path"]), entry["since"]))
            continue
        for root in [r for r, e in new.projects.items() if trust.same_repo(e["repo"], entry["repo"])]:
            if root != f["path"]:
                print("  %s  %s  REMOVED, in favour of the next line" % (entry["repo"], plain(root)))
            del new.projects[root]
        new.projects[f["path"]] = entry
        print("  %s  %s  core %s  %s" % (entry["repo"], plain(f["path"]), entry["since"], "CHANGED" if had else "NEW"))
    for s in skipped:
        print("  (not listed: %s, %s)" % (plain(s["entry"]), s["why"]))
    if unmatched:
        raise Stop("no such project here: %s; nothing was written" % ", ".join(sorted(unmatched)))
    text = trust.encode(new.core, new.projects)
    if old and text == trust.encode(old.core, old.projects):
        print("Nothing to enroll; nothing was written.")
        return DONE
    code = hashlib.sha256(text.encode("utf-8")).hexdigest()[:12]
    if "--apply" not in got:
        print("Nothing was written. Look at each folder and repository above. To enroll exactly this:\n  %s" % " ".join(
            shlex.quote(x) for x in [SCRIPT, "enroll"] + args + ["--apply", code]))
        return DONE
    if got["--apply"] != code:
        raise Stop("this is not the list that code %s was shown for; nothing was written. Look at the list above, and "
                   "run enroll again without --apply for its command" % got["--apply"])
    write_trust(text)
    return DONE


def cmd_trusted(args):
    """Every enrolled folder and whether its tools would run now. Writes nothing, and runs none of them."""
    parse(args, set(), set())
    trust, known = known_trust()
    rc = DONE
    for root, repo, check in [(known.core["root"], known.core["repo"], known.check_core)] + [
            (r, known.projects[r]["repo"], known.check) for r in sorted(known.projects)]:
        try:
            with check(root) as tools:
                print("ok       %s  %s%s" % (repo, root, "  core " + tools.version if tools.version else
                                             "  (the factory repo)"))
        except trust.Refused as e:
            rc = ERROR
            print("refused  %s  %s: %s" % (repo, root, e))
    return rc


def cmd_revoke(args):
    """Takes one project out of the trust file: by its folder, its repository or its repository's name."""
    if len(args) != 1 or args[0].startswith("--"):
        raise Stop("revoke takes one project: its folder, owner/name or name", BAD)
    trust, known = known_trust()
    hit = [r for r, e in known.projects.items() if args[0] in (r, e["repo"], e["repo"].split("/", 1)[1])]
    if len(hit) != 1:
        raise Stop("%s enrolled projects match %s; nothing was written" % (len(hit) or "no", args[0]))
    del known.projects[hit[0]]
    write_trust(trust.encode(known.core, known.projects))
    print("%s: %s is no longer enrolled: none of its tools run from now on" % (PROG, hit[0]))
    return DONE


# --- commands ---------------------------------------------------------------------------------------------------

def parse(args, takes, flags):
    got, i = {}, 0
    while i < len(args):
        a = args[i]
        if a in takes:
            if i + 1 >= len(args) or args[i + 1].startswith("--"):
                raise Stop("%s needs a value" % a, BAD)
            got[a] = args[i + 1]
            i += 2
        elif a in flags:
            got[a] = True
            i += 1
        else:
            raise Stop("unknown argument: %s (see --help)" % a, BAD)
    return got


def where(got):
    """(projects_dir, core or None) from --projects, --core and --no-core."""
    if "--core" in got and "--no-core" in got:
        raise Stop("--core and --no-core do not go together", BAD)
    projects = os.path.abspath(os.path.expanduser(got.get("--projects") or os.path.join(home(), ".t3", "projects")))
    if "--no-core" in got:
        core = None
    elif "--core" in got:
        core = os.path.realpath(os.path.expanduser(got["--core"]))
        if not os.path.isfile(os.path.join(core, "core", "bin", "factory-gc")):
            raise Stop("--core %s holds no core/bin/factory-gc" % core, BAD)
    else:
        core = default_core()
    return projects, core


def cmd_run(args):
    got = parse(args, {"--projects", "--core", "--timeout-minutes", "--grace-seconds"}, {"--no-core", "--dry-run"})
    projects, core = where(got)
    try:
        minutes = float(got.get("--timeout-minutes", DEFAULT_TIMEOUT_MINUTES))
    except ValueError:
        minutes = -1
    if not 0 < minutes <= 720:
        raise Stop("--timeout-minutes takes a number above 0, at most 720", BAD)
    grace = got.get("--grace-seconds", str(DEFAULT_GRACE_SECONDS))
    if not re.match(r"^[0-9]{1,3}$", grace) or not 1 <= int(grace) <= 300:
        raise Stop("--grace-seconds takes a whole number from 1 to 300", BAD)
    grace = int(grace)
    dry = bool(got.get("--dry-run"))
    load_trust()  # before the lock or a log line
    sd = state_dir()
    preflight(folders=[sd], files=[os.path.join(sd, name) for name in (
        "launchd.log", "launchd.log.1", "run.lock", "gc-nightly.log", "gc-nightly.log.1")],
              replaced=[record_path(dry)])  # before the lock, a log line or a gc call
    ensure_dirs(sd)
    cap(os.path.join(sd, "launchd.log"))
    lock = open_append(os.path.join(sd, "run.lock"))
    try:
        fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
    except OSError:
        print("%s: another run is going; nothing done" % PROG)
        return BUSY
    log = Log(os.path.join(sd, "gc-nightly.log"))
    rec = {"schema": RECORD_SCHEMA, "dry_run": dry, "started": now(), "finished": None, "status": None,
           "error": None, "projects_dir": projects, "core": core, "repos": [], "skipped": [], "totals": {}}
    log.line("run started (%s; projects %s; core %s)" % ("dry run" if dry else "apply", projects, core or "none"))
    targets = []
    try:
        factories, rec["skipped"] = find_factories(projects, core, trust_or_none())
        targets.extend(factories)
    except OSError as e:
        rec["error"] = "cannot list the projects folder %s: %s" % (projects, e.strerror or e)
        log.line(rec["error"])
    if core:
        targets.append(core_target(core))
    for t in targets:
        try:
            r = clean_one(t, dry, minutes * 60, grace, log)
        except Exception as e:  # one repository's failure never stops the others
            r = blank(t)
            r.update(finished=now(), status="error", errors=["%s: %s" % (type(e).__name__, e)])
            log.line("%s: error: %s" % (t["name"], r["errors"][0]))
        rec["repos"].append(r)
        print("%s: %s %s" % (PROG, r["name"], r["status"]))
    ints = lambda k: sum(r.get(k) or 0 for r in rec["repos"])
    rec["totals"] = {"repos": len(rec["repos"]), "quarantined": ints("quarantined"), "purged": ints("purged"),
                     "freed_mb": ints("freed_mb"), "paused": sum(r["status"] in ("paused", "pause-unknown")
                                                                 for r in rec["repos"]),
                     "errors": sum(1 for r in rec["repos"] if r.get("errors"))}
    bad = rec["error"] or rec["totals"]["errors"]
    rec["status"] = "errors" if bad else "ok"
    rec["finished"] = now()
    write_record(record_path(dry), rec)
    log.line("run finished: %s; quarantined %d, purged %d, freed %d MB, %d with errors" % (
        rec["status"], rec["totals"]["quarantined"], rec["totals"]["purged"], rec["totals"]["freed_mb"],
        rec["totals"]["errors"]))
    return ERROR if bad else DONE


def write_record(path, rec):
    write_new(path, json.dumps(rec, indent=2, sort_keys=True) + "\n")


def cmd_last(args):
    got = parse(args, set(), {"--dry-run"})
    path = record_path(bool(got.get("--dry-run")))
    try:
        with open(path, encoding="utf-8") as f:
            sys.stdout.write(f.read())
    except OSError:
        raise Stop("no record yet (%s)" % path)
    return DONE


def hhmm(at):
    m = re.match(r"^([01]\d|2[0-3]):([0-5]\d)$", at)
    if not m:
        raise Stop("--at takes HH:MM, local time (00:00 to 23:59)", BAD)
    return int(m.group(1)), int(m.group(2))


def render(args):
    got = parse(args, {"--at", "--projects", "--core"}, {"--no-core"})
    hour, minute = hhmm(got.get("--at", DEFAULT_AT))
    projects, core = where(got)
    dirs = []
    for tool in ("git", "gh", "python3", "lsof"):
        p = shutil.which(tool)
        if p and os.path.dirname(p) not in dirs:
            dirs.append(os.path.dirname(p))
        elif not p:
            print("%s: note: %s is not on PATH here, so the job's PATH leaves it out" % (PROG, tool), file=sys.stderr)
    for d in ("/usr/bin", "/bin", "/usr/sbin", "/sbin"):
        if d not in dirs:
            dirs.append(d)
    argv = ["/bin/sh", SCRIPT, "run", "--projects", projects] + (["--core", core] if core else ["--no-core"])
    log = os.path.join(state_dir(), "launchd.log")
    plist = {
        "Label": LABEL,
        "ProgramArguments": argv,
        "WorkingDirectory": home(),
        "StartCalendarInterval": {"Hour": hour, "Minute": minute},
        "StandardOutPath": log,
        "StandardErrorPath": log,
        "EnvironmentVariables": {"PATH": ":".join(dirs), "HOME": home()},
        "ProcessType": "Background",
        "LowPriorityIO": True,
        "RunAtLoad": False,
        "ExitTimeOut": 120,
    }
    return plistlib.dumps(plist, sort_keys=True).decode("utf-8"), core


def cmd_plist(args):
    data, _ = render(args)
    sys.stdout.write(data)
    return DONE


def agent_file():
    return os.path.join(home(), "Library", "LaunchAgents", LABEL + ".plist")


def launchctl(*args):
    try:
        res = subprocess.run(["launchctl"] + list(args), capture_output=True, text=True, timeout=60)
    except (OSError, subprocess.SubprocessError) as e:
        return 1, str(e)
    return res.returncode, (res.stdout + res.stderr).strip()


def cmd_install(args):
    # The job runs this very file; a linked worktree may itself be moved into quarantine one night.
    root = main_checkout(HERE)
    top = git(HERE, "rev-parse", "--show-toplevel")
    if not root or not top or os.path.realpath(top) != root:
        raise Stop("install from the repository's main checkout, not from a linked worktree (%s): the job keeps "
                   "running this file, and gc may move a worktree away" % HERE)
    data, core = render(args)
    path = agent_file()
    preflight(folders=[state_dir()], replaced=[path])  # before a folder is made or launchctl is called
    ensure_dirs(state_dir())
    ensure_dirs(os.path.dirname(path), 0o755)
    write_new(path, data, 0o644)
    if shutil.which("plutil"):
        res = subprocess.run(["plutil", "-lint", path], capture_output=True, text=True)
        if res.returncode != 0:
            raise Stop("plutil -lint refused %s: %s" % (path, (res.stdout + res.stderr).strip()))
    domain = "gui/%d" % os.getuid()
    launchctl("bootout", "%s/%s" % (domain, LABEL))  # an earlier install; not loaded is fine
    rc, out = launchctl("bootstrap", domain, path)
    if rc != 0:
        raise Stop("launchctl bootstrap %s %s failed: %s" % (domain, path, out))
    print("%s: installed %s (core %s). Try it once without changing anything: %s run --dry-run, then %s last "
          "--dry-run" % (PROG, path, core or "none", SCRIPT, SCRIPT))
    return DONE


def cmd_uninstall(args):
    parse(args, set(), set())
    path = agent_file()

    def job_file():  # before bootout, and again right before the removal; creates nothing
        check_folders(os.path.dirname(path), remove=True)
        k = kind(path)
        if k not in (None, "file"):
            raise Stop("leaves %s alone: it is a %s, not the job file this tool wrote; nothing was unloaded or "
                       "removed" % (path, k))
        return k
    job_file()
    rc, out = launchctl("bootout", "gui/%d/%s" % (os.getuid(), LABEL))
    if rc != 0:
        print("%s: launchctl bootout: %s (not loaded?)" % (PROG, out or "exit %d" % rc))
    if job_file() == "file":
        os.remove(path)
        print("%s: removed %s" % (PROG, path))
    return DONE


TRUST_USAGE = """
Which projects may run (runtime/headless.md, "Which projects may run"):
  factory-gc-nightly enroll [--projects DIR] [--core DIR] [--only NAME,...] [--apply CODE]
                                                     show what would be enrolled; with the code it shows, enroll it
  factory-gc-nightly trusted                         the enrolled projects, and whether their tools would run now
  factory-gc-nightly revoke NAME                     take one project out"""


def usage():
    with open(SCRIPT, encoding="utf-8") as f:
        for ln in f.read().splitlines()[1:]:
            if not ln.startswith("#"):
                break
            print(ln[2:])
    print(TRUST_USAGE)


def main(argv):
    if not argv or argv[0] in ("-h", "--help", "help"):
        usage()
        return DONE if argv else BAD
    cmds = {"run": cmd_run, "last": cmd_last, "plist": cmd_plist, "install": cmd_install, "uninstall": cmd_uninstall,
            "enroll": cmd_enroll, "trusted": cmd_trusted, "revoke": cmd_revoke}
    if argv[0] not in cmds:
        print("%s: unknown command %s (see --help)" % (PROG, argv[0]), file=sys.stderr)
        return BAD
    try:
        return cmds[argv[0]](argv[1:])
    except Stop as e:
        print("%s: %s" % (PROG, e), file=sys.stderr)
        return e.code


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
