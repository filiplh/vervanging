# The values folder

`factory-install apply` and `labels` read the answers from a folder: **one file per answer**, named as below, holding
the value as plain text (a trailing newline is ignored). A file that is absent takes the default in the last column.
List answers hold one entry per line. Make the folder fresh in your scratch directory for every run.

The placeholders these fill are listed in the core's templates README (`core/templates/README.md` in the source);
this page says how factory-init supplies them.

## Every project

| File | Holds | Fills | Absent |
| --- | --- | --- | --- |
| `REPO` | `owner/name` of the GitHub repo | `factory.yaml` › `project.repo` | required |
| `UPSTREAM` | `owner/name` of the factory repo the core comes from (SKILL.md, step 1.2) | `.factory/core.lock` › `upstream:` | the existing lock's `upstream:`; required on a fresh install |
| `LANGUAGES` | BCP 47 tags of user-facing text, comma-separated, the main language first (`xx, xx-YY`) | `project.languages`; `AGENTS.md` writes them as a list of tags | required |
| `MODE` | `solo` or `team` | `mode` | `solo` |
| `SETUP` | the setup command, one line | `commands.setup`, and `SETUP` in the CI workflows | the `setup:` line is left out of `factory.yaml`; CI's Setup step skips (also the case for a repo with no stack yet) |
| `VERIFY` | the verify command, one line; for a repo with no stack yet, exactly the placeholder `sh .factory/bin/factory-install no-stack-verify --target .` ([questions.md](questions.md#a-repo-with-no-stack-yet)) | `commands.verify`, and the CI `verify` job | required |
| `PROJECT_NAME` | the short name | `AGENTS.md`'s title | the part of `REPO` after the slash |
| `CODE_LANGUAGE` | the language of code, comments, commits and PR text: the language's English name, one or two words, capitalised, as it ends the sentence "… PR text: <name>." (`English`, `Brazilian Portuguese`); never a sentence or a BCP 47 tag | `AGENTS.md` › Language | required |
| `UNCONFIRMED_MARKER` | the marker for unverified claims, such as `⚠` | `AGENTS.md` › Unconfirmed claims | required |
| `PLAN_PATH`, `DECISIONS_PATH`, `SPIKES_PATH` | a repo path each; written as inline code | `AGENTS.md` › Where things live | "none yet" |
| `STRING_CATALOGUE` | the repo paths of the string catalogue (a folder or file each), one per line, when the repo has one ([detect.md](detect.md) › Languages; on a re-run, the catalogue row of `AGENTS.md` › Where things live) | `AGENTS.md` › Where things live and Language, `.factory/review-checklist.md` › User-facing text: text comes from the catalogue, with `.factory/voice.md` for tone when it exists | no catalogue: both say new text matches the existing copy, and neither names `.factory/voice.md` |
| `TEST_WORKERS` | `limits.test_workers` from `~/.factory/machine.yaml` when that file exists | `FACTORY_TEST_WORKERS` in CI | `2` |

The browser tool (question 6b) is not a file here: no template takes it. SKILL.md step 5 writes it into `AGENTS.md`.

## Brownfield

| File | Holds | Absent |
| --- | --- | --- |
| `RULES_MERGE` | `add` or `propose`: what happens to the factory's missing sections in an existing rules file and to the `@AGENTS.md` pointer in a `CLAUDE.md` with content ([brownfield.md](brownfield.md), B1) | `propose`: nothing is written into the project's rules |
| `CI_WORKFLOWS` | `install` or `propose`: whether `factory-ci.yml` and `factory-nightly.yml` are written or only proposed (B2) | `propose` when the repo has workflows of its own (not named `factory-*`, not in the lock), `install` otherwise |

## CI

| File | Holds | Absent |
| --- | --- | --- |
| `CI_HOSTED` | `pr` or `manual`, from `factory.yaml` › `ci.hosted`: when `factory-ci.yml` starts. `pr`: on every ready pull request (and by hand). `manual`: only by hand (`workflow_dispatch`); the `pull_request` trigger and its `PR_PATHS.block` filter are left out. On a fresh install, write `manual` for a private repo unless the person opts in to hosted runs on pull requests ([questions.md](questions.md), question 7b); on a re-run or an update, take `ci.hosted` as `factory.yaml` gives it, and leave the file out when the key is absent | `pr`: a repo whose `factory.yaml` has no `ci.hosted` keeps its pull-request trigger |
| `CI_PR_VERIFY` | `true` when `ci.pr` lists `verify`, else `false` | `true` |
| `PR_CHECKS` | `ci.pr` without `verify`, as one line of JSON: `[{"name": …, "run": …, "when": [...] or null}]`, each from `commands.checks.<name>` | `[]` |
| `NIGHTLY_CHECKS` | `ci.nightly` in order, as one line of JSON: `[{"name": …, "run": …}]`; `verify` takes `commands.verify` | no nightly workflow is written |
| `PR_PATHS.block` | from `ci.skip_paths`: `paths:`, then `  - '**'`, then each entry negated in single quotes (an entry that starts with `!` loses it) | no filter: every PR runs |
| `TOOLCHAIN.block` | the steps that install the toolchain and cache packages, at column 0 (`- uses: …` and its `with:`); every `uses:` pinned with `factory-install pin` | no toolchain step |
| `PR_RUNNERS.block` | from `ci.runners`, only its entries for checks in `ci.pr`: one line at column 0, `RUNNERS: '<the entries as one line of JSON, every single quote doubled>'`, for example `RUNNERS: '{"<check>": "macos-15"}'`. Refuse a runner label that holds `${{`, a line break or a `'`, before anything is written, as for a setup step | every check runs on `ubuntu-latest` |
| `SERVICES` | `factory.yaml` › `ci.services` as one line of JSON, each value as YAML decodes it: `{"<name>": {"image": "<image>:<tag>", "env": {…}, "ports": […], "health": "<command>", "job_env": {…}}}` ([below](#test-services)) | no services: the workflows render as without the feature |
| `PR_CHECK_SETUP.block` | one step per check in `ci.pr` that has `commands.checks.<name>.setup`, in `ci.pr` order, in the [step form below](#per-check-setup-steps), each with `if: matrix.check.name == '<name>'` so it runs only in that check's job | no setup step in the PR checks |
| `NIGHTLY_CHECK_SETUP.block` | the same steps for the checks in `ci.nightly` that have a `setup`, in that order and without the `if:`: the nightly runs its checks in one job, so each setup runs once, before the first check (a failing setup fails the night) | no setup step in the nightly |

`CI_PR_VERIFY` `false` with an empty `PR_CHECKS` list (an empty `ci.pr`) writes no `factory-ci.yml` at all, and an
empty `NIGHTLY_CHECKS` list writes no nightly workflow. The helper reads both lists with a JSON parser, so `[ ]` is
empty too; it refuses, before writing anything, a `CI_PR_VERIFY` other than `true` or `false`, a list that is not
valid JSON or not a list of checks, a check without a non-empty `name` and `run`, a `when` that is not null or a list
of strings, and any other key.

Values sit inside single-quoted YAML strings: the helper doubles every `'`, and refuses a value with a line break or
`${{`. Blocks are taken as they are, indented to the placeholder's line. Every rendered workflow is then read as YAML:
each mapping key is decoded, and a `uses` key must hold one scalar on its line, pinned to a full commit SHA. YAML it
does not fully read is refused before anything is written: explicit `?` keys, anchors, aliases and tags, merge keys
(`<<`), keys over several lines, a plain value continued on the next line, block scalars as `uses` values, unbalanced
quotes, tabs used for indentation and document markers. Write toolchain steps in plain block style
(`- uses: <owner>/<action>@<sha> # <tag>`, then `with:`), and setup steps in the form below, and they pass.

### Test services

`SERVICES` carries `ci.services` (docs/factory-yaml.md › ci in the factory repo) into the verify job of
`factory-ci.yml` (only when `CI_PR_VERIFY` is `true`) and the nightly job: the installer turns it into `services:`
(each container's `image`, `env`, `ports`, and `health` as its `--health-cmd`) and the job `env:` from the
`job_env` entries, writing every key and quoting every value itself. Write it from the parsed `factory.yaml`, never
by hand: the same keys, the same values (a number stays a number), one line. Give no `SERVICES.block`: the
installer refuses one, since only it builds that block.

The installer checks the answer with the validator `factory doctor` uses for `ci.services` and refuses, before
anything is written, an image without a version tag or digest (or tagged `latest`), any value with `${{` or with a
control character (a line break, a tab, a NUL: a shell drops a NUL, which would turn `$<NUL>{{` into `${{` after the
check; JSON escapes such as `\u0000` are decoded first, so they count too), any value that looks like a
credential, a variable named for a credential that holds anything but a flag that switches it off (`trust`, `yes`, `no`, `true`, `false`, `1`, `0`, empty), a `job_env` name the workflows use, and any
key besides those five. A service that needs a password is run in its trust or empty-password mode instead; tell the
person why when the answer is refused.

### Per-check setup steps

For each check with a `setup`, factory-init writes one step at column 0, starting with an empty line. The command goes
into `env` as a single-quoted YAML string, never into `run:` or an expression, so GitHub never evaluates it:

```yaml

- name: setup for <name>
  if: matrix.check.name == '<name>'
  env:
    CHECK_SETUP: '<the setup command, every single quote doubled>'
  run: sh -c "$CHECK_SETUP"
```

The `if:` line is only in `PR_CHECK_SETUP.block`. `<name>` is the check's name (lower case with `_`, so it needs no
quoting). factory-init builds each step like this:

1. Take the value of `commands.checks.<name>.setup` as YAML decodes it when it reads `factory.yaml`, not the raw line.
2. Refuse it, before anything is written, when it holds a line break or `${{`, and tell the person why. A line break
   puts the rest of the command on a line of its own, where it can become a key or a step. GitHub evaluates `${{` before the
   shell runs, so a setup command could read secrets or change the step. The helper takes blocks as they are and
   checks them for neither, so factory-init must. Ask for one line without `${{`. A setup that needs more goes into a
   script in the repo, and `setup` runs that script.
3. Double every `'`, so YAML decodes the original command: `sh -c 'make deps'` is written `'sh -c ''make deps'''`.
4. Write no `uses:` in these steps. An action a check needs belongs in `TOOLCHAIN.block`, pinned. The helper's pin
   check reads every rendered workflow, blocks included, and refuses an unpinned `uses:` before anything is written.

Leave the file out when no listed check has a `setup`; the workflow then renders exactly as it does without the
feature.

## Rendering the workflows again

Within one core version, `factory-ci.yml` and `factory-nightly.yml` change only through the installer, never by
hand: a hand edit makes the file differ from `.factory/core.lock`, so `factory doctor` fails and every
`factory-update` stops on it until a person keeps or discards the edit. When `factory.yaml` changes what they hold
(`commands.setup`, `commands.verify`, `commands.checks`, `ci`), or the toolchain step changes, render them again,
in a worktree of the branch that makes the change:

1. **The source of the installed version.** Read `version:` and `upstream:` from `.factory/core.lock`, then
   `git clone --depth 1 --branch v<version> https://github.com/<upstream> <scratch>/factory-source`. `<source>` is
   `<scratch>/factory-source/plugin`. Another version is refused (exit 4): moving versions is `factory-update`'s job.
2. **The answers.** A fresh values folder `<scratch>/values`, derived from the repo's files as a factory-init re-run
   does (SKILL.md step 4.1), with the new `factory.yaml`: `SETUP`, `VERIFY`, the CI answers and `SERVICES` from
   `ci.services`. `TOOLCHAIN.block` holds the steps the stack needs, pinned as SKILL.md step 4.2 says (on a later
   re-render, the toolchain steps the current workflow already carries).
3. **Preview, then render:**
   `sh <source>/core/bin/factory-install apply --source <source> --target . --values <scratch>/values --rerender --dry-run`,
   then the same command without `--dry-run`. A workflow that is still exactly the lock's copy shows as `replaced`;
   project files show as `kept` or `unchanged` and are never written. A workflow edited by hand shows as `differs`
   and is left as it is: a person decides.
4. **Check:** `sh .factory/bin/factory-install check --target .` prints `ok` and nothing else. Commit `factory.yaml`,
   the workflows and `.factory/core.lock` together.

## Roles and labels

| Path | Holds |
| --- | --- |
| `roles/<role>/OWNS` | the role's owned-path globs, one per line, in order (required for each role) |
| `roles/<role>/SKILLS` | the project skills the role loads, one per line (optional) |
| `HUNTER_AREAS` | the area slugs of `.factory/hunters.md`, one per line, when the repo has that file; otherwise leave it out and the roles are the areas |
| `PREVIEW_LABELS` | the label of each `pr-label:<label>` deploy trigger, one per line (`preview` is in the core set already) |

Role, area and target names are lower case: letters, digits, `-` and `_`. Team mode needs at least one role.

## Sandbox

| File | Holds | Absent |
| --- | --- | --- |
| `SANDBOX_DOMAINS` | the hosts the toolchain needs besides GitHub, one per line (`registry.example.org`, `*.example.org` for subdomains) | GitHub only |
| `SANDBOX_WRITE` | folders outside the worktree the toolchain writes (its caches), one per line, starting with `~/` or `/` | none |

Both are proposals from [detect.md](detect.md), confirmed by the person (question 9). They go into
`.claude/settings.json` and `.codex/config.toml`, merged with what is there, and only through a template the source
ships (`core/templates/claude-settings.json`, `core/templates/codex-config.toml`) that has a sandbox section: the
list's placeholder (`__FACTORY_SANDBOX_DOMAINS__`, `__FACTORY_SANDBOX_WRITE__`). A template that only registers hooks
writes no list. When no template takes a list, leave its file out, do not ask for it (question 9), and list the
detected hosts and caches in the PR as "not written by this core version" ([questions.md](questions.md)). A list
given all the same is reported by the apply as `skipped  SANDBOX_<LIST>` and not written.

## Deploy targets and packs

| Path | Holds |
| --- | --- |
| `deploy/<target>/RECIPE` | the recipe name, a folder under the source's `recipes/` |
| `deploy/<target>/ENVIRONMENTS` | the target's environments, one per line; only templates `for` these are rendered |
| `deploy/<target>/values/<NAME>` | one file per value in the recipe's `render.values` (its `recipe.yaml`), from `factory.yaml` › `deploy.<target>` as the recipe says; `TARGET`, `SETUP` and `RECIPE_DIR` are filled in for you |
| `deploy/<target>/values/<NAME>.block` | one file per block in the recipe's `render.blocks`, chosen as the recipe says (an empty file removes the line) |
| `PACKS` | pack names, one per line, from `packs` in `factory.yaml` |
| `ADOPT` | optional: `.claude/skills/<name>` paths, one per line, of project skills the owner said yes to adopting as a pack's (the same as `--adopt`); written only after that yes, never derived |

Take each value from the recipe's README, its section on the values factory-init writes, and the comments of its
`recipe.yaml`: they say where every value comes from and what an empty or absent file means, so none is guessed.
Follow that section too for any repo file it says init writes (such as a file that pins a toolchain version the
recipe needs): write it with the files of SKILL.md step 5 and name it in the PR, or ask; never leave it out without a
word. A value the section calls a question for the owner (such as a URL that would publish an account name) is asked
on its own, with no recommended answer, and only the owner settles it.

The helper installs each recipe once at `.factory/recipes/<recipe>/` (without its `tests/`) and renders its templates
per target to the paths in its `templates` list, under the deploy contract's rendering rules
(`core/reference/deploy-contract.md` in the source, `.factory/reference/deploy-contract.md` in a project). List the
recipe's `human_steps` and `secrets` (names only) in the PR's human steps.
