# vervanging: rules for agents

<!-- fill in: two or three sentences. What the product is, who uses it, and what matters most to them. -->

This file holds the project's rules. Claude Code and Codex both read it (`CLAUDE.md` only points here). The factory's
settings (commands, roles and owned paths, checks, CI, deploy targets, project human gates) are in `factory.yaml`;
this file says how to build well here. Changing it is a human gate.

## Where things live

| What | Where |
| --- | --- |
| Settings for the factory | `factory.yaml` |
| Plan and scope | `docs/PLAN.md` |
| Settled decisions (ADRs, decision log) | `docs/adr/` (index `docs/adr/README.md`); decisions table in `docs/PLAN.md` |
| Glossary (the project's words, Dutch on screen, code names) | `docs/GLOSSARY.md` |
| Spike write-ups | `docs/spikes/`, one file per spike (`<year>-<slug>.md`, screenshots in a folder of the same name) |
| Grill context (glossary, constraints and open questions the grill reads first) | `docs/grill/CONTEXT.md` (created by `factory-grill` when needed) |
| Grill logs (one file per grill session) | `docs/grill/` (created by `factory-grill` when needed) |
| Role files | `.factory/roles/<role>.md` (one per role in `factory.yaml` › `roles`; none without roles) |
| What the reviewer checks beyond the core protocol | `.factory/review-checklist.md` |
| The project's own skills | `.claude/skills/<name>/` (`.agents/skills` points there) |
| The native iPhone app (phase 3) | `ios/` |
| Shared examples (the match rules' exact expected outputs, run by the web and the Swift tests) | `shared/examples/` |
| Holdout scenarios (only the validator reads them) | `acceptance/` (optional: a person creates it when needed) |

Core skills find the plan, the decisions, the spike write-ups and the grill files through this table, not through
`factory.yaml`. Change a path here (a rules change, so a human gate) and move the files in the same PR. A path marked
"created … when needed" does not exist yet, and that is not a fault.

## Language

- Code, identifiers, code comments, commit messages, branch names, issues and PR text, and the plan: English.
- User-facing text (screens, messages, notifications, store and marketing copy): `nl`, the first
  being the main language.
- New user-facing text matches the existing copy: its terms, tone and formats.
- <!-- fill in, or delete: number, date and unit formats. -->

## Stack

<!-- fill in: languages, frameworks, runtime versions, and the one place each version is pinned. -->

- Plain HTML, CSS and JavaScript (ES modules) in `public/`: no framework, no build step, no npm dependencies.
- Served as static assets by a Cloudflare Worker (`factory.yaml` › `deploy.app`, recipe `cloudflare-workers`); the
  recipe pins wrangler itself, so the repo does not depend on it.
- Tests: Node's built-in test runner (`node --test`), on Node 22, pinned in `.node-version` (CI and the deploy build
  read it).
- Local serving: Python's `http.server` (`commands.serve`), so nothing is installed.
- The native iPhone app (phase 3, ADR-003) lives in `ios/`: Swift and SwiftUI with the system's Liquid Glass, built
  with the Xcode installed on the Mac (no version is pinned; the owner keeps it current), minimum iOS 27.0. The rules
  are a pure Swift package that imports only Foundation; the screens use it and never compute rules themselves. No
  third-party Swift packages without a person's approval (see Dependencies).
- The match rules exist twice while the web app lives: `public/js` and the Swift package. Both test suites run the
  shared examples in `shared/examples/` and must give exactly the same output. While the web app lives, the JS rules
  change only for bug fixes, and each fix lands in Swift too, with an updated example when the runner prints the
  changed behaviour, otherwise with a unit test in each suite (plan decisions #36, #45; ADR-003 says what the examples
  cover).
- The ui and design packs (`factory.yaml` › `packs`) look at the iPhone app's screens in the simulator. The web app
  gets no ui lines: it changes only for bug fixes, and its screens are not checked by the packs.
- Colour modes for ui: light and dark
- Simulator devices for ui: iPhone 17 Pro (iOS 27.2); iPhone Duo (iOS 27.2)
- Simulator build for ui: xcodebuild build -jobs 4 -project ios/Vervanging.xcodeproj -scheme Vervanging -destination "generic/platform=iOS Simulator" -derivedDataPath ios/DerivedData -quiet && echo ios/DerivedData/Build/Products/Debug-iphonesimulator/Vervanging.app

The commands every agent uses are in `factory.yaml` › `commands` (`setup`, `verify`, `serve`, `checks`). Run them
from the repo root of your worktree; never invent another way to run the tests.

## Rules

### Architecture

<!-- fill in: the layers, what each may import or call, and where side effects (storage, network, UI) are allowed.
     Keep each rule checkable, ideally by lint. -->

### Data and compatibility

<!-- fill in: persisted shapes (stored data, file formats, config schemas, public APIs), how they are versioned, and
     the migration rule. The core rule applies on top: a changed persisted shape gets a migration or compatibility
     path and a test that old data still loads. -->

### Tests

The heavy `swift` check in `factory.yaml` runs the rules package, then the app and UI tests on one existing
iPhone 17 Pro on the latest compatible runtime. It reuses that device and leaves it booted. For a focused run,
use `.factory/bin/factory lock heavy -- python3 -B ios/simulator/run_tests.py --only Target/Class/testName`.
Repeat `--only` for more tests in that run. The full check already holds the heavy slot.

Limit each local build to four jobs, including one-off commands. Use `--jobs 4` with `swift build`,
`swift run` and `swift test`, and `-jobs 4` with `xcodebuild`. Test worker counts are separate.

#### Simulator startup on this Mac

Hold one `.factory/bin/factory lock heavy --` slot for the whole run. The guard serializes starts across
worktrees, Vervanging and phonehome. It waits for three two-second samples with at least 35% Mac CPU idle
and at most half a core per running simulator before a boot. It checks the selected device again before use.
If the guard defers a run, wait for the other work to finish. Never bypass it with a direct boot or parallel clones.

Start a device only for a case that needs it. Reuse it for the rest of the batch and group text sizes in one
UI pack session. If two devices are running, start a third only when the required device or isolation boundary
rules out reuse. Set `SIMULATOR_ALLOW_THIRD=1` for that command alone and record why. Never start a fourth.

- For a private screenshot batch, pass the exact ID to
  `python3 -B ios/simulator/ready.py --set "$set" "$udid"` before each batch on that device.
  Keep the private device between related batches, quit the app between cases and clean up your devices at the end.
- For the UI pack, run `.factory/bin/factory lock heavy -- python3 -I -B "$guard/ready.py" session "$helper" …`
  with the pack's usual arguments. Builders set `guard="$PWD/ios/simulator"` and
  `helper="$PWD/.factory/packs/ui/simulator-session.sh"`. Reviewers and validators take both from the trusted
  base branch, keeping `ready.py` and executable `bin/xcrun` under `$guard`. Keep the pack's preflight,
  fresh private set per session, evidence rules and cleanup. Never reuse another session's devices.

### Dependencies and licences

Accepted licences are in `factory.yaml` › `licences`. A new dependency (package, vendored code, third-party skill or
CI action) needs a person's approval first. Code copied from elsewhere keeps its source, licence and commit next to
it.

### Security and privacy

No secrets, tokens or credentials in files, commits, logs, fixtures or PR text. No personal or customer data in logs
or error messages. Never use production data or production systems for development or tests.
<!-- fill in: project specifics (what counts as personal data here, who may touch production). -->

### Unconfirmed claims

Anything that could not be verified (a rule interpretation, a manual check on a real target, a product question, how
users or devices will behave) is marked with `⚠` in code and docs, and listed under "Needs confirmation" in the PR.
Never present it as fact.

A write-up that judges impact for the owner to act on (a spike, a UI or UX review, an audit) keeps what was seen or
measured apart from what is judged. One note at the top says that the judged parts (why it matters, the priority) are
for the owner to confirm, including how users would behave; that note replaces a `⚠` on each judged sentence, but a
claim about an untested device or platform keeps its own `⚠`. A reviewer raises a missing split as one finding for the
whole write-up, not one per sentence (#42 took three review rounds over it). PR reviews and bug reports keep their own
priority rules.

## Human gates

Agents stop and ask before anything on the core's list of human gates (`.factory/reference/human-gates.md`), plus the
project's own sentences in `factory.yaml` › `human_gates`. Issues labelled `agent:human` are for a person only. The
`factory:paused` label on the status issue stops all agents.

## How work flows

- One issue, one branch: `<type>/<N>-<slug>` from the default branch, in its own worktree. Conventional commits.
- Every issue lists its owned paths and carries one `tier:*` label; stay inside the owned paths.
- PRs follow `.github/pull_request_template.md`, report only checks that actually ran, and get an independent review
  on a different model before they merge. P0–P2 findings block a merge.
- <!-- fill in, or delete: anything about this project's flow that differs (release trains, freeze periods). -->

## Skills in this repo

<!-- fill in: one line per project skill in .claude/skills/, saying when to load it. Roles list theirs in
     factory.yaml › roles.<role>.skills. -->
