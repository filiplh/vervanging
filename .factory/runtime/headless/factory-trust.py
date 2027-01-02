"""factory-trust: which project tools the machine's services may run by themselves (runtime/headless.md › Which
projects may run). The nightly clean-up (factory-gc-nightly.py) and the owner's dashboard load this one file, so both
follow one rule. It is a module, not a command.

Finding a project never allows running its code. A tool runs only when all of this holds:
  1. the owner enrolled the project: its folder (the real path) and its GitHub repository are in
     ~/.factory/trusted-projects.json, a file outside every project, opened by factory-safe-paths.py's rule (a real file
     of yours that only you can write, no link on the way). Nothing in a project can add to it;
  2. the folder is still that folder, reached through no link, and its `origin` is still that repository;
  3. the core version in the project's .factory/core.lock has a release tag (v<version>) in the factory repo that the
     owner enrolled, on that repo's origin/main, and is not older than the version the project was enrolled with. The
     lock only says which release to compare with: it grants nothing;
  4. every file in the release's core/bin is in the project's .factory/bin with the same bytes, no link on the way.
For the factory repo itself: 1 and 2, its checked-out commit is on its origin/main, and its core/bin is as in it.

What then runs is a private copy, written from the release's own bytes (Tools.copy), never a file of the project: a file
that changes after the check makes no difference. So a factory update needs no new enrollment.

The checked folder stays open until its tools have ended, and a tool starts in that open folder, not at its path
(Tools.start): a folder that takes its place, or a link at a folder above it, is never where a tool starts. A service
asks Tools.recheck() right before each start and again when the tool has ended; an answer given while the folder
changed is refused, never used.

    read()                        the trust file as a Trust; Refused when there is none or it cannot be used
    Trust.check(root)             the Tools of an enrolled project; Refused(why) otherwise. Used in a with statement:
                                  the folder is open until its end
    Trust.check_core(root)        the same for the factory repo
    Trust.named(root, repo)       the repository that root was enrolled as, or repo when it is not enrolled
    Tools.copy(parent)            a context manager: the folder of the private copy, removed at the end
    Tools.start(argv, env, ...)   a Popen whose working folder is the open folder
    Tools.recheck()               Refused when the path no longer leads to the open folder, or its repository changed
    encode(core, projects)        the trust file's text

What stays open: a tool that is running looks paths up by itself. factory-doctor turns its working folder into a full
path at its start and reads by that; factory-gc does so for the repository and each worktree, which it checks by inode
before it changes one. Whoever renames the folder in that time can lead those reads, and what git writes for them (a
fetch), elsewhere, and the recheck afterwards refuses the answer unless it was all put back. Only a program that already runs as you can do that (or one that may
write a folder above the project), and this rule cannot stop such a program anyway: it can write the trust file, the
factory repo and the private copy. Reasons name no folder, since the dashboard shows them. Standard library only, Python
3.8 and later.
"""
import functools
import importlib.util
import json
import os
import re
import shutil
import stat
import subprocess
import sys
import tempfile
from contextlib import contextmanager

HERE = os.path.dirname(os.path.realpath(__file__))
FILE = "trusted-projects.json"
WHERE = "~/.factory/" + FILE
SCHEMA = 1
MAX_FILE = 1 << 20              # the trust file and a core.lock: a few hundred bytes a project, a hundred a core file
MERGED = "refs/remotes/origin/main"
# What the tools look for beside their own folder (factory-doctor: ../defaults.yaml, ../templates/labels.yaml). Data, so
# copied from the release and not compared: factory-doctor itself reports an edited one.
BESIDE = ("defaults.yaml", "templates/labels.yaml")

VERSION = re.compile(r"(0|[1-9][0-9]{0,5})\.(0|[1-9][0-9]{0,5})\.(0|[1-9][0-9]{0,5})")
REPO = re.compile(r"[A-Za-z0-9_.-]{1,100}/[A-Za-z0-9_.-]{1,100}")
# git@github.com:owner/repo(.git), ssh://git@github.com[:port]/owner/repo(.git), https://github.com/owner/repo(.git)
REMOTES = (re.compile(r"[A-Za-z0-9_.-]+@(?:www\.)?github\.com:(?P<repo>[^/]+/[^/]+?)(?:\.git)?/?"),
           re.compile(r"(?:ssh|git|https?)://(?:[^@/]+@)?(?:www\.|ssh\.)?github\.com(?::[0-9]+)?/"
                      r"(?P<repo>[^/]+/[^/]+?)(?:\.git)?/?"))

