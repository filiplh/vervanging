# factory-progress.sh: the progress lines every factory command prints while it works (shell face). Sourced, never
# run: a script next to it does
#
#   if [ -f "$here/factory-progress.sh" ]; then . "$here/factory-progress.sh"; else progress_step() { :; }; progress_count() { :; }; fi
#
# and then calls progress_step "<what it is doing>" before a slow phase, and progress_count <i> <n> "<what>" inside a
# loop over pull requests, issues or files. The rule is factory-progress.py's (its Python face), in the same words:
#   - progress lines go to stderr only, never to stdout: stdout stays byte-identical whether progress is on or off;
#   - FACTORY_PROGRESS=1 turns progress on and FACTORY_PROGRESS=0 turns it off, whatever stderr is;
#   - unset (or any other value), progress is on only when stderr is a terminal, so agent logs, CI output, pipes and
#     files get none. This is decided once, when the file is sourced, from the script's own stderr;
#   - every line starts with "factory: " and carries a count in a loop: "factory: reading 9 worktrees (3/9)";
#   - at most about one line a second for a loop (its first and last item always show), or one line per phase.
# A progress line holds fixed words and numbers only. A failed write turns progress off; it never stops the script.
# The names below start with progress_ or FACTORY_PROGRESS_, so they meet nothing of the script's own. POSIX sh.

case ${FACTORY_PROGRESS-} in
  1) FACTORY_PROGRESS_ON=1 ;;
  0) FACTORY_PROGRESS_ON= ;;
  *) if [ -t 2 ]; then FACTORY_PROGRESS_ON=1; else FACTORY_PROGRESS_ON=; fi ;;
esac
FACTORY_PROGRESS_LAST=

progress_step() { # progress_step <text>: one line for a phase
  [ -n "$FACTORY_PROGRESS_ON" ] || return 0
  printf 'factory: %s\n' "$*" >&2 2> /dev/null || FACTORY_PROGRESS_ON=
  FACTORY_PROGRESS_LAST=$(date +%s 2> /dev/null) || FACTORY_PROGRESS_LAST=
  return 0
}

progress_count() { # progress_count <i> <n> <text>: one line for item i of n, at most one a second
  [ -n "$FACTORY_PROGRESS_ON" ] || return 0
  progress_now=$(date +%s 2> /dev/null) || progress_now=
  if [ "$1" -le 1 ] || [ "$1" -ge "$2" ] || [ -z "$FACTORY_PROGRESS_LAST" ] \
    || [ "$progress_now" != "$FACTORY_PROGRESS_LAST" ]; then
    printf 'factory: %s (%s/%s)\n' "$3" "$1" "$2" >&2 2> /dev/null || FACTORY_PROGRESS_ON=
    FACTORY_PROGRESS_LAST=$progress_now
  fi
  return 0
}
