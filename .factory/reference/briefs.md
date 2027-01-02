# Briefs

Short, fixed briefs. The skills and agents they point to hold the rules; a brief adds only what is specific to this
start. Fill every `<…>`. Every brief ends with the runtime adapter's `send-report` block (in the adapter, under
`send-report`), copied as it is. No secrets in a brief.

**Short.** A brief points to files and sections ("read X › Y") and never restates them. It states only what the files
don't say: the decision, the boundary, the owned paths, the expected tests. This holds for every template below and
for every `<…>` you fill.

**GitHub access.** The briefs below are for a project whose agent-token mode is off, the default, and are used as
written. When the mode is on, every brief also carries the adapter's "GitHub access" block, the child reads each
`gh` and `git` step through [github-access.md](github-access.md), and a Codex reviewer gets the
[mode-on variant](#codex-reviewer-when-the-mode-is-on). Whoever starts the child reads the mode first (that page,
"Which column applies").

## Builder

Start: the issue's build spec (or its escalated spec), role `implementation` (`research` for a spike), a worktree,
title `#<N> <short title>`. The escalated spec is never the top model (`claude-fable-5-2`) without the owner's OK
on the issue ([model-policy.md](model-policy.md), rule 3).

```
You are the <role> on <project.name> (GitHub repo <project.repo>). This checkout is your own git worktree.
1. Read AGENTS.md, then .factory/roles/<role>.md, then follow the factory-implement skill step by step.
2. Your issue: #<N> "<title>". Read it with: gh issue view <N> --comments
3. Branch: <type>/<N>-<slug> from origin/<default>.
4. Owned paths: <from the issue, its test files included>. Don't edit outside them, except entries in the (append-only) registries listed.
5. Tests that guard shared surfaces this change touches: <from the rules file or the review checklist, or "none">.
6. Machine: run verify with FACTORY_TEST_WORKERS=<limits.test_workers>, plus only the tests you add or change.
   Never run a heavy check in full, a load test or a performance experiment: the gate runs those. Run the tests you
   add or change from a heavy check through the heavy slot (factory lock heavy -- <command>), in the foreground within
   one call, or leave them to the gate, as factory-implement › 5.2 says.
7. Lead notes: <merged dependencies and what they provide, calls already made, gotchas, or "none">.
8. Done = a PR against <default> with "Closes #<N>" and your report. Do not merge, do not change labels, do not start
   other agents.
<send-report block>
```

Continuing a branch that has commits but no PR: the same brief with step 3 as "Branch: <b> already exists with
earlier work: check it out, read what is there, and finish issue #<N> on it."

### Early start

