#!/bin/sh
# simulator-session.sh: one simulator run for screen evidence, as the ui pack's simulator.md describes it. It builds
# the app with the project's own command, creates throw-away devices in a device set of its own, boots each one,
# installs and opens the app, takes one screenshot per device (one per display on a device with several), and deletes
# every device and the set again on every exit: success, a failed step, or an interruption.
#
#   sh <this script> --set <new folder> --out <folder> --build '<command>' --name <prefix>
#     [--appearance light|dark] [--language <code> --locale <locale>] [--url <app link>]
#     [--build-timeout <seconds>] [--boot-timeout <seconds>] [--step-timeout <seconds>] [--] '<device type> (<runtime>)'...
#
# What the script itself enforces:
# --set     an absolute path in an existing folder (your scratch folder). The script creates it with one mkdir, which
#           fails when anything is already there, and refuses then (exit 2) before it creates --out. It deletes the
#           devices it created in it, and then the folder, only when it made the folder itself and every device in it
#           was deleted.
# --out     a folder inside the current folder (the worktree), or directly in the same folder as --set, never --set
#           itself or a folder in it. It is created once --set is made, when missing, and kept: it receives the
#           screenshots, build.log (the build's output) and create-<n>.err (the error of a device creation).
# --build   the project's `Simulator build for ui:` command, run from the current folder; its last line of output is
#           the path of the built .app, which must be inside the current folder. Where else the build writes (a
#           derived-data or module cache) is up to that command; the script does not check it.
# --name    a prefix for the device names, such as factory-pr12.
# --build-timeout, --boot-timeout, --step-timeout: the build, each device's boot wait and every other simctl call
#           (the cleanup's shutdown and delete included) are stopped after this many seconds (defaults 1800, 300 and
#           300; whole seconds from 1 to 999999); the run then fails and cleans up. A stopped command gets TERM, and
#           KILL 2 seconds later. A command still running when the script is interrupted is stopped the same way,
#           and waited for, so the cleanup ends within 2 + 2 × devices × (--step-timeout + 2) seconds. Each bounded
#           command runs under a small Python runner (python3 -I, in this file), which alone signals it.
# Devices are the entries of the project's `Simulator devices for ui:` line, one argument each.
#
# What it leaves to the caller: the machine's heavy lock (`.factory/bin/factory lock heavy -- sh <this script> ...`)
# and where the scratch folder is. It installs nothing, and every simctl call names its own set, so it never touches
# a device outside it. Exit codes: 0 every device gave a screenshot; 1 a step failed or timed out (the output names
# it); 2 a usage error, or --set exists, and nothing was created; 3 cleanup left a device behind (named, with its set
# and udid, for the lead).
set -u

prog=simulator-session
say() { printf '%s: %s\n' "$prog" "$*"; }
usage() { say "$*" >&2; exit 2; }

SET='' OUT='' BUILD='' NAME='' APPEARANCE='' LANGUAGE='' LOCALE='' URL='' BUILD_TIMEOUT=1800 BOOT_TIMEOUT=300 STEP_TIMEOUT=300
while [ $# -gt 0 ]; do
  case $1 in
    --set | --out | --build | --name | --appearance | --language | --locale | --url | --build-timeout | --boot-timeout | --step-timeout)
      [ $# -ge 2 ] || usage "$1 needs a value"
      case $1 in
        --set) SET=$2 ;; --out) OUT=$2 ;; --build) BUILD=$2 ;; --name) NAME=$2 ;;
        --appearance) APPEARANCE=$2 ;; --language) LANGUAGE=$2 ;; --locale) LOCALE=$2 ;; --url) URL=$2 ;;
        --build-timeout) BUILD_TIMEOUT=$2 ;; --boot-timeout) BOOT_TIMEOUT=$2 ;; --step-timeout) STEP_TIMEOUT=$2 ;;
      esac
      shift 2 ;;
    --) shift; break ;;
    -*) usage "unknown option $1" ;;
    *) break ;;
  esac