ENROLL = "runtime/headless/factory-gc-nightly enroll, in the factory repo"


class Refused(Exception):
    """No tool may run; str() is the reason, for a person."""


@functools.lru_cache(maxsize=None)
def safe_paths():
    """The core's factory-safe-paths.py: in core/bin of the factory repo, or in .factory/bin of a project."""
    for rel in (("..", "..", "core", "bin"), ("..", "..", "bin")):
        path = os.path.normpath(os.path.join(HERE, *rel, "factory-safe-paths.py"))
        if os.path.isfile(path):
            spec = importlib.util.spec_from_file_location("factory_safe_paths", path)
            mod = importlib.util.module_from_spec(spec)
            spec.loader.exec_module(mod)
            return mod
    raise Refused("factory-safe-paths.py is missing in this checkout, so %s cannot be read" % WHERE)


# --- starting a command in an open folder ---------------------------------------------------------------------------------

# A Popen takes its working folder by path. So the process first is this Python, which enters the open folder and then
# becomes the command (the same process, so its group and its exit code are the command's own). It puts back what Python
# changes at its start: the two signals it ignores, and the variables it adds.
ENTER = """import json, os, signal, sys
for name in ("SIGPIPE", "SIGXFSZ"):
    signal.signal(getattr(signal, name), signal.SIG_DFL)
for name in set(os.environ) - set(json.loads(sys.argv[2])):
    del os.environ[name]
os.fchdir(int(sys.argv[1]))
os.close(int(sys.argv[1]))
os.execvp(sys.argv[3], sys.argv[3:])
"""


def start_in(fd, argv, env=None, **kw):
    """A Popen of argv whose working folder is the open folder fd."""
    env = dict(os.environ) if env is None else env
    return subprocess.Popen([sys.executable or "python3", "-I", "-S", "-B", "-c", ENTER, str(fd),
                             json.dumps(sorted(env))] + list(argv), env=env, pass_fds=(fd,), **kw)


# --- git ----------------------------------------------------------------------------------------------------------------

def git(root, *args, fd=None, data=b""):
    """(exit code, output bytes) of a git command that reads; (None, b"") when it cannot run. It runs in the open folder
    fd, without one in root. No GIT_ variable of the caller reaches it, and it looks for no repository above root."""
    env = {k: v for k, v in os.environ.items() if not k.startswith("GIT_")}
    env.update(GIT_NO_REPLACE_OBJECTS="1", GIT_NO_LAZY_FETCH="1", GIT_OPTIONAL_LOCKS="0", GIT_TERMINAL_PROMPT="0",
               GIT_CEILING_DIRECTORIES=os.path.dirname(root))
    pipes = {"stdin": subprocess.PIPE, "stdout": subprocess.PIPE, "stderr": subprocess.DEVNULL}
    try:
        if fd is None:
            p = subprocess.Popen(["git", "-C", root] + list(args), env=env, **pipes)
        else:
            p = start_in(fd, ["git"] + list(args), env, **pipes)
        with p:
            try:
                out, _ = p.communicate(data, timeout=60)
            except BaseException:
                p.kill()
                raise
    except (OSError, subprocess.SubprocessError):
        return None, b""
    return p.returncode, out


def is_repo(text):
    return isinstance(text, str) and REPO.fullmatch(text) is not None and not any(
        part in (".", "..") for part in text.split("/"))


def origin_repo(root, fd=None):
    """owner/name of the GitHub remote `origin` of the checkout at root (open as fd), else None."""
    rc, out = git(root, "config", "--get", "remote.origin.url", fd=fd)
    if rc != 0:
        return None
    url = out.decode("utf-8", "replace").strip()
    for rx in REMOTES:
        m = rx.fullmatch(url)
        if m and is_repo(m.group("repo")):
            return m.group("repo")
    return None


def same_repo(a, b):
    return isinstance(a, str) and isinstance(b, str) and a.lower() == b.lower()  # as GitHub compares names


# --- reading below a folder ---------------------------------------------------------------------------------------------

def open_root(root):
    """A descriptor of the folder at root, its own real path."""
    try:
        if os.path.isabs(root) and os.path.realpath(root) == root:
            return os.open(root, os.O_RDONLY | os.O_DIRECTORY | os.O_NOFOLLOW | os.O_CLOEXEC)
    except (OSError, ValueError):
        pass
    raise Refused("its folder is gone, or is reached through a link")