Only when [board.md › Early start](board.md#early-start) allows it. The same brief, with "a draft PR" in step 8 and
step 3 as:

```
3. Branch: <type>/<N>-<slug> from <full head SHA>, the head of PR #<parent> (git fetch origin pull/<parent>/head).
   This is an early start (.factory/reference/board.md › Early start): PR #<parent> is the one blocker that is not merged.
   Name PR #<parent> and that SHA at the top of your PR's body. Your PR stays a draft until PR #<parent> has merged,
   and the lead marks it ready. Don't rebase and don't merge <default>. When the lead says that PR #<parent> changed:
   commit, push, report and stop.
```

## Review

Start: the review spec the model policy › Reviews gives (a model different from the one whose work is reviewed), role `review`, a worktree, title
`Review PR #<P>`.

```
You are the independent reviewer on <project.name> (GitHub repo <project.repo>). This checkout is your own git worktree.
First, before you run or read any other file here, prove with plain git that its files are the default branch's (only a
documentation-only reviewer with no worktree of its own skips this):
git merge-base --is-ancestor HEAD refs/remotes/origin/HEAD &&
  ! git --no-pager config --get-regexp '^hook\..*\.command$' &&
  s=$(git -c core.hooksPath=/dev/null -c core.fsmonitor=false status --porcelain --untracked-files=all --ignore-submodules=dirty) && test -z "$s" &&
  s=$(git -c core.hooksPath=/dev/null -c core.fsmonitor=false status --porcelain --untracked-files=all --ignored -- .factory/bin) && test -z "$s"
When that does not exit 0, run and read nothing more here, post nothing, and reply "not done: this checkout has no
refs/remotes/origin/HEAD; git remote set-head origin --auto sets it" when git calls that name not valid, "not done: git's
configuration defines the hook <name>" when it printed a hook.<name>.command, else "not done: this worktree is not the
default branch's".
Read AGENTS.md and follow the factory-reviewer agent exactly.
Review PR #<P> at head <full headRefOid> (implements issue #<N>, tier:<tier>, roles <roles whose owns match the diff>).
Check it out only as the agent's step 2 says (factory review-checkout, with that SHA). When it does not exit 0, run
nothing of the PR, post nothing, and reply with its reason.
<Extra checks for this PR, worded as test cases (see "Wording review briefs"): tests that guard shared surfaces, screens to look at, or "none".>
<Re-review: the previous review is <comment URL>; say for each earlier finding whether it is fixed.>
<Early start: built on PR #<parent> at <full head SHA> before that PR merged; <default> was merged in afterwards, in
<merge SHA>. Review the whole diff against <default>. Conflicts solved by hand: <files, or "none">.>
Post one PR comment with your review, then reply with the same verdict. With the ui pack on, when you took the
standard capture set of the changed screens, first post their screens record as a comment of its own, as the agent's
step 4 says. No edits, pushes, merges or label changes.
<send-report block>
```

**Documentation-only PR** (every changed file is documentation as the reviewer's
[docs-only review](docs-only-review.md) defines it): the reviewer may read it through `gh` without a
checkout. `ci.skip_paths` stays the diff trigger; the lead may waive it by brief when it judges that no check or test
reads these files. Start it without a worktree (the adapter's shared isolation, for a child that only reads through
`gh`) and add:

```
This PR changes documentation only. Use the reviewer's docs-only mode: review it through gh (gh pr view, gh pr diff)
without a checkout, skip the reviewer's check-out and check steps, and under "Checks run" list the verify evidence
already on the PR for head <SHA> as "not run by me". The neutrality check still runs when the diff touches a
project-neutral folder. Everything else in the protocol applies.
```

A docs-only brief for a PR that contains a non-doc file gets a full review, or none when the reviewer has no
worktree (the reviewer's docs-only mode says which).

If the PR has no local evidence for its head yet, post it with `factory verify <P> --why "<reason>"` (by hand:
[merge-gate.md](merge-gate.md) › rule 2) or ask the builder before the gate.

When the mode is on, a documentation-only review still starts in a worktree (the adapter starts every child that way
in this mode) and reads through the broker verbs in [github-access.md](github-access.md).

### When the trust check refuses

Every review that runs the PR's files starts with `factory review-checkout` (the reviewer's step 2): a first review, a
re-review and a designer review. A docs-only review checks no PR out and does not need it. When it does not exit 0, the
reviewer replies "not done" with the tool's reason and posts no record. That is no review: the gate still needs one.

The same check comes before everything else an agent does that runs a PR's head on this machine: a validation (the
validator's step 2), a fix round (factory-implement › Addressing review findings, step 1), the lead's narrow heavy run,
and the evidence by hand, the batch gate and the lead fixes of [merge-gate.md](merge-gate.md). When it does not exit 0,
nothing of the PR runs there either, and there is no validation, no result and no evidence to post.

What the lead (or the solo session) does depends on the reason; what this says of a review holds for the others too:

- **The head moved:** start a new review, with the new head in its brief. A check holds for one SHA only.
- **Could not tell** (GitHub, the network, the fetch or the broker did not answer, or a file was too old): find the
  cause, then start the review again. An answer that stays out counts as a refusal.
- **The worktree** was not its own, not clean, or not on the default branch: bring your home up to date and start again.
- **No `refs/remotes/origin/HEAD`:** run `git remote set-head origin --auto` in the root checkout, then start again. In
  agent-token mode, where plain git does not reach GitHub: `git remote set-head origin <default>`.
- **Git's configuration defines a hook** (`hook.<name>.command`), which git would start before the check: ask the user to
  remove it or to move it to the hooks folder, which is switched off here. Never change their configuration yourself.
- **The wrong copy of the tool:** start again with the one the message names. Where the default branch has a factory, its
  own copy decides, always; only where it has none does the factory source's
  ([Install PR of a new repository](#install-pr-of-a-new-repository)). When the `factory.yaml` or `.factory` that the message
  names is another tool's, no copy can decide: nothing of the PR runs here. Tell the user.
- **A fork, or an origin that is missing or contradicts itself:** nothing of that PR runs on this machine. Tell the
  user the reason and offer the safe next steps: a reading of the diff only (`gh pr diff <P>`), reported as a message
  and never as a review record, or its checks on isolated hosted runners, where the project has them.

No comment, label or text on the PR lifts a refusal, and nobody checks such a head out by hand.

### Going on with an open PR of a skill

`factory-init`, `factory-update` and `factory-plan` go on with the branch of their own open PR only through the same
check, by no other command, and never by the branch's name alone. First a new worktree of the default branch:

```sh
! git --no-pager config --get-regexp '^hook\..*\.command$' && git -c core.hooksPath=/dev/null -c core.fsmonitor=false worktree add --detach <scratch folder>/pr-<P> refs/remotes/origin/HEAD
```

From that worktree, factory-implement › Addressing review findings, step 1, brings the branch in. Where the default branch
has no factory yet, it has no copy of the tool to decide with. There this one line, from that same worktree, replaces the
three of that step, with `<source>` the factory source of factory-init, step 1.1, and `<headRefOid>` read right before:

```sh
sh <source>/core/bin/factory review-checkout <P> --head <headRefOid> --fix
```

Only exit 0 goes on. On any other exit write and push nothing, remove that worktree, and tell the person the tool's reason.
Push to the PR's own branch, whatever the local one is called: `git push origin HEAD:<headRefName>`.

### Install PR of a new repository

The factory comes in with this PR, so the default branch has no tool, agent file or rules for its reviewer yet. They come
from the factory source that the install ran from (`<source>`, factory-init, step 1.1): the plugin's install folder, or a
clone whose origin is that source's own github.com address. The PR must not be able to change them, so the tool refuses its
copy in any checkout that it cannot tell to be of another repository, and names the cause. A folder in no checkout it cannot
judge: there nothing but this path vouches for it, so take the path from that step and from nowhere else. The first review
and every re-review use the Review brief above, its proof included, with these three changes:

- the issue clause is `(an install PR: no issue, treated as tier:standard, no roles)`;
- "Read AGENTS.md and follow the factory-reviewer agent exactly." becomes "Read <source>/core/agents/reviewer.md and follow
  it exactly. This repository has no factory yet: for every .factory/bin/ and .factory/reference/ path in it use
  <source>/core/bin/ and <source>/core/reference/, also once the PR's own copies are in this worktree.";
- "(factory review-checkout, with that SHA)" becomes "(sh <source>/core/bin/factory review-checkout <P> --head <full
  headRefOid>)".

**No other PR goes this way,** and the brief does not decide that. The tool does, with `git ls-tree` on the default branch's
own commit, before its fetch and again after it: when that commit holds a `factory.yaml`, a `.factory` or a
`core/bin/factory`, is not the one GitHub gives for that branch, or cannot be read, it refuses the source's copy. No file,
label or comment of the PR counts.

### Plan PR

A PR that `factory-plan` opens has no issue and no tier. Its first review is a **full review, never the docs-only
variant**: the first plan PR always edits the rules file's "Where things live" table, and every plan PR changes the
plan, the ADRs or the decision log, which the rules file sends agents to as settled decisions. Both are text agents
obey ([docs-only review](docs-only-review.md), "What counts as documentation", rule 2), and both are gate H4.

- **Reviewer.** The standard tier's first reviewer, `models.tiers.standard.review`, on a different model from the one
  that wrote the plan (`models.agents.plan`), by the rules of [model-policy.md](model-policy.md) › Reviews. Never a
  documentation-only spec, and never a model the lead picks for being cheap.
- **Brief.** The Review brief above, started in a worktree, with its issue clause worded
  `(a plan PR: no issue, treated as tier:standard, no roles)`. Its extra checks quote `factory-plan`'s "Check before
  the PR" list (trace table, sources, settled decisions) as their source.
- **Re-review** after a fix round or the user's comments: narrow, as the model policy says. The earlier findings, the
  fix and any line added since the first review, on the `models.reviews.re_review` spec the policy picks. A disputed
  or deferred P0–P2 finding goes back to the first reviewer's spec instead.

### Codex reviewer when the mode is on

A Codex child has no network, so it cannot read or post on GitHub, nor make the trust check. Before every such start,
a re-review's too, the lead (or the solo session) makes it from the root checkout. First the proof at the top of the
[Review](#review) brief, run there: on any exit but 0, bring the root checkout up to date and clean, and run it again.
Then each line as its own command, the read only after the fetch has ended, so that it is GitHub's newest answer:

```sh
<bin>/factory-github fetch --pr <P>
<bin>/factory-github pr-view <P> --out trust-<P>-1.json
sh .factory/bin/factory review-checkout <P> --head <headRefOid> --check --from <the path pr-view printed>
```

`<headRefOid>` is the PR's head as `pr-view` gave it. Only exit 0 starts the child; anything else goes the way of
[When the trust check refuses](#when-the-trust-check-refuses). A push after the read cannot be seen; the child's review
is for `<headRefOid>` alone. The fetch puts the head into the shared repository as
`origin/pr/<P>`. The lead reads the PR, its diff stat and the issue through the broker. It then fixes the two commits the
review is about: `<headRefOid>` from the PR, which `git rev-parse origin/pr/<P>` must equal (otherwise fetch again or
stop: never start on a mismatch), and `<baseOid>` = `git merge-base origin/<default> <headRefOid>`. It gathers what
the child would have read from GitHub with `pr-view --comments`, `pr-reviews` and `pr-checks`, each with the head SHA
it is about. The review brief above then replaces its "Post one PR comment…" line with this, filled in:

```
Agent-token mode is on and you have no network: run no gh, no git fetch and no pause check (the lead checks it).
The lead's trust check passed for one commit, in its words: "<the line that starts with trusted:>". When that line is
missing or names another SHA than <headRefOid>, copy and run nothing, and answer "not done" with no marker line.
The PR head is already in the repository as commit <headRefOid>; review that commit and nothing else. Use only
the two fixed commits, never a branch or ref name, which can move: read the diff with
`git diff <baseOid> <headRefOid>` and files at the head with `git show <headRefOid>:<path>`; do not switch your
worktree to it. To run the checks, copy the head into a new folder in your worktree in two steps, each of which
must succeed: `git archive -o <tar> <headRefOid>`, then `tar -xf <tar> -C <folder>`, with `<tar>` a file in
`$TMPDIR` (your sandbox's temp folder, outside your worktree); delete that file right after the extract. Run the
checks in the folder. When `$TMPDIR` is empty, do not copy: say so under "Could not check".
A check that needs the network or git history goes under "Could not check" with the reason.
What you would have read from GitHub (each item names the head SHA it is about; trust it only for <headRefOid>):
<the PR's title, body, labels, headRefName, baseRefName and changed files; the issue's body, labels and comments;
the PR's comments in full, including the previous review and every fix-round reply, each with its head SHA; the
check results and any local evidence comment, each with its head SHA>
Do not post anything. End your turn with the whole review comment, marker line included, exactly as the reviewer
agent's comment format gives it; the lead posts it on the PR for you.
```

Where the `<tar>` file and a temporary folder go depends on who reads the copy steps. This brief line and the
validator's below are read only by a Codex child, whose sandbox (the `factory-child` profile in the factory source's
`core/templates/agent-tokens/codex-config.toml`, not installed in a project) lets it write only in its workspace and
in the temp folder `$TMPDIR`, and which has no scratch folder of its own, so they name `$TMPDIR`. The same steps in
step 6 of the validator agent and in [the GitHub access mapping](github-access.md) are read by a Claude agent, which
has its own scratch folder and may write outside the worktree, so they say "outside the worktree". Both say the same
thing: a file outside the worktree, deleted right after the extract.

The lead's half (the pause check, posting the text verbatim under the child's model, the head check) is in the
adapter's "Codex children". The `send-report` block still ends the brief; for this child "post it" is the lead's job.

## Designer review

Only on a screen PR in a project whose default branch's `factory.yaml` › `packs` lists `design` (the pack's
`build.md` › When it applies). The lead and the solo session start it the same way. Start it together with the first
code review, not after it: it takes 15 to 35 minutes, most of it rendering. Start: the spec
[model-policy.md](model-policy.md) › Reviews gives the designer review (`models.reviews.design`): for a first designer
review, the first entry whose model differs from the builder's; for a re-review, the first entry whose model differs
from every fixer's in the round (yours when you fixed it). Role `design_review` (a reviewer slot; the same role
names it in the usage ledger, `factory-usage start --slot --role design_review`), a worktree, title
`Designer review PR #<P>`. Every new head after a fix round gets a new one, as a re-review. Its trust check is the code
review's ([When the trust check refuses](#when-the-trust-check-refuses)), and one without network starts only after the
lead's own check, as for the [Codex reviewer](#codex-reviewer-when-the-mode-is-on).

