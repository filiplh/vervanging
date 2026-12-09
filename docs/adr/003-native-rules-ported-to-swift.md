# ADR-003 The native app ports the rules to Swift, refereed by shared exact examples

- **Status:** accepted ([phase 3 D6, D7, D24](../grill/2026-11-23-phase-3-native-ios.md#decisions), by the owner;
  D23 is an agent's call, reversible)
- **Date:** 2026-11-23 (decided) · 2026-11-23 (written) · 2026-12-09 (amended, see the note under Decision)

## Context
Phase 3 rebuilds vervanging as a native iPhone app (SwiftUI, Liquid Glass, iOS 27) in `ios/`, beside the web app in
`public/`, which stays live ([phase 3 D1, D19](../grill/2026-11-23-phase-3-native-ios.md#decisions)). The match
rules (the planner, the live match engine, the team history and catch-up) are about 1,000 lines of pure JavaScript in
`public/js/planner.js`, `match.js`, `history.js` and the pure parts of `live.js`, with about 100 tests. They took
phases 0 to 2 and many review rounds to get right. vervanging is also the pilot for Zappo, the commercial app that
will follow the same native pattern ([phase 3 D2](../grill/2026-11-23-phase-3-native-ios.md#decisions)).

## Decision
- The rules are ported to a pure Swift package in `ios/`, with its own Swift tests. The app does not run the
  JavaScript (no JavaScriptCore) and does not wrap the web app (no WKWebView).
- **Shared examples** are JSON files in `shared/examples/` (path: agent's call). The script
  `scripts/export-examples.mjs` runs the command-line runner `scripts/sim.mjs` (its Swift twin is `vervanging-sim`)
  over a fixed list of argument sets and stores each run's exact output. The JavaScript suite and the Swift suite both
  run every example. So the examples referee what the runner prints: the plan, a match's last state (the block, who is
  on court, the minutes so far, Extra minuten and the minutes overview), the season totals, and the runner's refusals
  of invalid input. On those the two copies of the rules cannot drift while both apps are live.
- No shared example covers the sub time and the quarter, the played minutes ("Minuten tot nu"), the next change, the
  restore checks after a reload or a force-quit, and the team history's writes (recording an ended match, removing it
  after an undo of the end, "Wis geschiedenis" and the check that keeps a cleared history from being filled again).
  Only twin unit tests in each suite keep those in step.
- The examples compare **exact** output. The planner's seeded generator (mulberry32 in `seededRandom`) is ported bit
  for bit with 32-bit wrapping arithmetic, so the same seed gives the same plan in both apps.
- During phase 3 the rules in `public/js` change only for bug fixes; each fix also lands in Swift, in the same PR or
  the next, with an updated example when the runner prints the changed behaviour, otherwise with a unit test in each
  suite ([phase 3 D8](../grill/2026-11-23-phase-3-native-ios.md#decisions)).

> **Amended 2026-12-09** ([#188](https://github.com/filiplh/vervanging/issues/188), by the owner in
> [this comment](https://github.com/filiplh/vervanging/issues/188#issuecomment-7566006280)): the second bullet said
> a script exports the JavaScript test cases and that the copies "cannot drift". The code never did that: the script
> runs the runner over a fixed list of cases, so the examples cover only what the runner prints. The bullet now says
> so and names what is left to twin unit tests, and the last bullet says a fix gets an updated example only when the
> runner prints what it changes. Only the wording changed; the runners and the examples did not.

## Consequences
- Two copies of the rules while the web app lives: every rule fix is done twice, with a shared example when the
  runner prints the changed behaviour, otherwise with a unit test in each suite. The duplication ends if the web app is
  retired after phase 4.
- A port bug could put an unfair plan in front of the coach; the exact examples and the phase 3 exit test at a real
  match guard against it.
- The Swift rules package imports only Foundation, so its tests run without a simulator.
- Zappo gets a native pattern to copy: a pure Swift rules package plus SwiftUI screens.

## Alternatives considered
- **Run the JavaScript in JavaScriptCore:** one copy of the rules, already tested; but a bridge layer, harder
  debugging, `live.js` pulls in UI helpers, and an odd pattern to hand to Zappo.
- **Wrap the web app in a WKWebView:** fastest; but no native Liquid Glass, App Review often rejects thin web wrappers
  (guideline 4.2), and it proves nothing about a Swift pipeline.

## References
[phase 3 D6](../grill/2026-11-23-phase-3-native-ios.md#decisions) · [phase 3 D7](../grill/2026-11-23-phase-3-native-ios.md#decisions) ·
[phase 3 D8](../grill/2026-11-23-phase-3-native-ios.md#decisions) · [phase 3 D23](../grill/2026-11-23-phase-3-native-ios.md#decisions) ·
[phase 3 D24](../grill/2026-11-23-phase-3-native-ios.md#decisions) (devil's advocate) · plan decisions #34, #35, #36
