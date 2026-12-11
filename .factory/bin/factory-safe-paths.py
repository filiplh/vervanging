"""Safe paths for the machine state under ~/.factory: one copy, loaded with importlib by every tool that reads or keeps
such state (factory-usage for the usage ledger, factory.py for the machine's slots, and factory.py, factory-doctor.py
and factory-settings.py for ~/.factory/machine.yaml), as they load factory-doctor.py.

The rule: every folder and file of the state must be a real folder or a regular file (no symbolic link, no hard-linked
file), owned by you, and writable by nobody else (no group or other write bit). Each is opened below the one before by
descriptor (O_NOFOLLOW, relative to the parent's descriptor) and checked on the open descriptor, so a swap between the
check and the use cannot redirect a read or a write. HOME itself is trusted as your home. Missing folders and files
are created that way (0700 and 0600). Several processes may create the same folder or file at once: a file is created
only with O_EXCL and, when it exists, opened without O_CREAT, because a plain O_CREAT open can fail with ENOENT on
macOS while another process is creating the same file; a lookup that lands mid-creation is tried again (a bounded
number of times).

    open_home()                                     HOME, as a folder descriptor
    open_at(parent, name, where, folder, create,    name below the parent descriptor, checked; None when missing
            write=False, exclusive=False)            and not created. exclusive: create it new (O_EXCL), and let
                                                     FileExistsError through when the name is taken
    check_fd(fd, where, folder)                     the checks on an open descriptor
    open_machine_file()                             ~/.factory/machine.yaml for reading, checked; None when HOME is not
                                                     an absolute folder, or ~/.factory or the file is missing

Every refusal is Unsafe(message): `where` is how the message names the path (such as "~/.factory/usage"). A tool that
reports a refusal shows this message as it is, so every tool gives the same reason for the same file. Standard library
only; Python 3.8 and later, macOS and Linux. It never reads a credential and prints nothing.

One exception, on purpose: the private folders of `factory deploy` (~/.factory/deploy/, and its log and build folders
outside ~/.factory) are checked by factory.py's home_folder() and folder_problem() instead, by path. Deploy does not
trust HOME, since it runs its commands in an environment it rebuilds: it takes the account's home from the password
database and also checks every folder above it, up to / (root's or yours, and writable by others only when sticky
and root's). And it hands those folders by path to the commands it runs (git, a recipe's build), so a descriptor walk
here could not cover their use; what covers it is that no other account can change any folder on the way, and that
the agents' sandbox denies them writes to ~/.factory/deploy. State that a tool reads or writes only itself stays here.
"""

import errno
import os
import stat


class Unsafe(Exception):
    """A path that is not safe to use, or that cannot be opened; str() is the message."""


def unsafe(where, why, folder):
    return Unsafe("%s is not safe to use: %s; it must be a real %s of yours that only you can write. Nothing more was "
                  "read or written; fix it by hand" % (where, why, "folder" if folder else "file"))


def check_fd(fd, where, folder):
    """The checks on an open descriptor: type, owner, no group or other write, one link for a file."""
    st = os.fstat(fd)
    if folder and not stat.S_ISDIR(st.st_mode):
        raise unsafe(where, "not a folder", folder)
    if not folder and not stat.S_ISREG(st.st_mode):
        raise unsafe(where, "not a regular file", folder)
    if st.st_uid != os.geteuid():
        raise unsafe(where, "owned by another user", folder)
    if st.st_mode & (stat.S_IWGRP | stat.S_IWOTH):
        raise unsafe(where, "writable by %s" % ("others" if st.st_mode & stat.S_IWOTH else "its group"), folder)
    if not folder and st.st_nlink != 1:
        raise unsafe(where, "a hard-linked file", folder)
    return st


def open_home(what="the machine state (~/.factory)"):
    home = os.environ.get("HOME")
    if not home or not os.path.isabs(home):
        raise Unsafe("HOME is not set to a folder, so %s cannot be found" % what)
    try:
        return os.open(home, os.O_RDONLY | os.O_DIRECTORY | os.O_CLOEXEC)
    except OSError as e:
        raise Unsafe("cannot open HOME (%s)" % e.__class__.__name__)


CREATE_TRIES = 100     # lookups of a name another process is creating at the same moment, before "cannot create"


def open_at(parent, name, where, folder, create, write=False, exclusive=False):
    """Open name below the parent descriptor without following a link; None when missing and not created. A file is
    created only with O_EXCL; when it exists (and not exclusive) it is opened without O_CREAT. A lookup that finds
    the name missing while creating is tried again, CREATE_TRIES times in all. Both ways get the same no-follow open
    and the same checks."""
    base = os.O_NOFOLLOW | os.O_CLOEXEC | os.O_NONBLOCK
    if folder:
        flags = base | os.O_RDONLY | os.O_DIRECTORY
    else:
        flags = base | ((os.O_RDWR | os.O_APPEND) if write else os.O_RDONLY)
    for _ in range(CREATE_TRIES):
        try:
            if create and not folder:
                try:
                    fd = os.open(name, flags | os.O_CREAT | os.O_EXCL, 0o600, dir_fd=parent)
                    break
                except FileExistsError:
                    if exclusive:
                        raise
            fd = os.open(name, flags, dir_fd=parent)
            break
        except FileNotFoundError:
            if not create:
                return None
            if folder:
                try:
                    os.mkdir(name, 0o700, dir_fd=parent)
                except FileExistsError:
                    pass
            # Missing, or still being created by another process: look again.
        except FileExistsError:
            if exclusive:
                raise
            raise Unsafe("cannot open %s (FileExistsError)" % where)
        except OSError as e:
            if e.errno in (errno.ELOOP, errno.EMLINK, errno.ENOTDIR):
                # Refused either way; the lstat (by descriptor, no follow) only names the reason.
                try:
                    link = stat.S_ISLNK(os.stat(name, dir_fd=parent, follow_symlinks=False).st_mode)
                except OSError:
                    link = e.errno != errno.ENOTDIR
                raise unsafe(where, "a symbolic link" if link else "not a folder", folder)
            raise Unsafe("cannot open %s (%s)" % (where, e.__class__.__name__))
    else:
        raise Unsafe("cannot create %s" % where)
    try:
        check_fd(fd, where, folder)
    except BaseException:
        os.close(fd)
        raise
    return fd


def open_machine_file():
    """~/.factory/machine.yaml for reading, as a file descriptor the caller closes. HOME is trusted as your home and
    opened as it is (open_home); ~/.factory and the file are each opened below it without following a link and checked
    as above (yours, not writable by others), nothing created. None when HOME is not an absolute path to a folder, or
    when ~/.factory or the file is missing (the core defaults then apply). Unsafe when one of them breaks the rule."""
    home = os.environ.get("HOME") or ""
    if not os.path.isabs(home) or not os.path.isdir(home):
        return None
    fds = []
    try:
        fds.append(open_home("the machine settings (~/.factory/machine.yaml)"))
        fds.append(open_at(fds[-1], ".factory", "~/.factory", True, False))
        if fds[-1] is None:
            return None
        return open_at(fds[-1], "machine.yaml", "~/.factory/machine.yaml", False, False)
    finally:
        for f in fds:
            if f is not None:
                os.close(f)