done
[ -n "$SET" ] && [ -n "$OUT" ] && [ -n "$BUILD" ] && [ -n "$NAME" ] || usage "--set, --out, --build and --name are required"
[ $# -gt 0 ] || usage "name at least one device: '<device type> (<runtime>)'"
case $APPEARANCE in '' | light | dark) ;; *) usage "--appearance is light or dark" ;; esac
case $NAME in *[!A-Za-z0-9._-]* | '') usage "--name takes letters, digits, . _ -" ;; esac
# At most six digits and no leading zero: a larger number overflows the shell's integer test, which would end the
# wait at once and report a timeout that never happened.
for t in "$BUILD_TIMEOUT" "$BOOT_TIMEOUT" "$STEP_TIMEOUT"; do
  case $t in '' | *[!0-9]* | 0* | ???????*) usage "a timeout is a whole number of seconds from 1 to 999999, not: $t" ;; esac
done
case $SET in /*) ;; *) usage "--set must be an absolute path" ;; esac
case $SET in */) usage "--set must not end with /" ;; esac
for d in "$@"; do
  case $d in *' ('*')') ;; *) usage "a device is '<device type> (<runtime>)', not: $d" ;; esac
done

# Where --set and --out may be: --set in an existing folder, --out in the worktree or in that same folder.
here=$(pwd -P)
set_parent=$(cd "$(dirname "$SET")" 2> /dev/null && pwd -P) || usage "the folder that should hold --set does not exist: $(dirname "$SET")"
case $OUT in /*) ;; *) OUT=$here/$OUT ;; esac
case $OUT in */) OUT=${OUT%/} ;; esac
if [ -d "$OUT" ]; then
  out_real=$(cd "$OUT" && pwd -P) || usage "cannot read --out $OUT"
else
  out_parent=$(cd "$(dirname "$OUT")" 2> /dev/null && pwd -P) || usage "the folder that should hold --out does not exist: $OUT"
  out_real=$out_parent/$(basename "$OUT")