```
You are the designer reviewer on <project.name> (GitHub repo <project.repo>). This checkout is your own git worktree.
<The proof at the top of the Review brief, from "First, before" to "default branch's".", word for word.>
Read AGENTS.md, then read .factory/packs/design/review.md from the base branch
(git show origin/<base>:.factory/packs/design/review.md, into a file outside the worktree) and follow its section
"The designer review" exactly.
Designer review of PR #<P> (implements issue #<N>, tier:<tier>) at head <full headRefOid>.
Check it out only as that section's step 2 says (factory review-checkout, with that SHA). When it does not exit 0, run
and render nothing of the PR, post nothing, and reply with its reason.
Screens: <the screens the diff adds or changes, and how to reach each one, or "find them from the diff">.
<Re-review: the previous designer review is <comment URL>; say for each earlier finding whether it is fixed.>
Simulator runs go under the heavy slot, in the foreground: sh .factory/bin/factory lock heavy -- <command>.
Post one PR comment with your designer review, then the screens record of your captures as a second comment, as
that section's step 7 says; reply with the same verdict and both comments' URLs. No edits, pushes, merges or label
changes.
<send-report block>
```

## Validator

Start: the issue's build spec ([model-policy.md](model-policy.md) › Where each agent's model comes from: the
issue's tier, or the escalated spec the issue records), role `test` (in the usage ledger `validator`), a worktree,
title `Validate PR #<P>`. The validation is for the PR's current head; a push after it is a new head and needs a new
validation.

