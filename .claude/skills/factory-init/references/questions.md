# The questions

Ask **one at a time**, in this order, and only those detection left open. Each question names your recommended
answer first, with one line of why, then the alternatives. "Yes", "ok" or "go" takes the recommendation. A finding
you are sure of is not a question: it is in the opening list of findings, where the person can correct it.

On a re-run, `factory.yaml`, `AGENTS.md` and `.factory/roles/` answer most of these: ask only what they leave open.

| # | Question | Skip when | Recommend |
| --- | --- | --- | --- |
| 1 | **Languages of user-facing text** (BCP 47 tags, main language first)? | the repo's catalogues or pages name them unambiguously | the detected locales; with none, the README's language |
| 2 | **Solo or team mode?** | never on a fresh install | `solo`: one issue at a time, no lead, cheaper and safer; `team` when there is enough independent work for parallel specialists |
| 3 | **Language of code, comments, commits and PR text?** Ask for a language name, one or two words as it would end a sentence ("English", "Brazilian Portuguese"), not a sentence or a tag | existing commits and comments agree on one | the language of the existing commits; in an empty repo, the language the person writes to you in, and say that the factory's own repos use one language for all code |
| 4 | **Setup command** (prepares a fresh worktree or CI runner; must be safe to run twice)? | one install command was detected with certainty, or the repo has [no stack yet](#a-repo-with-no-stack-yet) | the detected install command, wrapped in the worktree script when [detect.md](detect.md) says so |
| 5 | **Verify command** (the one command every change must pass)? | the project has its own verify or check script or target, or the repo has [no stack yet](#a-repo-with-no-stack-yet) | the detected script or target; otherwise the chain of lint, type check, unit tests and build, passing `${FACTORY_TEST_WORKERS:-2}` the runner's way |
| 6 | **A command that serves the app** on `$PORT`, so hunters and the validator can test it black-box? | the repo is a library or a tool with nothing to serve (say so in the findings), or it has [no stack yet](#a-repo-with-no-stack-yet) | the detected preview or start command with the port flag; "none for now" when unsure |
| 6b | **The browser tool the validator drives the app's screens with?** | the project has no screens a browser shows: no web stack was detected ([detect.md](detect.md) › Browser tool) and the person did not describe a web app | see [below](#the-browser-tool-question-6b) |
| 6c | **Which packs, and the lines they ask for?** (`PACKS`, `packs`) | no row of the [packs table](#packs-question-6c) is recommended for this project and the person asked for no pack | see [below](#packs-question-6c) |
| 7 | **Checks beyond verify, and what runs nightly?** | no slow suite was detected | each detected slow suite as a check with its `when` paths. In a public repo, nightly (`ci.nightly`), not on every PR. In a private or internal one, `ci.nightly` stays empty: the merge gate runs the check locally whenever a PR touches its paths, and a nightly is an opt-in that spends minutes all private repos of the account share (say how many: the suite's minutes × 30 a month, of `ci.minutes_per_month`). A native app's simulator tests ([detect.md](detect.md) › Swift and Xcode): a heavy check with its `when`, never nightly; offer `ci.pr` with a macOS runner in `ci.runners`, saying that a macOS minute counts as ten of `ci.minutes_per_month` in a private repo (standard runners are free in a public one; larger runners are billed in every repo at their own rate), and the Xcode version for `.xcode-version` |
| 7b | **Hosted CI runs on every pull request?** (`CI_HOSTED`, `ci.hosted`) | the repo is public (step 1.3): leave `CI_HOSTED` out, `pr` | see [below](#hosted-ci-runs-in-a-private-repo-question-7b) |
| 7c | **Containers the tests need in CI?** (`ci.services`, `SERVICES`) | the tests need no service (nothing in the repo starts one for them: no compose file, test setup or docs naming one), or the repo has [no stack yet](#a-repo-with-no-stack-yet) | each service the tests start locally, as a pinned image (a version tag or a digest, never `latest`) with its ports, a health command, the env that runs it without a password (its trust or empty-password mode) and the `job_env` that points the tests at it ([values.md › Test services](values.md#test-services)); none when unsure |
| 8 | **Roles and their owned paths?** | solo mode, unless the person wants roles | team mode: the roles proposed from the code ([detect.md](detect.md) › Roles); solo mode: none |
| 9 | **Hosts and cache folders the sandbox should allow?** | no sandbox template in the source has a sandbox section (see below), or the repo has no stack yet | the hosts and caches of the detected stack ([detect.md](detect.md)); nothing else |
| 10 | **Where do the plan, the decisions and spike write-ups live?** | they were found, or the repo is new (then "none yet") | the found paths; "none yet" |
| 11 | **Paths whose changes need no CI run** (`ci.skip_paths`)? | always skip it unless docs-only changes are frequent | none: a test or build that reads a doc would miss its change; propose `docs/**` and `**/*.md` only when nothing in the build reads them |
| 12 | **A deploy target now?** | the person has not mentioned deploying | none for now; a target is added later through the deploy contract, and its first deploy is a human gate anyway |

## Hosted CI runs in a private repo (question 7b)

Recommend **no: local gates only** (`CI_HOSTED` `manual`, written as `ci.hosted: manual`). Why, in one line: the merge
gate already runs every required check locally and posts the evidence, and the account's included minutes (GitHub
Free: 2,000 Linux minutes a month) are shared by **all** its private repos, so hosted runs on every PR are a second
check that empties that budget for every project. `Factory CI` can still be started by hand on a branch
(`gh workflow run factory-ci.yml --ref <branch>`).

The alternative, **yes** (`pr`), runs `verify` and the matching checks on GitHub on every ready push of every PR.
Give its cost before the person picks it: about `<ready pushes a day> × <verify minutes, rounded up>` Linux minutes a
day for verify alone, plus each selected check (a macOS minute counts as ten), against about 65 a day for the whole
account on GitHub Free (the core's templates README › The CI workflows and the minute budget has a worked example).

A repo whose CI the factory only proposes (brownfield B2, `propose`) gets the same answer in the proposed workflow.
Say the choice and its reason in the install PR (pr-body.md › CI).

**Question 9 depends on the source, not on a version number.** The installer writes the sandbox lists only into a
template with a **sandbox section**: one that holds the list's placeholder (`__FACTORY_SANDBOX_DOMAINS__` for the
hosts, `__FACTORY_SANDBOX_WRITE__` for the folders). The templates it reads are `core/templates/claude-settings.json`
and `core/templates/codex-config.toml` under `<source>`. A file that exists is not enough: a
`claude-settings.json` that only registers hooks merges its hooks and writes no list. So test the content:
`grep -l __FACTORY_SANDBOX_ <source>/core/templates/claude-settings.json <source>/core/templates/codex-config.toml`
(a missing file is fine).

- **A template names a placeholder:** show the detected hosts and caches and ask for a yes; never skip it then. Ask
  only for the lists some template takes (the folders only when one holds `__FACTORY_SANDBOX_WRITE__`).
- **None does:** the answer would have no effect, so do not ask. List the detected hosts and caches in the opening
  findings as information, marked "not written by this core version", leave `SANDBOX_DOMAINS` and `SANDBOX_WRITE`
  out of the values folder, and say in the install PR that they were not written. The question comes back by itself
  in a source whose templates have a sandbox section.

The apply checks the same thing: a sandbox answer that no template takes is printed as `skipped  SANDBOX_DOMAINS` (or
`SANDBOX_WRITE`) with the reason, on the dry run already. Seeing that line means the list is not written: take it
out of the values folder and say so in the PR; never write in the PR that it was. When the source has neither file,
the apply prints `skipped  .claude/settings.json (this core version has no sandbox templates)` instead.

## A repo with no stack yet

A brand-new repo (a README, maybe a licence, no manifest, no code) has no stack to detect, and the stack is picked
later: `factory-grill` settles it, `factory-plan` records it as a decision. Don't invent one to fill the questions.
Say in the opening findings that the repo has no stack yet, then:

- **Unset until the stack is picked:** `commands.setup` (leave `SETUP` out), `commands.serve`, `commands.checks`, the
  CI toolchain (`TOOLCHAIN.block`), the test services (`ci.services`, `SERVICES`), the sandbox lists (question 9)
  and the browser tool (question 6b, unless the person already knows the product is a web app: then ask it, since the
  answer does not depend on the stack). Questions 4, 6, 7, 7c and 9 are skipped; list each as "set by the stack's
  first ticket" in the PR.
- **Verify, meanwhile:** `factory.yaml` requires `commands.verify`, so it gets a placeholder that checks something
  real and says what it is. Write exactly this, with nothing around it (question 5 is then a yes or no):
  `sh .factory/bin/factory-install no-stack-verify --target .`. It prints that it checks only the factory install,
  and fails when an installed core file was edited or a placeholder was left, so the install PR's CI and its local
  verify evidence stay meaningful. Name it in the PR as a placeholder verify, not as the project's tests. It also
  guards its own end: it passes only while `factory.yaml` › `commands.verify` is still exactly that command, read
  with the core's YAML reader; a symlinked `factory.yaml`, one the reader refuses, or a `verify` key outside
  `commands` fails too. Once `factory.yaml` names a real verify, a CI workflow still rendered with the placeholder
  runs it, it fails with a message saying so, and the `verify` job is red. The gate then cannot count the install
  check as the project's verify.
- **Who sets the real commands:** after `factory-plan` records the stack, `factory-tickets` writes the ticket that
  scaffolds it (the first one that adds a manifest). That ticket sets `factory.yaml` › `commands` (`setup`, `verify`
  and, when the app runs, `serve`) and the hosts and caches its toolchain needs. A change to `factory.yaml` is human
  gate H4, so a person approves those commands in its PR.
- **And the CI workflows, in the same ticket:** `.github/workflows/factory-ci.yml` (and the nightly, when there is
  one) holds its own copy of `SETUP` and `VERIFY`, rendered by the installer. So the scaffold ticket also owns the
  factory workflows and `.factory/core.lock`, sets `ci.services` in `factory.yaml` when its tests need a container
  (a database, a cache), and renders the workflows again from the installed core with the new answers and the
  pinned toolchain step ([values.md › Rendering the workflows again](values.md#rendering-the-workflows-again):
  `factory-install apply --rerender`), never by hand: a hand edit leaves `.factory/core.lock` differing, so
  `factory doctor` fails and every `factory-update` stops on the file. Its acceptance criteria are that the PR's
  `Factory CI / verify` job runs the real verify and that `factory-install check` prints `ok`. Until then, the
  placeholder keeps that job red (above). Pushing a change under `.github/workflows/` needs the agent token's
  Workflows permission when the project uses agent tokens (`docs/agent-tokens.md` in the factory repo, step 3;
  [the core's GitHub access mapping](../../../../.factory/reference/github-access.md), `.factory/reference/github-access.md` in a project):
  a person grants it for that ticket. Every later `factory-update` renders the workflows from `factory.yaml` again,
  services included, so the update shows no edited file for them.
- **The handoff:** write all of this into the installed `AGENTS.md` › Stack (SKILL.md step 5), where `factory-plan`
  and `factory-tickets` read the rules, and list it in the install PR's human steps too.

## The browser tool (question 6b)

A `ui` assertion in a ticket's acceptance contract is checked by the validator in the running app's screens, with the
browser tool the project names in `AGENTS.md` (the validator reads it there). Without one, every `ui` assertion is
unchecked and the validation cannot pass.

- **Ask** when detection found a web stack ([detect.md](detect.md) › Browser tool) or the person describes the
  product as something used in a browser, including a new repo with no stack yet.
- **Recommend**, first that applies: the browser test runner the repo already has (its config or its dependency,
  named in the findings); else the browser tool the agent runtime offers this session (a browser server or built-in
  browser tools: name it as the runtime names it), because it needs no new package; else "none for now".
  A runner the repo does not have yet is a new dependency (human gate H2), and installing browsers into a shared
  location is a person's job: say so when the person picks one.
- **Record** the answer in `AGENTS.md` › Stack as one line, worded exactly so (later steps and optional packs read
  it): `- Browser tool for ui assertions: <the tool, as agents call it>`. SKILL.md step 5 says when it is written.
- **"None"**: write `- Browser tool for ui assertions: none` and tell the person plainly, in the conversation and in
  the PR: "`ui` assertions cannot be validated in this project. Tickets write their acceptance contract with
  `command` or `http` assertions instead (`http` also needs `commands.serve`)." Name a browser tool later in
  `AGENTS.md` (a rules change, so a human gate) to make `ui` assertions checkable.

## Packs (question 6c)

A pack is optional: files, skills and builder and reviewer instructions for one kind of work, versioned with the
core (`docs/factory-yaml.md` › `packs` in the factory repo). One row per pack the core ships; a new pack adds its row.
factory-update reads this table too, to name a fitting pack a project does not list yet.

| Pack | Recommend it when ([detect.md](detect.md)) | Lines it asks for |
| --- | --- | --- |
| `ui` | the project has screens: a web stack ([detect.md](detect.md) › Browser tool) or an app a simulator shows (› Swift and Xcode), or the person described screens | its screen lines, [below](#the-ui-pack-and-its-screen-lines-question-6c) |
| `writing` | the project's changes carry prose people read: screens (as for `ui`), a string catalogue ([detect.md](detect.md) › Languages), a docs site or user guide in the repo, or a CLI whose help and messages users read; offered to the rest as an alternative | none: it reads the glossary, `.factory/voice.md` and the string catalogue the project already has |
| `design` | the project has screens, detected as for `ui`; recommend it alongside `ui`, since its critique uses ui's screenshots and simulator captures (without `ui` it reads the source and reports what it could not see) | none: it reads the platform from `AGENTS.md` › Stack and the project's own `DESIGN.md`, `PRODUCT.md` or the conventions file `AGENTS.md` names |

- **Ask** one question for every pack: name each pack whose row fits, with the detection that made it fit, as your
  recommendation, and the others as alternatives in one line. The person decides; never turn a pack on without their
  answer. Then, in the same question, the lines each chosen pack asks for.
- **Record** each chosen pack in `packs` (`PACKS` in the values folder, one name per line) and its lines as its row
  says.
- **A project skill in the way.** When the dry run stops because a folder of the project's sits where a pack skill
  installs, follow [SKILL.md](../SKILL.md) step 4.4: the person renames it, or says yes to `--adopt <path>`.

## The ui pack and its screen lines (question 6c)

The ui pack gives the reviewer a UI checklist and the agents a way to look at a screen at the project's own sizes
(the pack's README, in the factory source at `packs/ui/README.md`). It reads its settings from lines in
`AGENTS.md` › Stack.

- **Ask** within the packs question, when the project has screens: a web stack (question 6b) or an app a simulator
  shows ([detect.md](detect.md) › Swift and Xcode). Recommend the pack for a product with screens (it adds no
  dependency); only when it is on, ask the lines below in the same question: show your recommendation for each and
  take corrections in one answer.
- **Recommend** what the repo says ([detect.md](detect.md) › Browser tool); where it says nothing, ask the person to
  name it rather than picking a device or a size for them. Leave out a line the person cannot answer yet: each
  pack file says what an agent does without it.
- **Record** `ui` in `packs` (`PACKS` in the values folder), and each answered line in `AGENTS.md` › Stack, worded
  exactly so (the agents read them there; SKILL.md step 5 says when it is written):

  ```markdown
  - Target viewport for ui: <a name>, <width>x<height>
  - Narrowest supported width for ui: <width>
  - Colour modes for ui: <light | dark | light and dark>
  - Simulator devices for ui: <device type> (<runtime>); <device type> (<runtime>)
  - Simulator build for ui: <command that builds the app for the simulator inside the worktree and prints the .app path last>
  ```

  The first two are for screens in a browser, the last two for an app in a simulator, the colour modes for both.
  Device types and runtimes are worded as `xcrun simctl list devicetypes` and `runtimes` show them.
- **Say in the PR** that the validator has no simulator surface yet: it never boots a simulator, so a `ui` assertion
  on a simulator screen is unchecked. A command that runs the app's UI tests is no way around it: those tests boot a
  simulator, write outside the worktree and are a heavy check, all of which the validator refuses. So a ticket whose
  criteria are simulator screens takes the factory-tickets rule for a screen the validator has no surface for (its
  `none` reason, when the installed factory-tickets has it): the builder's UI tests, the reviewer's screen evidence
  (the ui pack's `simulator.md`) and the person at the exit test check those screens. Only behaviour the validator
  can observe safely from inside its worktree (a command-line tool, an API, shared logic with tests that need no
  simulator) gets `command` or `http` assertions. This holds until the validator has a simulator surface.

In a brownfield repo ([brownfield.md](brownfield.md)), two more, after these and only when they apply:

| # | Question | Skip when | Recommend |
| --- | --- | --- | --- |
| B1 | **The factory's sections and the `@AGENTS.md` pointer: add them to your rules file, or only propose them?** (`RULES_MERGE`) | the dry run proposed nothing for `AGENTS.md` or `CLAUDE.md` | `add`: every line of theirs stays, the PR diff shows what was appended; `propose` when their rules already cover the same topics in their own words |
| B2 | **Your CI (name the workflows): add the factory's CI beside it, or only propose it?** (`CI_WORKFLOWS`) | the repo has no workflows of its own | `propose`: two CIs run the same checks twice on every ready PR; `install` only when their CI does not run verify on pull requests |

Questions about the unconfirmed-claims marker and the project name are not asked: use `⚠` and the repo name, and
say so in the PR so the person can change them in `AGENTS.md`.

## How to ask

- One question per message, short. Lead with the recommendation: "Verify: `make check`? It is the repo's own check
  target and CI runs it. Or name another command."
- Accept free text, then normalise it (a language name becomes its BCP 47 tag; ask once more if it is ambiguous).
- Never ask for a token, a password, a paid plan or an account. Those are listed in the PR as human steps.
- Stop at about ten. If more seems needed, take the recommended answers for the rest, say which, and list them in the
  PR so the person can change them there.