fi
case $out_real/ in
  "$here"/*) ;;
  *) [ "$(dirname "$out_real")" = "$set_parent" ] || usage "--out must be inside the worktree ($here) or directly in the folder of --set ($set_parent)" ;;
esac
# --out is kept and --set is deleted, so --out is never --set or a folder in it.
case $out_real/ in "$set_parent/$(basename "$SET")"/*) usage "--out must not be --set or a folder in it" ;; esac

# --- cleanup, registered before anything is created --------------------------------------------------------------
UDIDS=''          # every device created, recorded as soon as simctl returns its udid
SET_MADE=0        # 1 only once this run's own mkdir made --set
CHILD=''          # the runner of the bounded command in progress (see bounded below)
CLEANED=0
cleanup() {
  # A second signal must not cut the cleanup short: first of all, INT, TERM and HUP are ignored (by the commands it
  # starts too), until the script exits. Only then is the cleanup marked as started, so no signal can arrive between
  # the two and find it marked but not running.
  trap '' INT TERM HUP
  [ "$CLEANED" = 0 ] || return 0
  CLEANED=1
  # A bounded command still running (the script was interrupted while it waited): ask its runner to stop it (TERM,
  # then KILL 2 seconds later) and wait for the runner's end, so nothing of this run outlives it, even a command that
  # ignores TERM. The script itself sends no signal.
  if [ -n "$CHILD" ]; then
    printf 'stop\n' >&3 2> /dev/null
    wait "$CHILD" 2> /dev/null
    CHILD=''
  fi
  left=''
  for u in $UDIDS; do
    # Bounded like every simctl step; the commands ignore TERM from here on, so a hung one ends with the KILL.
    bounded "$STEP_TIMEOUT" /dev/null /dev/null xcrun simctl --set "$SET" shutdown "$u" || true   # a device that never booted refuses; fine
    if ! bounded "$STEP_TIMEOUT" /dev/null /dev/null xcrun simctl --set "$SET" delete "$u"; then left="$left $u"; fi
  done
  if [ -n "$left" ]; then
    say "LEFT BEHIND in the device set $SET:$left (delete them with: xcrun simctl --set '$SET' delete <udid>)" >&2
    return 3
  fi
  if [ "$SET_MADE" = 1 ] && [ -d "$SET" ]; then rm -rf "$SET"; fi
  return 0
}
finish() { # finish <exit code>: cleanup, then exit with the worse of the two
  _f_rc=$1
  cleanup; _c_rc=$?
  trap - EXIT
  [ "$_c_rc" = 0 ] || _f_rc=$_c_rc
  exit "$_f_rc"
}
trap 'finish $?' EXIT
trap 'say "interrupted" >&2; finish 1' INT TERM HUP

# One mkdir, without -p: it fails when anything (a folder, a file, a link) is already at --set, so the folder the
# cleanup removes is always the one this run made. It comes before --out, so a refusal here creates nothing.
if mkdir "$SET" 2> /dev/null; then SET_MADE=1
else usage "--set $SET exists already or cannot be created; give a new folder, so nothing of someone else's is ever deleted"; fi
mkdir -p "$OUT" || usage "cannot create --out $OUT"
fail() { say "$*" >&2; exit 1; }

# --- bounded commands --------------------------------------------------------------------------------------------------
# A shell cannot keep hold of a process's identity across a wait (it may reap the process on its own, and its id can
# then belong to someone else), so the shell never signals a bounded command. Each one runs under the small Python
# runner below (python3 -I), which starts it with subprocess.Popen and signals it only through Popen's own methods:
# Popen polls before each signal and the runner is the only one that reaps the command, so a signal reaches the
# command or nothing. The runner's own stops: after <seconds>; when the script asks through the control pipe (a
# FIFO in --set: a line, or the end of the pipe); when the script is gone (the runner's parent is no longer the
# script's process id, checked before the command starts and on every tick of its wait, so a script that died before
# the runner even opened the pipe is noticed too); or on TERM or HUP to the runner. Each stop is TERM, a wait of at
# most 2 seconds, then KILL and a wait for the end. Its exit status is the command's (128 + the signal when a signal
# ended it); when the script is gone before the command starts, it starts nothing and exits 143. The runner holds no
# single quote: it is one shell string.
# Usage: python3 -I -c "$BOUNDED_PY" <seconds> <stdout file> <stderr file> <timed-out file> <control FIFO> <script pid>
#   -- <command>...
BOUNDED_PY='
import os, select, signal, subprocess, sys, time

secs, out, err, marker, ctl, parent = sys.argv[1:7]
cmd = sys.argv[8:]
parent = int(parent)
if os.getppid() != parent:
    sys.exit(143)
asked = []
for s in (signal.SIGTERM, signal.SIGHUP, signal.SIGINT):
    if signal.getsignal(s) is not signal.SIG_IGN:
        signal.signal(s, lambda signum, frame: asked.append(signum))
fo = open(out, "wb")
fe = fo if err == out else open(err, "wb")
ctl_fd = os.open(ctl, os.O_RDONLY | os.O_NONBLOCK)
try:
    child = subprocess.Popen(cmd, stdin=subprocess.DEVNULL, stdout=fo, stderr=fe)
except OSError as e:
    fe.write(("%s: %s\n" % (cmd[0], e.strerror)).encode()); fe.flush()
    sys.exit(127)


def stop():
    child.terminate()
    try:
        child.wait(2)
    except subprocess.TimeoutExpired:
        child.kill()
        child.wait()


deadline = time.monotonic() + int(secs)
while child.poll() is None:
    if asked or os.getppid() != parent:
        stop()
        break
    left = deadline - time.monotonic()
    if left <= 0:
        open(marker, "w").close()
        stop()
        break
    ready = select.select([ctl_fd], [], [], min(left, 0.2))[0]
    if ready:
        try:
            os.read(ctl_fd, 64)
        except BlockingIOError:
            continue
        stop()
        break
rc = child.returncode
sys.exit(128 - rc if rc < 0 else rc)
'
# bounded <seconds> <stdout file> <stderr file> <command>...: runs the command under the runner, in the background,
# its input from /dev/null, its output into the files (one file when both name the same), stops it with TERM after
# <seconds> and with KILL 2 seconds later, and returns its status (the file $SET/.timed-out says it was stopped). A
# signal to the script interrupts the wait at once; the cleanup then asks the runner to stop the command the same way
# and waits for the runner's end. Children the command leaves running are not followed. The redirection is on the
# command only, so the script's own messages still reach its output.
bounded() {
  _b_t=$1; _b_out=$2; _b_err=$3; shift 3
  rm -f "$SET/.timed-out" "$SET/.control"
  # A new control pipe for each command, so a stop request never reaches the next one. The script holds it open for
  # reading and writing (the open does not block, and the runner sees its end only when the script is gone).
  if ! { mkfifo "$SET/.control" && exec 3<> "$SET/.control"; }; then
    say "cannot make the control pipe $SET/.control" >&2; return 126
  fi
  python3 -I -c "$BOUNDED_PY" "$_b_t" "$_b_out" "$_b_err" "$SET/.timed-out" "$SET/.control" "$$" -- "$@" < /dev/null 3>&- &
  CHILD=$!
  _b_rc=0
  wait "$CHILD" || _b_rc=$?
  CHILD=''
  return "$_b_rc"
}
timed_out() { [ -e "$SET/.timed-out" ]; }
# step_err <file>: a failed step's output for a message, on one line. simctl often starts with a line that only
# informs ("Detected file type from extension: PNG"), and its error comes after it, so the first line alone is not
# enough. The known informational lines are left out (all of the output is kept when nothing else is left), empty
# lines too, and the rest is joined with " | ": at most 6 lines of at most 300 characters each, then the number of
# lines left out, so the message stays readable.
step_err() {
  awk '
    { sub(/\r$/, ""); sub(/^[ \t]+/, ""); sub(/[ \t]+$/, "") }
    $0 == "" { next }
    { all[++na] = $0 }
    /^Detected file type from extension: / || /^Wrote screenshot to: / { next }
    { kept[++nk] = $0 }
    END {
      if (nk == 0) { for (i = 1; i <= na; i++) kept[i] = all[i]; nk = na }
      if (nk == 0) { print "no output"; exit }
      out = ""
      for (i = 1; i <= nk && i <= 6; i++) {
        l = kept[i]; if (length(l) > 300) l = substr(l, 1, 300) "..."
        out = out (i > 1 ? " | " : "") l
      }
      if (nk > 6) out = out " | (" (nk - 6) " more lines)"
      print out
    }' "$1" 2> /dev/null || echo "its output cannot be read"
}
# sim <what failed> <simctl arguments>...: one simctl call on the set, bounded by --step-timeout; a failure or a
# timeout ends the run (exit 1) with <what failed> and the call's error (step_err).
sim() {
  _s_what=$1; shift
  bounded "$STEP_TIMEOUT" "$SET/.step.out" "$SET/.step.out" xcrun simctl --set "$SET" "$@" && return 0
  timed_out && fail "$_s_what: simctl $1 did not finish within $STEP_TIMEOUT s"
  fail "$_s_what: $(step_err "$SET/.step.out")"
}
# displays <file>: when a screenshot was refused because the device has several displays, prints one line per display
# that simctl offered, "<id><TAB><name>", in its order, and returns 0; otherwise prints nothing and returns 1. Only
# simctl's own refusal is read, as recorded from it:
#   Cannot choose between 2 displays. Specify one with --display:
#       --display=3  LCD-1 (primary-1) 2007x2853
#       --display=1  LCD (primary) 1398x2034
# Exactly one such header, and one block of --display lines right after it: their count must match the header's,
# with at least two, each id a number (no two alike) and each name non-empty. A --display line before the header or
# after the block, or a second header, makes it no list; so does anything else. `simctl io <udid> enumerate` is not used: it lists
# more screens than the device has (a TV output, a CarPlay screen, a resizable one), and their screenshots time out.
displays() {
  awk '
    BEGIN { want = -1; got = 0; bad = 0; ended = 0 }
    /Cannot choose between/ {
      if (want >= 0 || $0 !~ /^Cannot choose between [0-9]+ displays\. Specify one with --display:$/) bad = 1
      else want = $4 + 0
      next
    }
    want < 0 { if (/--display=/) bad = 1; next }
    !ended && /^[ \t]+--display=[0-9]+[ \t]+[^ \t]/ {
      l = $0; sub(/^[ \t]+--display=/, "", l)
      id = l; sub(/[ \t].*$/, "", id)
      name = l; sub(/^[0-9]+[ \t]+/, "", name); sub(/[ \t]+$/, "", name); gsub(/[^A-Za-z0-9 ()._-]/, "", name)
      if (id !~ /^[1-9][0-9]*$/ || length(id) > 6 || name == "" || seen[id]++) bad = 1
      ids[++got] = id; names[got] = name; next
    }
    /--display=/ { bad = 1 }
    { ended = 1 }
    END {
      if (want < 2 || bad || got != want) exit 1
      for (i = 1; i <= got; i++) printf "%s\t%s\n", ids[i], names[i]
    }' "$1" 2> /dev/null
}

# --- build ------------------------------------------------------------------------------------------------------------
say "build: $BUILD"
if ! bounded "$BUILD_TIMEOUT" "$OUT/build.log" "$OUT/build.log" sh -c "$BUILD"; then
  timed_out && fail "the build did not finish within $BUILD_TIMEOUT s; its output is in $OUT/build.log"
  fail "the build failed; its output is in $OUT/build.log"
fi
APP=$(awk 'NF { l = $0 } END { print l }' "$OUT/build.log")
[ -d "$APP" ] || fail "the build's last line is not a folder: $APP"
case $APP in *.app | *.app/) ;; *) fail "the build's last line is not an .app: $APP" ;; esac
app_real=$(cd "$APP" && pwd -P) || fail "cannot read $APP"
case $app_real/ in "$here"/*) ;; *) fail "the built app $app_real is outside the worktree $here" ;; esac
BUNDLE=$(plutil -extract CFBundleIdentifier raw "$app_real/Info.plist" 2> /dev/null) || fail "no CFBundleIdentifier in $app_real/Info.plist"
[ -n "$BUNDLE" ] || fail "an empty CFBundleIdentifier in $app_real/Info.plist"

# --- runtimes ---------------------------------------------------------------------------------------------------------
bounded "$STEP_TIMEOUT" "$SET/.runtimes" /dev/null xcrun simctl --set "$SET" list runtimes --json \
  || fail "cannot list the simulator runtimes (xcrun simctl)"
# The device types: read only when the runtime list says which device types each runtime supports, so a failure here
# is named by runtime_id when it matters.
bounded "$STEP_TIMEOUT" "$SET/.devicetypes" /dev/null xcrun simctl --set "$SET" list devicetypes --json \
  || : > "$SET/.devicetypes"
# runtime_id <runtime> <device type>: prints "<runtime identifier><TAB><device type for simctl create>" and returns 0,
# or prints why not and returns 1. Apple ships device-specific runtimes under the same name as the general one ("iOS
# 27.2" twice), so a name alone is not enough: among the available runtimes with that name (or "<platform>
# <version>"), the first whose supportedDeviceTypes holds the device type, matched by identifier (the device type is
# the identifier itself, or the name it has in `simctl list devicetypes`); simctl create then gets that identifier.
# When none does, a runtime of that name whose support cannot be read is named, never guessed. Only when no runtime of
# that name has supportedDeviceTypes at all (an older simctl) is the first one taken, with the device type as written.
# A list or device type that cannot be read is a refusal. factory-doctor's pick_runtime is the same rule with the same
# messages; the factory-doctor tests run one fixture matrix through both and compare.
runtime_id() {
  python3 -I -c '
import json, sys
runtimes_file, types_file, rt, dev = sys.argv[1:5]
def no(why):
    print(why); sys.exit(1)
try:
    runtimes = json.load(open(runtimes_file))["runtimes"]
except (OSError, ValueError, KeyError, TypeError):
    runtimes = None
if not isinstance(runtimes, list):
    no("cannot read the simulator runtimes (xcrun simctl list runtimes)")
hits = [r for r in runtimes if isinstance(r, dict) and r.get("isAvailable") is True
        and rt in (r.get("name"), "%s %s" % (r.get("platform", ""), r.get("version", "")))]
if not hits:
    no("the simulator runtime %s is not installed (needed for %s)" % (rt, dev))
if not any("supportedDeviceTypes" in r for r in hits):
    rid = hits[0].get("identifier")
    if not isinstance(rid, str) or not rid:
        no("the simulator runtime %s has no identifier" % rt)
    print("%s\t%s" % (rid, dev)); sys.exit(0)
try:
    types = json.load(open(types_file))["devicetypes"]
except (OSError, ValueError, KeyError, TypeError):
    types = None
if not isinstance(types, list) or not types or not all(
        isinstance(t, dict) and isinstance(t.get("identifier"), str) and isinstance(t.get("name"), str) for t in types):
    no("cannot read the simulator device types (xcrun simctl list devicetypes), needed for %s" % dev)
ids = sorted({t["identifier"] for t in types if dev in (t["identifier"], t["name"])})
if not ids:
    no("the device type %s is not on this machine (xcrun simctl list devicetypes)" % dev)
if len(ids) > 1:
    no("the device type %s names more than one device type: %s" % (dev, ", ".join(ids)))
unread = []
for r in hits:
    supported, rid = r.get("supportedDeviceTypes"), r.get("identifier")
    if not (isinstance(rid, str) and rid and isinstance(supported, list)
            and all(isinstance(t, dict) and isinstance(t.get("identifier"), str) for t in supported)):
        unread.append(rid if isinstance(rid, str) and rid else "no identifier")
        continue
    if ids[0] in {t["identifier"] for t in supported}:
        print("%s\t%s" % (rid, ids[0])); sys.exit(0)
if unread:
    no("cannot read which device types the simulator runtime %s (%s) supports, and no other runtime of that name "
       "supports %s" % (rt, ", ".join(unread), dev))
no("no installed %s supports %s" % (rt, dev))
' "$SET/.runtimes" "$SET/.devicetypes" "$1" "$2" 2> /dev/null || return 1
}

# --- one device per entry ---------------------------------------------------------------------------------------------
n=0
for entry in "$@"; do
  n=$((n + 1))
  dtype=${entry% (*}
  rt=${entry##* (}; rt=${rt%)}
  picked=$(runtime_id "$rt" "$dtype") || fail "${picked:-cannot pick the simulator runtime $rt for $dtype}"
  tab=$(printf '\t')
  case $picked in *"$tab"*) ;; *) fail "cannot pick the simulator runtime $rt for $dtype" ;; esac
  rid=${picked%%"$tab"*}; dtarg=${picked#*"$tab"}
  if ! bounded "$STEP_TIMEOUT" "$SET/.udid" "$OUT/create-$n.err" xcrun simctl --set "$SET" create "$NAME-$n" "$dtarg" "$rid"; then
    timed_out && fail "could not create $dtype on $rt: simctl create did not finish within $STEP_TIMEOUT s"
    fail "could not create $dtype on $rt: $(step_err "$OUT/create-$n.err")"
  fi
  udid=$(tr -d '[:space:]' < "$SET/.udid")
  case $udid in '' | *[!A-Fa-f0-9-]*) fail "simctl create gave no device id for $dtype ($udid)" ;; esac
  UDIDS="$UDIDS $udid"
  sim "could not boot $dtype ($udid)" boot "$udid"
  if ! bounded "$BOOT_TIMEOUT" /dev/null /dev/null xcrun simctl --set "$SET" bootstatus "$udid" -b; then
    timed_out && fail "$dtype ($udid) did not finish booting within $BOOT_TIMEOUT s"
    fail "$dtype ($udid) did not finish booting"
  fi
  if [ -n "$APPEARANCE" ]; then
    sim "could not set $APPEARANCE mode on $dtype" ui "$udid" appearance "$APPEARANCE"
  fi
  sim "could not install the app on $dtype" install "$udid" "$app_real"
  if [ -n "$LANGUAGE" ]; then
    sim "could not launch the app on $dtype" launch "$udid" "$BUNDLE" -AppleLanguages "($LANGUAGE)" ${LOCALE:+-AppleLocale "$LOCALE"}
  else
    sim "could not launch the app on $dtype" launch "$udid" "$BUNDLE"
  fi
  if [ -n "$URL" ]; then
    sim "could not open $URL on $dtype" openurl "$udid" "$URL"
  fi
  sleep "${SIMULATOR_SESSION_SETTLE:-3}"
  base="$OUT/$n-$(printf '%s' "$dtype" | tr -c 'A-Za-z0-9' '-')"
  about="device $dtype | runtime $rt | mode ${APPEARANCE:-as the app opens} | language ${LANGUAGE:-the default of the app}"
  # A device with one display: one screenshot, as simctl takes it by default. A device with several: simctl refuses
  # and lists them, and then each display gets its own screenshot, file and line.
  if bounded "$STEP_TIMEOUT" "$SET/.step.out" "$SET/.step.out" xcrun simctl --set "$SET" io "$udid" screenshot "$base.png"; then
    [ -s "$base.png" ] || fail "the screenshot on $dtype is empty"
    say "screenshot: $base.png | $about"
    continue
  fi
  timed_out && fail "could not take a screenshot on $dtype: simctl io did not finish within $STEP_TIMEOUT s"
  list=$(displays "$SET/.step.out") || fail "could not take a screenshot on $dtype: $(step_err "$SET/.step.out")"
  printf '%s\n' "$list" > "$SET/.displays"
  while IFS="$tab" read -r did dname; do
    shot="$base-display-$did.png"
    sim "could not take a screenshot of display $did ($dname) on $dtype" io "$udid" screenshot --display="$did" "$shot"
    [ -s "$shot" ] || fail "the screenshot of display $did ($dname) on $dtype is empty"
    say "screenshot: $shot | display $did: $dname | $about"
  done < "$SET/.displays"
done
say "done: $n device(s); every device and the set are deleted on exit"
exit 0
