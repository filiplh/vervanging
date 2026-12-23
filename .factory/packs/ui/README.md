# The ui pack

An optional pack for projects with screens. It gives the agents three things the core leaves out: a way to look at a
screen at the project's own viewport, a UI checklist for reviewers, and a hunter area that walks every screen. It is
no design system: it checks what a person using the app on the target device would notice.

## Turning it on

1. Add `ui` to `packs` in `factory.yaml` (`packs: [ui]`).
2. Re-run factory-init (or let the next factory-update do it). The install copies this folder, without `skills/`, to
   `.factory/packs/ui/` and locks every file like a core file, so factory-update keeps them in sync, replaces them
   with each new core and removes them when `ui` leaves `packs`. A project never edits them; what is specific to it
   goes in the overlay lines below.
3. Name the browser tool and the viewport in `AGENTS.md` › Stack, one line each, worded exactly so (the agents read
   them there):

   ```markdown
   - Browser tool for ui assertions: <the tool, as agents call it>
   - Target viewport for ui: <a name>, <width>x<height>
   - Narrowest supported width for ui: <width>
   - Colour modes for ui: <light | dark | light and dark>
   ```

   The first line is the one factory-init's browser tool question writes. A rules change is a normal PR with the
   rules file's human gate.
4. For an app whose screens a simulator shows (an app built with Xcode), name its devices and its simulator build
   there too, worded exactly so:

   ```markdown
   - Simulator devices for ui: <device type> (<runtime>); <device type> (<runtime>)
   - Simulator build for ui: <command that builds the app for the simulator inside the worktree and prints the .app path last>
   ```

   The device types and runtimes are worded as `xcrun simctl list devicetypes` and `xcrun simctl list runtimes` show
   them. Pin the Xcode version in the repo's `.xcode-version`; `factory doctor` checks that the machine has it and
   every runtime the devices line names.

Without the pack, nothing here is read, and the agents behave as the core says.

## What reads what

| Agent | Reads | When |
| --- | --- | --- |
| The validator | [browser.md](browser.md) | for every `ui` assertion |
| The validator | the pack's `simulator-session.sh` helper, under its own file's Simulator assertions rules (not [simulator.md](simulator.md)) | for every `simulator` assertion |
| The reviewer | [review-checklist.md](review-checklist.md), and [browser.md](browser.md) or [simulator.md](simulator.md) to look at a screen | after the project's review checklist |
| The lead | [review-checklist.md](review-checklist.md) › An item you could not check | when a review lists `ui unchecked:` lines |
| A builder | [simulator.md](simulator.md), for screenshots of a changed simulator screen as evidence in its PR | when its change touches such a screen |
| The hunter lead and the `ui` hunter | [hunt-area.md](hunt-area.md), and [browser.md](browser.md) or [simulator.md](simulator.md) to open screens | when picking areas; on a `ui` pass |

Everything specific to the project comes from its overlay: the browser tool, viewport, colour modes, simulator devices
and simulator build from `AGENTS.md` › Stack, the Xcode version from `.xcode-version`, the user-facing languages from `AGENTS.md` › Language, the glossary from where `AGENTS.md` names
it, the terms and tone from `.factory/voice.md` when it exists, and how to start the app from `factory.yaml` ›
`commands.serve`.

## What it never does

- It installs nothing. A browser or tool the machine lacks is named for the lead, who installs it once for the machine
  (the `factory-implement` skill, step 1.3).
- A simulator is used by the validator only for a `simulator` assertion, on throw-away devices, under the limits of its own file's Simulator assertions section. Its `ui` assertions never boot one ([simulator.md](simulator.md) is for the reviewer and builders).
- A browser run at a phone's width, or a simulator run, is not a run on the phone. What only the real device shows stays a claim with the
  rules file's marker until a person has seen it.
