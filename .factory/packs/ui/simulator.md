# Looking at a screen in a simulator

How the reviewer, and a builder gathering evidence for its PR, look at an app whose screens a simulator shows (an app
built with Xcode for a phone or a tablet) when the ui pack is on. It is the simulator's counterpart of
[browser.md](browser.md): the same evidence, from a throw-away simulator device instead of a browser. The reviewer
reads it from the PR's base branch, as it reads `browser.md`.

**The validator does not read this file.** A simulator writes to the machine's shared simulator data, outside any
worktree, and its build is a heavy run, so the validator has a `simulator` surface of its own, with narrower rules
than these (its own device folder, a build line checked before it runs, the machine's simulators compared before and
after): its file's Simulator assertions section. It uses this pack's `simulator-session.sh` helper too, but for a
`simulator` assertion only; a `ui` assertion on a simulator screen stays unchecked, as the validator's file says.

## What the overlay names

Read these lines from `AGENTS.md` › Stack, besides the colour modes line of `browser.md`:

| Line | Gives |
| --- | --- |
| `Simulator devices for ui:` | the devices to look on, `<device type> (<runtime>)` separated by `;`, worded as Xcode lists them (`xcrun simctl list devicetypes` and `runtimes`). The runtime is an entry's last group in brackets, so a device type may have brackets in its own name, in pairs; the runtime holds none |
| `Simulator build for ui:` | the command, run from the repo root, that builds the app for the simulator into a folder inside the worktree and prints the path of the built `.app` as its last line |

The Xcode version is the one in the repo's `.xcode-version`, when the project has it; `factory doctor` says whether
the machine has it and every runtime the devices line names.

- **No devices line:** never pick a device for the project. What needs a simulator is unchecked, and "Could not
  check" says the project names no simulator devices.
- **No build line:** you cannot build the app for a simulator the project's way. Unchecked, with that reason.
- **The machine lacks the Xcode or a runtime** (`factory doctor`'s `xcode` line, or the build's own error): what
  needs it is unchecked, and the missing piece goes under "Could not check" for the lead. Never install an Xcode, a
  runtime or a device type yourself.
- Every device on the line is checked, unless the checklist item names one.

## One run

A run is one call of the pack's helper, `simulator-session.sh`. **The reviewer runs its base-branch copy**, never the
PR head's, the same way it reads this file (the reviewer's step 1): a PR must not change the code it is reviewed
with. A builder, whose evidence is for its own head, runs the copy in its checkout. From the worktree root:

```sh
# reviewer: the base branch's helper, into your scratch folder (a builder uses .factory/packs/ui/simulator-session.sh)
git show origin/<base>:.factory/packs/ui/simulator-session.sh > <scratch>/simulator-session.sh
.factory/bin/factory lock heavy -- sh <scratch>/simulator-session.sh \
  --set <scratch>/simulators-<PR> --out <scratch>/screens --build '<the Simulator build line>' --name factory-pr<PR> \
  --appearance <light or dark> --language <code> --locale <locale> [--url <the app's link to the screen>] \
  [--text-size <category>]... [--env <KEY>=<VALUE>]... \
  -- '<device type> (<runtime>)' '<device type> (<runtime>)'
```

- `--text-size` takes a content size category as `xcrun simctl help ui` lists it: `extra-small`, `small`, `medium`,
  `large` (the default), `extra-large`, `extra-extra-large`, `extra-extra-extra-large`, then `accessibility-medium`
  (AX1), `accessibility-large`, `accessibility-extra-large`, `accessibility-extra-extra-large` and
  `accessibility-extra-extra-extra-large` (AX5). Anything else is refused (exit 2). Give it once per size: one session
  takes every size you name, on every device.
- `--env KEY=VALUE` passes a variable to the launched app (simctl hands it on from `SIMCTL_CHILD_KEY`). The key is
  letters, digits and `_`, not starting with a digit, each key once; anything else is refused (exit 2). Only the
  launch call gets it, never the build or another step. The helper's lines name the keys, and a step's error it
  quotes shows `[value of KEY]` in place of every value. Still, never pass a secret: the value sits in the helper's
  memory and the launch call's environment while it runs.