def read_below(root_fd, rel, limit):
    """Up to limit + 1 bytes of the plain file rel below root_fd, None when it is missing. No link is followed."""
    parts, at = rel.split("/"), root_fd
    try:
        for i, part in enumerate(parts):
            last = i == len(parts) - 1
            flags = os.O_RDONLY | os.O_NOFOLLOW | os.O_CLOEXEC | (os.O_NONBLOCK if last else os.O_DIRECTORY)
            try:
                fd = os.open(part, flags, dir_fd=at)
            except FileNotFoundError:
                return None
            except OSError:
                raise Refused("its %s is a link, is reached through one, or cannot be read" % rel)
            if at != root_fd:
                os.close(at)
            at = fd
        if not stat.S_ISREG(os.fstat(at).st_mode):
            raise Refused("its %s is not a plain file" % rel)
        out = b""
        while len(out) <= limit:
            try:
                more = os.read(at, limit + 1 - len(out))
            except OSError:
                raise Refused("its %s cannot be read" % rel)
            if not more:
                break
            out += more
        return out
    finally:
        if at != root_fd:
            os.close(at)


def version_key(text):
    return tuple(int(x) for x in text.split("."))


def lock_version(root_fd):
    """The core version that the project's .factory/core.lock names. It says which release to compare with, no more."""
    raw = read_below(root_fd, ".factory/core.lock", MAX_FILE)
    if raw is None:
        raise Refused("its .factory/core.lock is missing")
    found = [ln.decode("ascii", "replace") for ln in raw.split(b"\n") if ln.startswith(b"version:")]
    text = found[0][len("version: "):] if len(found) == 1 and len(raw) <= MAX_FILE else ""
    if not VERSION.fullmatch(text) or found[0] != "version: " + text:
        raise Refused("its .factory/core.lock names no single core version (version: X.Y.Z)")
    return text


# --- the decision -------------------------------------------------------------------------------------------------------

class Tools:
    """The checked tools of one folder, which is open as fd until the end of the with statement. files: {path below the
    copy: (bytes, executable)}. started: whether start() was called."""

    def __init__(self, root, repo, version, files, fd):
        self.root, self.repo, self.version, self.files, self.fd = root, repo, version, files, fd
        self.started = False

    def __enter__(self):
        return self

    def __exit__(self, *_):
        os.close(self.fd)

    def start(self, argv, env=None, **kw):
        self.started = True
        return start_in(self.fd, argv, env, **kw)

    def git(self, *args):
        return git(self.root, *args, fd=self.fd)

    def recheck(self):
        try:
            fd = open_root(self.root)
            try:
                same = os.path.samestat(os.fstat(fd), os.fstat(self.fd))
            finally:
                os.close(fd)
        except Refused:
            same = False
        if not same:
            raise Refused("its folder is no longer the one that was checked")
        if not same_repo(origin_repo(self.root, self.fd), self.repo):
            raise Refused("its git remote is no longer %s" % self.repo)

    @contextmanager
    def copy(self, parent=None):
        """The bin folder of a private copy (0700, a new random name below parent, default the temporary folder), with
        the release's layout around it. Refused when it cannot be written."""
        base = None
        try:
            try:
                base = os.path.realpath(tempfile.mkdtemp(prefix="factory-tools.", dir=parent))
                for rel, (data, runs) in self.files.items():
                    path = os.path.join(base, *rel.split("/"))
                    os.makedirs(os.path.dirname(path), mode=0o700, exist_ok=True)
                    fd = os.open(path, os.O_WRONLY | os.O_CREAT | os.O_EXCL | os.O_NOFOLLOW, 0o500 if runs else 0o400)
                    with os.fdopen(fd, "wb") as f:
                        f.write(data)
            except OSError as e:
                raise Refused("a private copy of its tools could not be made (%s)" % (e.strerror or type(e).__name__))
            yield os.path.join(base, "bin")
        finally:
            if base:
                shutil.rmtree(base, ignore_errors=True)


def installed(rel):
    """Whether factory-install copies this file of core/bin into a project (its source_files: no tests, no caches)."""
    parts = rel.split("/")
    return not (".test." in parts[-1] or parts[-1] == ".DS_Store" or parts[-1].endswith(".pyc")
                or "tests" in parts[:-1] or "__pycache__" in parts[:-1])