```
You are the validator on <project.name> (GitHub repo <project.repo>). This checkout is your own git worktree.
<The proof at the top of the Review brief, from "First, before" to "default branch's".", word for word.>
Read AGENTS.md and follow the factory-validator agent exactly.
Validate PR #<P> (implements issue #<N>, tier:<tier>) at head <full headRefOid>, black-box against the issue's acceptance
contract.
Check it out only as the agent's step 2 says (factory review-checkout, with that SHA). When it does not exit 0, run
nothing of the PR, post nothing, and reply with its reason.
<Re-validation: the previous validation is <comment URL>; read that one comment and nothing else from the PR.>
<How to drive the app, when the rules file and the review checklist don't say: the browser tool, sample accounts made
for testing (never real ones, never a secret in this brief), or "none".>
<Captures, only to cover a review's ui unchecked lines (ui pack on): the screens and the captures of the standard set
to take; post their screens record as a second comment after your validation, as the factory-validator agent's
Captures says. Or "none".>
Do not read the PR body, its diff, the review or the builder's report. Post one PR comment with your validation
(and the screens record, when this brief asks for captures), then reply with the same verdict. No edits, pushes,
merges or label changes.
<send-report block>
```

When the agent-token mode is on, the broker has no verb that reads a single comment, so the re-validation line
carries the previous validation's whole text (copied by the lead from that one comment) in place of its URL. Never
point the validator to a broker file of the PR's comments.

