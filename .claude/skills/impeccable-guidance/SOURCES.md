# Sources

The files in `reference/`, `LICENSE`, `NOTICE` and `LICENSE-platform-design-skills` come from third parties. Some
`reference/` files are unchanged, byte for byte; the others are adapted, and each says so on its first line, as the
Apache License 2.0 asks (section 4(b)). `SKILL.md` and this file are the factory's own; the factory's rules for using
the skill are in the design pack's `build.md` and `review.md`, never in the vendored files.

## Upstreams

| Field | Impeccable | platform-design-skills |
| --- | --- | --- |
| Repo | https://github.com/pbakaus/impeccable | https://github.com/ehmo/platform-design-skills |
| Commit | `e27f603ee6259fd7a7bc1429b9006a1bb3f16bca` (18 Dec 2026; launcher version 0.1.51) | `38dad6e1e3c7f0c430a87903b3237f52922e0f4c` (29 Nov 2026, the default branch's head when this copy was made) |
| Licence | Apache-2.0, Copyright 2025 Paul Bakaus (`LICENSE` in this folder, unchanged), with a `NOTICE.md` whose relevant part ships as `NOTICE` | MIT (`LICENSE-platform-design-skills` in this folder, unchanged) |
| What this copy takes | a reviewed subset of `skill/reference/` | only its licence: Impeccable's `ios.md` is distilled from it, per Impeccable's `NOTICE.md` |
| How it was read | fetched at the commit into an empty folder (`git fetch --depth 1 <repo> <commit>`), outside any project; every shipped file read in full as text; nothing executed | the same; its `LICENSE` read in full |
| Run-time behaviour | none: plain instructions. No script, no network access, no `allowed-tools`, no URL an agent is told to fetch, no delegation | none |

## Shipped files and their sha256

The design pack's install test checks every row: the shipped file hashes to the shipped sha256, and an unchanged
file's upstream sha256 is the same value. A changed byte, a missing file or a file this table does not list fails it.

| Shipped file | Upstream path | State | Upstream sha256 | Shipped sha256 |
| --- | --- | --- | --- | --- |
| `reference/adapt.md` | `skill/reference/adapt.md` | adapted | `614f628b90feaaa6b0758182ecad6abd61d7d711bdfc8df6575af3c7c638a8e5` | `4a80101f52bd76046d07151ed46ea191ed939d1181374449ff2e889902ba2d01` |
| `reference/adapt.native.md` | `skill/reference/adapt.native.md` | adapted | `f7f0ba948cbce75cdbb86836c4479b86cffbfaf6afe4a5a7c8f129807070a68d` | `d112cdbf215a6a0dad13f1c5b18f107c1504b5c7c6ff6b3d5f91621c4b7f1d11` |
| `reference/audit.md` | `skill/reference/audit.md` | adapted | `1fdc89b248ae715b32c518dc25b027fe76143030db7461b187f90081bc44203f` | `fdd564fee62bc295462fdecf9ba926a5c97d4b37bd3bf79b47af352680c6836b` |
| `reference/audit.native.md` | `skill/reference/audit.native.md` | adapted | `b74c3dca93d9db26e584170affdb6a209882bc49f7c2cf21a559bf208cebf48b` | `ad56ab3636f0f211eddaa4f042a74efebf4386dc0efac7f74f8f877b5c7f6722` |
| `reference/clarify.md` | `skill/reference/clarify.md` | adapted | `4738e125835bd6c166aec2622977c9bc59bada52aaeb186585ed38b3900860b5` | `ed0182f302ca3dc3bd2ac66abe121d39c124f0b120deea0cdd05152c1dfd8861` |
| `reference/colorize.md` | `skill/reference/colorize.md` | adapted | `dcc0c3ebb76bd22c543f45d73c283e3890e5b8a44eb5053ca2f7fdd425635c32` | `d1670265ef02b031b4e2f9eb1cc26211666c73cd2362f505f4f5a33379659527` |
| `reference/craft-floor.md` | `skill/reference/craft-floor.md` | adapted | `8f184179717245090e3176177011be0c43c51d0c1dae89e1b3bc1805e3e17216` | `1219a9c05bc7e4aa856fd64bcc9417d5f262a51f2e17ce88ba3a96169e1d7c7f` |
| `reference/critique-rubric.md` | `skill/reference/critique-rubric.md` | unchanged | `ba070404e3f61c62b40c25a5d096b803825408de12a0fbb559b1587c89692866` | `ba070404e3f61c62b40c25a5d096b803825408de12a0fbb559b1587c89692866` |
| `reference/critique.md` | `skill/reference/critique.md` | adapted | `5a2cc0272e870ffb992ee5428b4d16efb156d5fb01e97f417ac234660aa3fcbd` | `db3a3adcc4e31ff3310cd7bd008a3477b9832a653904e4ff9fa9ccd23dd8676c` |
| `reference/harden.md` | `skill/reference/harden.md` | adapted | `fb00cb42a9cb17d717aefabc418bd4dcb1be540d95d8498d8e3bd4e3e0b2a0a3` | `631c9ea286e174fc3b1fcbe00718f81d9bbe4a635c5e1c37deccbdebf2a8d263` |
| `reference/ios.md` | `skill/reference/ios.md` | unchanged | `43e958203ba86ab1527afcfa63df50a47c8b9448dadf4f6e338a9b8be8538648` | `43e958203ba86ab1527afcfa63df50a47c8b9448dadf4f6e338a9b8be8538648` |
| `reference/layout.md` | `skill/reference/layout.md` | adapted | `5e50a900a130c3cdfb6e2380c0d7d043fdca984e61ce7b6fa2af030cd01d2daf` | `230d4b67060c1c43242c2b1d18d59e1d6b81935f54f553f2fcb8099bf4784e3f` |
| `reference/operate.md` | `skill/reference/operate.md` | unchanged | `8bbead38271e149f6e33e7dcf45fbdf9ef44b2333a50fdf2442b7f63f3faf0d1` | `8bbead38271e149f6e33e7dcf45fbdf9ef44b2333a50fdf2442b7f63f3faf0d1` |
| `reference/polish.md` | `skill/reference/polish.md` | adapted | `d9fa33fe42f3b467422c81e705a14e58138c71381569d72079168978ab3e3ea5` | `eb80fd26b6e11e398618f06afc15a29ef7fef6726a5c7ae89d75119d558e4020` |
| `reference/shape.md` | `skill/reference/shape.md` | adapted | `e037e5165c316255fde107dadfbdd34aaf9064941c751a066bf57014d48e2317` | `99fb9b834078e12daf10c5787509263290014cf191abcf2d3a79016ebfda4c2d` |
| `reference/typeset.md` | `skill/reference/typeset.md` | adapted | `c91c9f385eebd8b9dce86f8f02320e57d95c34fc138e08f169e5614d979a6c17` | `688dda7906c20e01bae10d2f712028bfd548fec9b0a504dbdc82fd4c68e5d766` |
| `LICENSE` | `LICENSE` | unchanged | `02bb8c3b4e70190e3986c0404ad2fd8d639b4f534252d82379cc1b502b6d1812` | `02bb8c3b4e70190e3986c0404ad2fd8d639b4f534252d82379cc1b502b6d1812` |
| `LICENSE-platform-design-skills` | `LICENSE` of platform-design-skills | unchanged | `1126322e2cc8d165adc4c792eeb195717de2bcc7b39be1ce77959d78e87ef685` | `1126322e2cc8d165adc4c792eeb195717de2bcc7b39be1ce77959d78e87ef685` |
| `NOTICE` | `NOTICE.md` | adapted | `8c71f64b2cfcfedcb927ae7e3ef2220279f5c516611d3f5487b291add8cc1308` | `af7bc5cf10490d2b3e6ee80ad788b4d58e11461805b34a5bbbcdc48afbdd166a` |

## What each adapted file changes

Every adapted reference starts with one notice line (the upstream path, the commit, the licence and what changed).
Below it is the upstream text with only the changes in this table: removals, and replacements whose new text is quoted
in full. One addition is not quoted: `harden.md` carries a `neutrality-allow` comment at the end of two lines of its
date and number formatting example (the lines that set an English locale code), so the factory's neutrality check
does not read that code as a project's language. Nothing else is added; the factory's own rules are in `SKILL.md` and
the design pack's `build.md` and `review.md`. The changes follow one pattern: steps that run the upstream launcher
(`detect`, `shot`, `measure`, `font-fetch`, `critique-storage`, `audit-storage`, `live-server`), sub-agent
delegation, live mode, template placeholders and links to files this copy does not ship are taken out, with the
fewest words needed to keep a sentence whole.

| File | Changes |
| --- | --- |
| `craft-floor.md` | removed the design-hook sentence; the launcher's screenshot command → “(the rendered evidence [SKILL.md]\(../SKILL.md) names)”; removed the launcher's font-fetch command |
| `shape.md` | the new-work steps and link → “For new surfaces, brand expansion, or replacement, the upstream skill uses its new-work world builder, which this copy does not ship.” |
| `layout.md` | the Android link → “follow [ios.md]\(ios.md) (Android is not in this copy) for”; the new-work link → “identity replacement belongs to the upstream new-work flow, which this copy does not ship.”; the sub-agent delegation → “Run them yourself, in this order.”; the detector command → “2. **Mechanical scan:** the upstream detector is not in this copy. Inspect arbitrary spacing, overflow, stacking, and container behavior by hand.”; "mechanical scan" in Verify → “- The final hand scan has no unexplained findings.”; "rerun the scan" → “then repeat the hand scan.”; the hand-off command → “When the structure holds, finish with [polish.md]\(polish.md).”; removed the Live-mode signature params section |
| `typeset.md` | the Android link → “follow [ios.md]\(ios.md) (Android is not in this copy), including”; the new-work link → “that belongs to the upstream new-work flow, which this copy does not ship (it also updates DESIGN.md).”; the sub-agent delegation and the detector-anchoring sentence → “Run them yourself, in this order.”; the detector command → “2. **Mechanical scan:** the upstream detector is not in this copy. Inspect dynamic or arbitrary font values by hand.”; removed the detector's finding names; (capital letter after the removed clause); "mechanical scan" in Verify → “- The final hand scan has no unexplained findings.”; "rerun the scan" → “then repeat the hand scan.”; the hand-off command → “When the hierarchy holds, finish with [polish.md]\(polish.md).”; removed the Live-mode signature params section |
| `colorize.md` | the new-work link → “If a new identity is required, that belongs to the upstream new-work flow, which this copy does not ship.”; the hand-off command → “When the palette earns its place, finish with [polish.md]\(polish.md) for the final pass.”; removed the Live-mode signature params section |
| `clarify.md` | the hand-off command → “When the language reads cleanly, finish with [polish.md]\(polish.md) for the final pass.” |
| `adapt.md` | the hand-off command → “When the adaptation feels native to each context, finish with [polish.md]\(polish.md) for the final pass.” |
| `harden.md` | the hand-off command → “When edge cases are covered, finish with [polish.md]\(polish.md) for the final pass.”; added a neutrality-allow comment to the date example line (see above); added a neutrality-allow comment to the number example line (see above) |
| `adapt.native.md` | the Android link and "if Setup hasn't already" → “inside the platform conventions of [ios.md]\(ios.md) (Android is not in this copy); read the target platform's reference before planning.”; the hand-off command → “When the adaptation feels native to each context, finish with [polish.md]\(polish.md) for the final pass.” |
| `polish.md` | the launcher's screenshot command → “(the rendered evidence [SKILL.md]\(../SKILL.md) names)”; removed the measure align paragraph; the critique-storage command and its exit codes → “If a prior critique exists, read it as one input: fold relevant P0 and P1 findings into your pass and name the critique read. Run an independent pass either way.”; the launcher's context and hook guidance → “Run relevant QA commands.”; removed closing the stored critique snapshot |
| `audit.md` | the bundled detector → “The upstream detector is not in this copy. Look for”; removed the detector's false positives; removed the desktop-app detector scan; "and detector findings" → “Cite verified evidence.”; removed the Suggested command field; removed Recommended Actions; removed Save the Report |
| `audit.native.md` | the Android link, `adaptive` and "if Setup hasn't already" → “Score against the platform reference: [ios.md]\(ios.md) (Android is not in this copy). Read it before scoring.”; removed the Suggested command field; removed Recommended Actions; removed Save the Report |
| `critique.md` | two assessments, the snapshot and the questions in Purpose → “Resolve one stable target, run Assessment A, and write a design critique. The chat response is the deliverable.”; removed the Hard Invariants on Assessment B, sub-agents, the detector, the browser and the closing questions; replaced: the invariants by one line saying Assessment B is not shipped → “- Assessment A (design review) is the whole method in this copy: Assessment B (the upstream detector and browser overlay) is not shipped, so the report never claims a deterministic scan or an overlay.”; removed Setup steps 2 and 3 (slug, ignore file) and Assessment Orchestration; removed the rubric hand-over to a sub-agent; removed Assessment B; removed synthesis with Assessment B; removed the Codex final-answer note; the dual-agent and degraded method lines (the native line kept, reworded) → “Declare the method on the first line: `Method: design review only (detector not in this copy)`”; recording scores in the snapshot → “, renormalizing the total and rating band (for example **24/32**).”; the detector summary and the overlay line → “- **Deterministic scan:** write `not available (detector not in this copy)`.”; removed the Suggested command field; removed the snapshot note in All Findings; removed Run Notes and their Codex variant; removed Deliver the Report, Since Last Run, Persist the Snapshot, Ask the User, Recommended Actions |
| `NOTICE` | an excerpt: a header naming Impeccable, its commit and licence, the `Platform Design Skills` section of `NOTICE.md` unchanged, and where its MIT licence is. The other sections (fonts and consent rules in the browser extension) are about files this copy does not ship |

## Every upstream file in `skill/` at the commit

Read in full: every shipped file, `SKILL.src.md` and the `mode-*` files. The rest was left out by group, for the reason
given, from its name, its first lines and its calls to the launcher.

| File | Verdict |
| --- | --- |
| `SKILL.src.md` | read; left out: a template (`{{scripts_path}}`) whose setup runs the launcher and whose front matter allows `npx impeccable`. Replaced by the factory's own `SKILL.md`, under the name `impeccable-guidance`, so it never collides with an upstream `impeccable` install |
| `reference/craft-floor.md` | adapted (planning: the floor before any UI edit) |
| `reference/shape.md` | adapted (planning: the brief) |
| `reference/layout.md` | adapted (planning) |
| `reference/typeset.md` | adapted (planning) |
| `reference/colorize.md` | adapted (planning) |
| `reference/clarify.md` | adapted (planning: on-screen copy) |
| `reference/operate.md` | vendored unchanged (Operate and Read depth) |
| `reference/critique.md` | adapted (critique) |
| `reference/critique-rubric.md` | vendored unchanged (critique) |
| `reference/audit.md` | adapted (critique, web) |
| `reference/polish.md` | adapted (final pass) |
| `reference/harden.md` | adapted (edge states) |
| `reference/adapt.md` | adapted (sizes, web) |
| `reference/ios.md` | vendored unchanged (native iOS) |
| `reference/adapt.native.md` | adapted (native sizes) |
| `reference/audit.native.md` | adapted (native audit) |
| `reference/mode-operate.md`, `mode-persuade.md`, `mode-read.md` | read; left out: the mode rules the launcher's `concept-seed` prints for the new-work world builder's directions and image comps. `SKILL.md` keeps the four modes in a few lines, and `operate.md` holds the depth |
| `reference/live.md`, `live-setup.md`, `generate.md` | left out: live browser mode and variant generation, built on the launcher and a live server |
| `reference/hooks.md`, `doctor.md` | left out: set up and check the launcher's design hook and its install |
| `reference/document.md`, `init.md`, `extract.md` | left out: write `DESIGN.md` or `PRODUCT.md` through an interview or the launcher, or extract a design system; a project writes its own conventions, which this skill reads |
| `reference/routing.md` | left out: the upstream command menu, which calls the launcher; `SKILL.md` routes instead |
| `reference/new-work.md`, `new-work-world.md`, `new-work-comp.md`, `visualize.md`, `region-map.md`, `component-review.md`, `craft.md` | left out: the new-work world builder, image comps and asset review (launcher calls throughout); `craft.md` is a deprecated alias of new-work. A new visual identity is out of the pack's scope |
| `reference/android.md` | left out: Android is not in this version; the owner asked for iOS |
| `reference/animate.md`, `bolder.md`, `quieter.md`, `distill.md`, `delight.md`, `onboard.md`, `optimize.md`, `overdrive.md` | left out of the first version: commands the pack's build and review flow does not route to |
| `agents/` (`impeccable-asset-producer.md`, `impeccable-documenter.md`, `impeccable-finish-reviewer.md`, `impeccable-manual-edit-applier.md`, `impeccable-motion-reviewer.md`) | left out: delegate agents; the pack delegates nothing |
| `hermes-plugin/` (`__init__.py`, `plugin.yaml`), `pi-extension/index.js` | left out: executable design-hook integrations for other agent hosts |
| the `scripts` folder (`impeccable`, `impeccable.cmd`, `VERSION`, `command-metadata.json`, `engine-checksums.txt`, `live-browser*.js`, `modern-screenshot.umd.js`, `data/`) | left out: the executable launcher, live-browser JavaScript, engine checksums and font data, excluded by design |

## How the factory uses it

The design pack's `build.md` and `review.md` (installed at `.factory/packs/design/` in a project) wrap the skill:

- a change that touches no screen loads nothing;
- the project's design conventions come first (`DESIGN.md`, `PRODUCT.md`, or the file `AGENTS.md` names);
- the platform comes from `AGENTS.md` › Stack: the ui pack's simulator lines mean iOS, a web stack means web, both can
  apply; Android is not in this version;
- plan with the planning references before building a screen, with no interview; critique after it renders, on the ui
  pack's captures when it is on, otherwise from the source with the visual evidence reported as unchecked;
- nothing is run, installed, fetched or delegated; a new font, icon set or image asset follows the project's licence
  rules;
- in review, a finding names the screen, the user action and the observed problem; a style preference alone is a P3
  and never blocks; a broken action, unreadable text or an accessibility failure is a P2 or worse.

## Updating

To take a newer upstream commit: fetch it the same way, read every shipped file and every new upstream file again,
reapply the adaptations above (or record new ones), update the commits, the hashes and the verdicts here, and say in
the PR what changed upstream. The owner approves the new copy on that PR (gate H2), as for the first.
