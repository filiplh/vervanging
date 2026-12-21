# The install PR

Title: `chore: install factory <version>`. Branch: `chore/factory-install-<version>`. One PR per install; a re-run
with changes pushes to the open one and updates its body.

Fill in every section from what actually happened: the apply report, the label and status lines, the commands you
ran and their real output. Never claim a check you did not run.

**Human gates.** An install touches gates of the core's human-gate list (`.factory/reference/human-gates.md` in the
target after the apply), and its review files each one the body leaves without an approval. So the "Human gates"
section lists every gate this install touches, from what it actually installed (the apply report, `factory.yaml` and
the recipes it applied), one row per gate and item:

| What the install added | Gate | The owner approves |
| --- | --- | --- |
| The rules files and settings: `factory.yaml` (its `human_gates`, `licences` and `deploy` included), `AGENTS.md` or what it appended there, a `CLAUDE.md` that is more than a pointer, the role files and the review checklist. Always there | H4 | these rules and settings as written |
| A third-party tool the installed files run: each action in the CI workflows other than GitHub's own `actions/*` pinned to a full SHA (the standing exception), each deploy tool the core's workflows or a recipe run (name, version or commit, licence) | H2 | that tool at that version, under that licence |
| A deploy target or environment in `factory.yaml` › `deploy` | H6 | the target, its environments and when each deploys (`when`, `approve`) |
| The account and the secrets a deploy target needs (the recipe's account and secret names, never a value) | H3 | the account, who pays for it, and each secret by name |

Leave out a row whose gate the install does not touch. Never add a gate the install does not touch, and never mark a
row approved yourself: the Approval cell stays empty until the owner links their own comment (human-gates.md ›
Resolved or not). A row with an empty Approval cell is an open gate, and the PR waits for it.

```markdown
## What

Installs the agentic software factory, core <version>, in solo|team mode. After this merges, agents work from this
repo's issues through the factory's skills; you decide at the human gates.

Closes #<N> <the bootstrap issue, when there is one; otherwise leave this line out>

## Answers

| Setting | Value | From |
| --- | --- | --- |
| Languages of user-facing text | `xx`, `xx-YY` | detected in <where> / your answer |
| Mode | solo | your answer |
| Setup | `<command>` | detected in <where> |
| Verify | `<command>` | … |
| … one row per answer, including the ones taken as recommended without a question | | |

## Files

- **Overlay, now yours:** `factory.yaml`, `AGENTS.md`, `CLAUDE.md`, `.factory/roles/…`, `.factory/review-checklist.md`,
  `.github/pull_request_template.md`. The `<!-- fill in -->` comments in `AGENTS.md`, the role files and the
  checklist are yours to write; the factory works without them, but better with them.
- **Core, never edited here:** `.claude/skills/factory-*`, `.claude/agents/factory-*.md`, `.factory/` (bin,
  reference, runtime, defaults, recipes), `.github/workflows/factory-*.yml`. `.factory/core.lock` holds core
  <version>, the factory repo it comes from (<upstream>), and the hash of each of these <N> files; `factory-update`
  changes them in a PR.
- **Merged:** `.claude/settings.json`, `.codex/config.toml` (sandbox, permissions, hooks). <or, when the apply said
  `skipped .claude/settings.json`: "Not written: this core version has no sandbox templates. The hosts and caches the
  stack needs, for later: <the detected lists>.">
- **CI:** `.github/workflows/factory-*.yml` installed / proposed below, next to your own workflows / not written,
  because `ci.pr` is empty. <A private or internal repo with `ci.hosted: manual`: "Local gates only: `Factory CI`
  starts only by hand (`gh workflow run factory-ci.yml --ref <branch>`), never on a pull request, a push or a
  schedule. The merge gate runs the checks locally and posts the evidence; hosted runs would spend the minutes all
  private repos of the account share. To opt in, set `ci.hosted: pr` (and list checks in `ci.nightly` for a nightly)
  in a `factory.yaml` change (H4)." A private repo whose person opted in: "Hosted runs on every ready pull request,
  as you chose: about <N> minutes a day of the account's shared <M>.">
- `.agents/skills` → `.claude/skills`, so Codex finds the same skills.

## Kept, merged and proposed

Nothing that was here is overwritten. <or, on a fresh repo: "A new repo: nothing was here.">

- **Kept as they were:** <every `kept` line with its reason (the project's workflows, rules files, settings it could
  not merge, labels with the project's colours), every `differs` line, or "nothing">
- **Merged into your files:** <every `merged` line: what was appended to `AGENTS.md` or `CLAUDE.md` (every line of
  yours is unchanged; the PR diff shows the addition), and the settings merge>
- **Changed in your settings:** <every `replaced` or `kept` merge note, or "nothing">
- **Proposed, not applied:** <every `proposed` line; each diff in a collapsed block below, or "nothing">

<details><summary>Proposed: <path></summary>

```diff
<the diff from the proposals folder>
```

</details>

## On GitHub, already done

- Labels: <N created, M updated (names), K unchanged>.
- Labels kept with your colours or descriptions: <names, or "none">.
- Status issue: #<N> "Factory status", pinned / already there, left as it is / your issue #<N> adopted (labelled and
  pinned; title and body untouched).

## Human gates

This install touches the gates below. Approve each one with a comment on this PR, and put that comment's link in its
row; the PR merges only when every row has one.

| Gate | What this install adds | What you approve | Approval |
| --- | --- | --- | --- |
| H4 The rules or a settled decision | `factory.yaml`, `AGENTS.md` <written / appended>, `.factory/roles/…`, `.factory/review-checklist.md` | the rules and settings as written in this PR | <link to your comment> |
| H2 A new dependency | <action@sha # tag, or the deploy tool and version a recipe pins>, licence <licence> | that tool at that version | <link> |
| H6 A deploy that needs approval | deploy target `<name>`: <environments, and `when` / `approve` for each> | this target and how it deploys | <link> |
| H3 An account, a secret or money | <the account on the platform>; secrets `<NAME>`, … (names only) | the account, its cost, each secret by name | <link> |
| … one row per gate and item; leave out a row whose gate the install does not touch | | | |

## Human steps

- [ ] Review the answers above; change any of them in this PR.
- [ ] Approve each row in "Human gates" above with a comment on this PR, and link it there.
- [ ] Give the agents their own fine-grained token for this repo and set up the machine (the factory's agent token
      guide). Until then, agents use your own `gh` login. The token needs the Commit statuses permission at Read
      and write: the gate sets the commit status `factory/gate` after every gate record, with or without the branch
      rule below.
- [ ] <one line per deploy recipe human step or secret name, or remove this line>
- [ ] Merge this PR with the one-line command the agent gives you once the records are written, not with the merge
      button: the command merges nothing when the PR or the default branch moved. Nothing else changes until it is
      merged.
- [ ] After the merge, apply the branch rule below from your own terminal (H9), so that GitHub refuses any merge
      whose head the gate has not passed. <or, on a re-run where the ruleset exists: "The branch rule `factory gate`
      is already on the default branch.">

## The branch rule (yours to apply)

<from [branch-rule.md](branch-rule.md), every value filled in for this repo: what it blocks and what it does not
(and, in agent-token mode on, the token's Commit statuses permission), the one line that applies it, the check, the
undo, and the emergency bypass and how it is seen afterwards. Leave this section out on a re-run where the ruleset
exists.>

## Checks

- Head: <sha>
- `factory-install apply --dry-run` after the install: <"every line unchanged" or the lines>
- `factory-install check`: <its output>
- Verify: <ran `<command>` locally: result with counts / not run, because …>
- CI: the new `Factory CI` workflow runs on this PR once it is marked ready, if Actions is available for the account
  (with `ci.hosted: pr`). With `ci.hosted: manual` no hosted run starts: the checks above are the local evidence.
- Review: the standard tier's first review, on <spec> (no issue and no tier, so factory-init fixes it): <started as
  "Review PR #<P>" / waits, because no runtime could start it>.
```

Put the full apply report (the `--report` file) in a collapsed `<details>` block at the end.
