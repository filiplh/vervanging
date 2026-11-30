"""factory-progress.py: the progress lines every factory command prints while it works (Python face).

The Python tools load this file with importlib, as they load factory-doctor.py, and stay silent when it is missing or
broken; the shell scripts source factory-progress.sh, its shell face, which keeps the same rule in the same
words. One rule, two faces: change both together, and factory.test.sh checks both.

The rule:
  - progress lines go to stderr only, never to stdout: stdout (a report, --json, --quiet) stays byte-identical whether
    progress is on or off;
  - FACTORY_PROGRESS=1 turns progress on and FACTORY_PROGRESS=0 turns it off, whatever stderr is;
  - unset (or any other value), progress is on only when stderr is a terminal, so agent logs, CI output, pipes and
    files get none;
  - every line starts with "factory: ", says what the command is doing, and carries a count when it loops over pull
    requests, issues or files: "factory: reading 72 pull requests (12/72)";
  - at most about one line a second for a loop (its first and last item always show), or one line per phase.

A progress line holds fixed words and numbers only, never a title, a body or another tool's output, so it needs no
redaction. A write that fails (a closed stderr) turns progress off for the rest of the run; it never stops a command.
Standard library only.
"""

import os
import re
import sys
import time

PREFIX = "factory: "
INTERVAL = 1.0      # seconds: a loop prints at most one line this often (its first and last item always show)
_CONTROL = re.compile(r"[\x00-\x1f\x7f-\x9f]")


def wanted(env=None, stream=None):
    """True when progress lines are to be printed: FACTORY_PROGRESS=1 on, =0 off, else on only when `stream` (stderr
    by default) is a terminal."""
    value = (os.environ if env is None else env).get("FACTORY_PROGRESS")
    if value == "1":
        return True
    if value == "0":
        return False
    stream = sys.stderr if stream is None else stream
    try:
        return bool(stream.isatty())
    except (AttributeError, OSError, ValueError):
        return False


class Progress:
    """step(text): one line for a phase. count(text, i, n): one line for item i of n, at most one a second."""

    def __init__(self, env=None, stream=None, clock=time.monotonic):
        self.stream = sys.stderr if stream is None else stream
        self.on = wanted(env, self.stream)
        self.clock = clock
        self.last = None

    def _write(self, text):
        try:
            self.stream.write(PREFIX + _CONTROL.sub(" ", str(text)) + "\n")
            self.stream.flush()
        except (OSError, ValueError):
            self.on = False
        self.last = self.clock()

    def step(self, text):
        if self.on:
            self._write(text)

    def count(self, text, i, n):
        if not self.on:
            return
        if i <= 1 or i >= n or self.last is None or self.clock() - self.last >= INTERVAL:
            self._write("%s (%d/%d)" % (text, i, n))


if __name__ == "__main__":
    # `python3 factory-progress.py wanted` exits 0 when progress is on for this stderr, 1 when not (for tests).
    sys.exit(0 if sys.argv[1:] == ["wanted"] and wanted() else 1)