- Without these two options, the helper's calls, files and lines are exactly as they were before the options existed.

**What you, the caller, are responsible for** (the helper cannot check it): the machine's heavy lock (the
`factory lock heavy` above), because the build and a booted simulator load the machine like a heavy check; putting
`--set` in your own scratch folder; and a build line that keeps its build products inside the worktree (the
project's command passes its own derived-data folder there).

**What the helper enforces**, in this order:

1. **The places.** `--set` is an absolute path in a folder that exists; `--out` is inside the worktree or directly in
   that same folder, and never `--set` itself or a folder in it. Anything else is refused (exit 2) before anything is
   made.
2. **Its own device folder.** It registers its cleanup, then makes `--set` with one `mkdir` that fails when anything
   is already there: then it refuses (exit 2) and touches nothing, `--out` included. Only then is `--out` created
   when missing; it is kept, and receives the screenshots, `build.log` (the build's output) and `create-<n>.err` (a
   device creation's error). From then on any exit (success, a failed step, an interruption) shuts down and deletes
   every device it created, each recorded as soon as `simctl create` returned its id, and then removes `--set`, the
   folder it made, by its exact path. The cleanup ignores further interrupts from its first step, first stops the
   command an interrupt caught running (TERM, then KILL 2 seconds later) and waits for its end, and each of its own
   `simctl` calls is bounded like the others (below), so it ends within 2 + 2 × devices × (`--step-timeout` + 2)
   seconds. A device it cannot delete in that time is named (set path and id), the folder is kept, and it exits 3.
3. **The build**, with the project's build line from the worktree root, stopped after `--build-timeout` seconds
   (default 1800). The `.app` path, its last line of output, must be inside the worktree; where else the build writes
   is up to the build line. A build that fails while the machine has everything it needs is the head's fault: say so
   with the build log.
4. **One device per entry** in its own set (`xcrun simctl --set <set> create`, with the runtime's identifier from
   `simctl list runtimes`); every `simctl` call names that set, so the person's own devices and another agent's are
   never touched. Of several runtimes with the entry's name, it takes the first that supports the device type.
5. **Boots each device**, waiting at most `--boot-timeout` seconds (default 300), **sets the colour mode, installs the
   app, sets the text size, and opens the app** with the language and the `--env` variables, then opens `--url` when
   given. With `--text-size`, each launch ends a copy already running, and with several sizes, the size, the launch,
   the link and the screenshots repeat for each one, in the order given. `simctl` cannot tap: a screen that only taps
   reach is checked through the project's own UI tests, when they save screenshots, or else it is unchecked, "reached
   only by taps, which a simulator session cannot do" ([Reaching the changed screen](#reaching-the-changed-screen)).
   Every `simctl` call other than the boot wait (the runtime list, each create, boot, colour mode, install, text size,
   launch, link and screenshot, and the cleanup's shutdown and delete) is stopped after `--step-timeout` seconds
   (default 300), and the run then fails with the step named. A failed step's message quotes the step's error:
   simctl's informational lines (such as `Detected file type from extension: PNG`) are left out, every `--env` value
   is replaced by `[value of KEY]`, and at most 6 lines are kept, joined with ` | `.
6. **One screenshot per device** (per device and text size, with `--text-size`) into `--out`, and a line per
   screenshot: the screenshot path, the device type, the runtime, the mode, the language, the text size (with
   `--text-size`) and the variable names (with `--env`). A file taken at a text size carries it in its name
   (`<n>-<device>-text-<size>.png`). A device with several displays (a foldable, say) gives **one screenshot per
   display**: simctl refuses a screenshot without `--display` there and lists the displays, and the helper takes each
   one it lists. Each file is named after the device and the display (`<n>-<device>-display-<id>.png`, next to the
   one-display `<n>-<device>.png`), and its line names the display (`display <id>: <name>`). Look at each screenshot
   (read the image) before you report on it, every display's too. **Which displays are judged:** when the "then"
   names the display or displays it is about, only those; otherwise every display. Passed needs the "then" on every
   judged display, on every device, in both runs. A judged display that shows something else is failed. A judged
   display that drew nothing (a black or blank capture) is unchecked, "display <id> drew nothing", never passed. A
   black capture alone never takes a display out of the judging. A display can come out black (seen on a foldable's
   larger display, while its smaller one showed the screen), so a contract for such a device names the display it
   is about.

Run one session per colour mode or screen you need (the text sizes fit in one session); each one creates and deletes
its own devices. Exit 0: every device
gave a screenshot (every display, on a device with several). Exit 1: a step failed or timed out, named in the output. Exit 2: a usage error (a timeout is a
whole number of seconds from 1 to 999999), or `--set` already there, and nothing is left behind. Exit 3: a device was
left behind.

**Known limits.** A timeout, and the cleanup after an interrupt, stop the command in progress with TERM, then KILL
2 seconds later, and wait for its end. Each bounded command runs under a small Python runner inside the helper
(`python3 -I`), which signals it only through Python's `subprocess.Popen` and is the only process that reaps it, so a
signal reaches that command or nothing, never a process that took its id after it ended. When the helper itself is
killed, its runner notices that its parent is gone (before the command starts, or within a fraction of a second),
starts nothing or stops the command the same way, and ends; the devices it created are then left for the lead. A process that command started and left running on its own (a tool the build line
starts, a simulator service's helper) is not followed, so check for a stray build process after a timed-out run. A
SIGKILL sent to the runner itself cannot be noticed by it: the command it was running stays alive until it ends on its
own (it is reparented to launchd), with no timeout and no cleanup, so check for a stray command after such a kill too. What
the macOS simulator service itself writes when it boots a device (its logs and caches, outside `--set`) is not
measured.

## Reaching the changed screen

The helper opens the app at its first screen. A changed screen further in is reached one of two ways:

- **A link:** `--url <link>`, when the app opens that screen from a link (its URL scheme or a universal link).
- **A launch variable:** `--env <KEY>=<VALUE>`, when the app reads a variable at launch that opens that screen or
  loads the data it needs. The app reads it only in a debug build, so it never ships. Adding such a read is app
  code: do it when your ticket's owned paths cover it, and name the key in your evidence.

The helper takes no launch arguments: an app reads a variable as easily as an argument, and one way in is enough.
A screen that neither reaches stays unchecked, "reached only by taps, which a simulator session cannot do", unless
the project's UI tests save screenshots of it. A ticket that changes such a screen asks for a route to it: a link or
a debug launch variable, in that ticket's owned paths, or a follow-up ticket for it.

## The standard capture set

For every screen a change adds or changes, capture these. Each capture is one screenshot and one line of evidence.

1. **Each device** the project names, which covers the target size and the smallest device; every display of each.
2. **Each colour mode** the project names (one session each).
3. **The text-size ladder:** `large` (the default), `extra-extra-extra-large`, `accessibility-medium` (AX1) and
   `accessibility-extra-extra-extra-large` (AX5), stopping at the largest size the project's rules support.
4. **Data at the app's length limits:** the longest name, the largest number and the longest translation the app
   allows, in each user-facing language. Load it the way the app allows (a launch variable that loads test data, or
   data you enter as a user would). A limit you could not load is unchecked, with why.

A capture you could not take is listed, with its reason, under "Could not check" (or as a `ui unchecked:` line when
the ui checklist asks for it). On a pull request, the set goes on the PR as its screens record: one comment of its own
for the head, as the core's `reference/merge-gate.md` › Rendered evidence says (`.factory/reference/merge-gate.md` in a
project).

## Evidence

Every result from a simulator names the device type, the runtime, the colour mode, the language, the text size (the
device's default without `--text-size`), the launch variable names (if any) and the screenshot path, with what you saw
on it. A simulator screenshot shows what the simulator drew; it is not proof of how the real device shows it (touch,
performance, a notch or a hinge the simulator draws differently): that stays a claim with the rules file's marker
until a person has seen it on the device. A run that could not create, boot or delete its devices says so, with the
output, under "Could not check"; a device left behind (exit 3) is named there too, by its set path and id, so the lead
can remove it.