class Trust:
    """core: {"root", "repo"} of the factory repo; projects: {root: {"repo", "since"}}."""

    def __init__(self, core, projects):
        self.core, self.projects = core, projects
        self._src, self._files = None, {}

    def named(self, root, repo):
        """What discovery calls the folder root, whose remote says repo: an enrolled one keeps the repository it was
        enrolled as. So one whose remote changed is refused under its own name, and takes no other's place. It allows
        nothing to run."""
        entry = self.projects.get(root)
        return repo if entry is None or same_repo(repo, entry["repo"]) else entry["repo"]

    def check(self, root):
        entry = self.projects.get(root)
        if entry is None:
            if any(same_repo(origin_repo(root), e["repo"]) for e in self.projects.values()):
                raise Refused("not enrolled: its repository is enrolled at another folder. If it moved: %s" % ENROLL)
            raise Refused("not enrolled, so none of its tools run. To trust it: %s" % ENROLL)
        fd = open_root(root)
        try:
            if not same_repo(origin_repo(root, fd), entry["repo"]):
                raise Refused("its git remote is not %s, which it was enrolled as" % entry["repo"])
            version = lock_version(fd)
            if version_key(version) < version_key(entry["since"]):
                raise Refused("it has core %s, older than the %s it was enrolled with" % (version, entry["since"]))
            with self._source():
                files = self._released(version)
            self._same(fd, ".factory/", files, "core %s" % version)
            return Tools(root, entry["repo"], version, files, fd)
        except BaseException:
            os.close(fd)
            raise

    def check_core(self, root):
        if root != self.core["root"]:
            raise Refused("not the factory repo that was enrolled. To trust it: %s" % ENROLL)
        with self._source():
            commit = self._commit("HEAD")
            if commit is None:
                raise Refused("its checked-out commit cannot be read")
            files = self._tree(commit, "its checked-out commit")
            self._same(self._src, "core/", files, "its checked-out commit")
            return Tools(root, self.core["repo"], None, files, os.dup(self._src))

    def _released(self, version):
        """The files of the release v<version> of the enrolled factory repo."""
        commit = self._commit("refs/tags/v" + version)
        if commit is None:
            raise Refused("core %s has no release tag in the factory repo on this machine (git fetch --tags there)"
                          % version)
        return self._tree(commit, "the release tag of core %s" % version)

    @staticmethod
    def _same(fd, prefix, files, of):
        for rel in sorted(files):
            if rel.startswith("bin/"):
                want = files[rel][0]
                got = read_below(fd, prefix + rel, len(want))
                if got is None:
                    raise Refused("its %s is missing; run factory update there" % (prefix + rel))
                if got != want:
                    raise Refused("its %s is not the one of %s" % (prefix + rel, of))

    @contextmanager
    def _source(self):
        """The enrolled factory repo, open as self._src: all that is read of it comes from that one folder."""
        try:
            self._src = open_root(self.core["root"])
        except Refused:
            raise Refused("the enrolled factory repo's folder is gone, or is reached through a link")
        try:
            if not same_repo(origin_repo(self.core["root"], self._src), self.core["repo"]):
                raise Refused("the enrolled factory repo's git remote is not %s" % self.core["repo"])
            yield
        finally:
            os.close(self._src)
            self._src = None

    def _git(self, *args, **kw):
        return git(self.core["root"], *args, fd=self._src, **kw)

    def _commit(self, name):
        rc, out = self._git("rev-parse", "-q", "--verify", name + "^{commit}")
        text = out.decode("ascii", "replace").strip()
        return text if rc == 0 and re.fullmatch(r"[0-9a-f]{40,64}", text) else None

    def _tree(self, commit, what):
        """{path below the copy: (bytes, executable)} of the tools at commit, which must be on origin/main."""
        if commit in self._files:
            return self._files[commit]
        rc, _ = self._git("merge-base", "--is-ancestor", commit, MERGED)
        if rc != 0:
            raise Refused("%s is not on the factory repo's origin/main%s"
                          % (what, "" if rc == 1 else ", or git cannot tell"))
        unread = Refused("git cannot read the tools of %s" % what)
        rc, out = self._git("ls-tree", "-r", "-z", "--full-tree", commit, "--", "core/bin",
                            *("core/" + rel for rel in BESIDE))
        if rc != 0:
            raise unread
        want = []
        for line in out.split(b"\0")[:-1]:
            head, _, path = line.partition(b"\t")
            mode, _, oid = head.split(b" ")
            rel = os.fsdecode(path)[len("core/"):]
            if not installed(rel):
                continue
            if mode not in (b"100644", b"100755"):
                raise Refused("%s holds a link among its tools" % what)
            want.append((rel, oid, mode == b"100755"))
        rc, out = self._git("cat-file", "--batch", data=b"".join(oid + b"\n" for _, oid, _ in want))
        files, at = {}, 0
        for rel, oid, runs in want:
            end = out.find(b"\n", at)
            m = re.fullmatch(re.escape(oid) + rb" blob ([0-9]+)", out[at:end]) if rc == 0 and end >= 0 else None
            if not m:
                raise unread
            at = end + 1 + int(m.group(1))
            if out[at:at + 1] != b"\n":
                raise unread
            files[rel] = (out[end + 1:at], runs)
            at += 1
        if not any(rel.startswith("bin/") for rel in files):
            raise Refused("%s holds no tools" % what)
        self._files[commit] = files
        return files


