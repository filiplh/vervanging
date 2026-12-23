# The ui hunter area

The hunter area the ui pack adds to factory-hunt when `factory.yaml` › `packs` lists `ui`. It follows the overlay
format of factory-hunt's `references/areas.md` (`.claude/skills/factory-hunt/references/areas.md` in a project) and
is read exactly like a section of `.factory/hunters.md`. A section `## ui` in `.factory/hunters.md` replaces it: the
project's own scope wins.

## ui

- **Kind:** bug
- **Scope:** every screen the app shows, attacked through the screen: the target viewport and the narrowest
  supported width, every colour mode the project supports, one-handed use, and the user-facing copy in each language
  `AGENTS.md` › Language lists, checked against the glossary and `.factory/voice.md`. Open screens as
  [browser.md](browser.md) says; for an app whose screens a simulator shows (`AGENTS.md` › Stack names
  `Simulator devices for ui:`), open those screens as [simulator.md](simulator.md) says, on every device that line
  names.
- **Not in this area:** a wrong result, a lost save or a broken rule behind a screen → the area of the role that owns
  that code (or the domain area that covers it); speed and load → not hunted unless an area names it. A layout,
  contrast, focus, label or copy fault found by another area's hunter → this area.
- **Try:** first the main screens at the target viewport in the main language; then each screen in each colour mode
  and at the narrowest width; long and short text in every field and every user-facing language; the largest text
  size and 200 % zoom the browser tool allows; rotating the viewport; each control with the keyboard and through the
  accessibility tree; the main action of each screen with the hand the device is held in. On a simulator: each
  screen the app opens on or a link (`--url`) reaches, on every named device, in each colour mode and user-facing
  language (`--appearance`, `--language`, `--locale`), the smallest and the largest device side by side. Each
  finding is checked against the items of [review-checklist.md](review-checklist.md), which name the measures.
- **Tools:** the browser tool `AGENTS.md` › Stack names, and the app started with `commands.serve`. No browser tool:
  the browser screens cannot be hunted; the lead skips them and says why. For simulator screens: the ui pack's
  `simulator-session.sh` under the machine's heavy lock, as [simulator.md](simulator.md) says, with the devices and
  the build `AGENTS.md` › Stack names. No devices line, no build line, or a missing Xcode or runtime: the simulator
  screens cannot be hunted, and the lead says why. A simulator cannot tap, so a screen only taps reach is hunted
  through the project's own UI tests when they save screenshots, or else skipped with that reason. A finding that
  only the real device would show (touch, a notch, speed) is filed with the rules file's marker.
- **Depth:**
  1. **Main screens.** Every main path's screens at the target viewport, in the main colour mode and language;
     on a simulator, on the first device the devices line names.
  2. **Every screen and state.** Every screen in each of its states (empty, one, many, error, loading, offline), in
     every colour mode, at the target viewport and the narrowest width; on a simulator, on every named device.
  3. **Odd conditions.** Every user-facing language, the longest text, the largest text size and zoom, rotation,
     keyboard only, the accessibility tree only.
  4. **One-handed journeys.** Long realistic sessions at the target viewport, held in one hand.
- **Priority examples:** **P1**: a main action that cannot be reached or read at a supported width or mode. **P2**:
  a control with no name, text cut off, a missing translation. **P3**: a decorative element wrong in one mode.
  Where a thumb cannot reach, or what a user would tap by mistake, is judged: file it with the rules file's marker,
  for the owner to confirm.