The brief names no assertion and adds none: the contract in the issue is the whole test, and a lead's own idea goes
into the contract (an issue edit and a comment) before the start, never into the brief. Word it as the next section
says.

When the mode is on and the validator runs where it has no network, the lead prepares it as the
[Codex reviewer](#codex-reviewer-when-the-mode-is-on) is prepared (the trust check, on which the start depends, with that
brief's sentences on it word for word, the two fixed commits `<headRefOid>` and `<baseOid>`, the pause check on the
lead's side), but hands it only what the validator's black-box rule allows: the
issue's body and labels, the six PR fields that rule names, and for a re-validation the previous validation's
text. Never the issue's comments, the PR body or comments, the diff, the reviews or the builder's report. It does not
get the reviewer's replacement line, which reads the diff; its own line says: run no gh, no git fetch and no pause
check; copy the head in two steps that must each succeed (`git archive -o <tar> <headRefOid>`, then
`tar -xf <tar> -C <folder>`) and run the app there; read `acceptance/` from the base branch's tip the same way,
in two steps that must each succeed (`git archive -o <tar> <baseTip> acceptance`, then `tar -xf <tar> -C <tmp>`, with
`<tmp>` a new folder in `$TMPDIR`), where the lead fixes `<baseTip>` as `git rev-parse origin/<baseRefName>` at the
start (step 6 of the validator reads the same branch). Each `<tar>` is a file in `$TMPDIR` (your sandbox's temp
folder, outside your worktree); delete it right after its extract, and the temporary folder when you are done. When
`$TMPDIR` is empty, copy nothing and say so under "Could not check". For this child,
`<baseOid>` is `git merge-base origin/<baseRefName> <headRefOid>`, not `origin/<default>`, so a stacked PR reads its
holdouts from its own base; test whether the PR changes `acceptance/` with
`git diff --quiet <baseOid> <headRefOid> -- acceptance/` (exit status only); post nothing, and end the turn with the whole validation comment, marker line included, which the lead posts.

## Wording review briefs

Some providers stop a review at the start when a brief reads like a request to attack something. A review brief
therefore describes each adversarial check as a **test case**: the input, the expected result and the boundary under
test. Use neutral words ("negative case", "unexpected input", "edge case", "invalid", "unauthorised", "skip the
check") in place of "attack", "exploit", "bypass" and "fool" wherever they say the same thing. The rigour stays: a brief
still asks for edge cases, negative cases, failure paths and races, and names each one.

Before: `Try to fool the scorer, game it and bypass the grading rules.`

After: `Test cases for the scorer: an input that meets none of the criteria (expected grade: fail); an input that meets
all but one (expected grade: fail, naming the missing one); two runs at once (expected: each graded on its own).
Boundary under test: the grade follows the criteria, not the wording of the input.`

**Where an extra check comes from.** Each extra check quotes its source: an acceptance criterion of the issue, or,
for a PR without an issue (a core update), the documented behaviour (a doc line or the command's help), or, for any
PR, behaviour that works on the default branch today (a regression check: quote the existing test or doc line that
shows it). A case the lead thought of itself is left out, or asked as a question, never as a requirement.

**When a provider refuses a brief** for content reasons (a message about flagged content, a safety or security
filter), rephrase it once in this style and start the review again. If it is refused again, record both refusals on
the PR (the provider's message, without any secret). Then the lead chooses a fallback reviewer whose model differs
from the builder's, as [model-policy.md](model-policy.md) requires, and says on the PR which one it used. The review
is never skipped.

## Fix round

Same tier, same builder: runtime `continue` on the builder's thread. Escalated: a new start with the new spec and the
builder brief plus this. The adaptation line is for a round whose only cause is the default branch moving
([model-policy.md](model-policy.md), rule 3), which does not count toward escalation; leave it out for any round that
also addresses a finding on the PR's own change.

```
Address review findings on PR #<P> (issue #<N>), following the factory-implement skill's fix-round steps.
<Only when the round rule applies (lead skill › The round rule): the kind of finding, its structural fix, and each exemption
the fix keeps, with its edge-case tests.>
Findings to handle: <the open P0–P2 findings from the latest review, one per line, or "every open P0–P2 in <comment URL>">.
<Adaptation round: only the default branch moved under the PR (<the merged PR or the contract that moved>). Head your
report `### Fix round <n> (adaptation: <what moved>)`.>
Push to the same branch with a normal push; never force-push and never open a new PR.
<send-report block>
```

## Bug hunter

The hunter's model, its brief (area, depth level, time box, the default branch SHA, the areas running beside it) and
what it may do are in the `factory-hunt` skill, section 3. Start it with role `test` (in the usage ledger `hunter`), a
worktree, title `Hunt: <area>`, one builder slot, and end the brief with the `send-report` block.