# --- the trust file -----------------------------------------------------------------------------------------------------

def encode(core, projects):
    return json.dumps({"schema": SCHEMA, "core": {"root": core["root"], "repo": core["repo"]},
                       "projects": [{"root": r, "repo": projects[r]["repo"], "since": projects[r]["since"]}
                                    for r in sorted(projects)]}, indent=2) + "\n"


def decode(raw):
    """The trust file's Trust. One wrong value refuses the whole file: never a part of it."""
    def fail(why):
        raise Refused("%s is damaged: %s. Move it away and enroll again" % (WHERE, why))

    def once(pairs):
        if len({k for k, _ in pairs}) != len(pairs):
            fail("a key stands in it twice")
        return dict(pairs)

    def keys(x, names, what):
        if not isinstance(x, dict) or set(x) != set(names):
            fail("%s must hold exactly %s" % (what, ", ".join(names)))

    def root(x, what):
        if not isinstance(x, str) or not os.path.isabs(x) or os.path.normpath(x) != x or "\0" in x:
            fail("%s is not a full path" % what)
        return x

    def repo(x, what):
        if not is_repo(x):
            fail("%s is not owner/name" % what)
        return x

    if len(raw) > MAX_FILE:
        fail("it is larger than 1 MiB")
    try:
        doc = json.loads(raw.decode("utf-8"), object_pairs_hook=once)
    except (UnicodeDecodeError, ValueError, RecursionError):
        fail("it is not JSON")
    keys(doc, ("schema", "core", "projects"), "it")
    if type(doc["schema"]) is not int or doc["schema"] != SCHEMA:
        fail("its schema is not %d" % SCHEMA)
    keys(doc["core"], ("root", "repo"), "core")
    core = {"root": root(doc["core"]["root"], "core.root"), "repo": repo(doc["core"]["repo"], "core.repo")}
    if not isinstance(doc["projects"], list):
        fail("projects is not a list")
    projects = {}
    for i, x in enumerate(doc["projects"]):
        what = "projects[%d]" % i
        keys(x, ("root", "repo", "since"), what)
        at, name = root(x["root"], what + ".root"), repo(x["repo"], what + ".repo")
        if at in projects or any(same_repo(name, e["repo"]) for e in projects.values()):
            fail("%s names a folder or a repository twice" % what)
        if not isinstance(x["since"], str) or not VERSION.fullmatch(x["since"]):
            fail("%s.since is not a core version" % what)
        projects[at] = {"repo": name, "since": x["since"]}
    return Trust(core, projects)


def read(missing_ok=False):
    """The trust file as a Trust. Without one: Refused, or None with missing_ok."""
    paths = safe_paths()
    fds = []
    try:
        fds.append(paths.open_home("the trusted projects (%s)" % WHERE))
        for name, where, folder in ((".factory", "~/.factory", True), (FILE, WHERE, False)):
            fd = paths.open_at(fds[-1], name, where, folder, False)
            if fd is None:
                if missing_ok:
                    return None
                raise Refused("no project is enrolled on this machine yet, so no project tool runs. To trust them: %s"
                              % ENROLL)
            fds.append(fd)
        raw = b""
        while len(raw) <= MAX_FILE:
            more = os.read(fds[-1], MAX_FILE + 1 - len(raw))
            if not more:
                break
            raw += more
    except paths.Unsafe as e:
        raise Refused(str(e))
    except OSError as e:
        raise Refused("%s cannot be read (%s)" % (WHERE, type(e).__name__))
    finally:
        for fd in fds:
            os.close(fd)
    return decode(raw)
