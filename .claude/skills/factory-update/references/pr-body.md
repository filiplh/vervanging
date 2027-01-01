# The update PR

Title: `chore: update factory <old> → <new>`. Write the body in the language the rules file sets for PR text. Most
of it is `<state>/summary.md`, pasted as it is apart from the rule texts you fill in; you add the parts it cannot know.

```markdown
Updates the factory core from <old> to <new> (<upstream>, commit <sha, when the source is a checkout>).

<What changed between the two versions, from SKILL.md step 2: the commit list and the breaking: lines, or, when no
full clone could be made, that no history could be read and why.>

Closes #<the issue for this update>

<summary.md as written by factory-update run: Core version, Core files, New factory.yaml keys, Human gates,
Rule texts that change (each row filled in, see Rule texts below), Proposed, not written, Installer notes and the
factory-install check output>

## Before you merge: the records
This pull request merges like any other, also when the owner merges it: first its review, the evidence record when a
check did not run in CI, and the gate record are on it, in that order (`.factory/reference/merge-gate.md`, step 6).
The owner's approval stands in for none of them, and a record written after the merge proves nothing. After a merge
without them, the merge gate can refuse every next pull request. Whoever runs the gate hands the person the merge
command once the records are there; until then, do not merge.

## Before you merge: agent-token mode
<When the update brings the broker's `gate-status` (the gate sets the commit status `factory/gate`; merge-gate.md
step 6, item 4) and the repo is in agent-token mode on (`factory-github mode` answers `on` from the root checkout):
"Before merging this update, give the agents' token the Commit statuses permission at Read and write, and install the
broker of the new version on the machine (the factory's agent token guide, \"Before an update that sets the gate's
status\"). Both are your steps. Without them, every gate after this merge posts its record and then stops with exit 1."
Otherwise: "Nothing: agent-token mode is off here." or "Nothing: the old core already sets the gate's status.">

## Local edits
<One line per edited core file and what the person decided: kept (with a link to the proposal or the upstream
draft), discarded (and where its content moved in the overlay, if it moved). "None." when there were none.>

## Proposals
<Each proposal in <state>/proposals/ (missing overlay files, rules sections, settings merges, kept files' new core
version, CI the repo did not take): the path and its diff, in a <details> block each. None of them is written by
the update; a person takes one into the PR or leaves it. "None." when there were none. When one is a settings merge,
say that until it is applied, doctor's `hooks` check fails.>

## Labels
<From step 5. Created: the names of the labels the update added, or "none". Kept: one line per `kept` label from the
dry run, with the project's and the factory's colour and description, as factory-install reported it, or "none".
Close with: "Existing labels keep the project's colour and description; name any you want changed to the factory's
values." Labels a person had changed with --use-factory: each `updated` line, old and new values.>

## Answers
<The values that rendered core files (CI workflows, deploy recipes' files), each with the file it was derived from.
Any answer the person gave because the files did not say, marked as such.>

## Own workflows
<The doctor's warning that the repo has its own workflows and `ci.external` is empty, copied from the `factory.yaml`
line of the doctor run (SKILL.md step 6) or from any of that check's detail lines, with or without a `warning:`
prefix (with two or more warnings only the first is on the result line, and the rest are unprefixed detail lines;
after a failure every warning is a `warning:` line), with the workflow names it lists. Add that the merge gate may
refuse PRs for their checks, that the fix is to list their jobs in `ci.external` (the factory repo's docs/factory-yaml.md › ci.external), and that it is a change to `factory.yaml`: the
project's own PR and a human gate. Write "None." only when the check ran and showed no such warning. When
`factory.yaml` did not parse, the question was not answered: write "Not checked: factory.yaml cannot be read.">

## Hosted CI
<The doctor's `hosted-ci` line (SKILL.md step 6), with the workflows it names. When it warns for a private or internal
repo, add: the factory's default for a private repo is local gates only, because the account's included Actions
minutes are shared by all its private repos and the merge gate already runs every required check locally; this
update kept the repo's triggers as they were; to switch `Factory CI` to manual runs, its lead sets `ci.hosted:
manual` in `factory.yaml` (a human gate, H4) and the next update or a re-run renders it; a workflow of the project's
own is changed in the project's own PR. Write "None." when the line is `ok`, and "Not checked: <its reason>" when it
is `n/a` or says not checked.>

## Needs the owner's OK
<Each of these that applies, one line each: the human-gate list changes; a process change (the summary's H4 line);
a new factory.yaml key whose default changes how this repo works; a new dependency or action (H2). "Nothing beyond
the normal review." when none applies.

The OK quoted here approves merging this update, either given for this PR or as a standing approval that covers
merging it (quote it with its date and what was asked). A standing approval covers no rule text the owner was not
shown: each row that asks something new still needs an answer to a question that showed it. A yes to opening the update
PR is not that approval: ask for the merge once "Rule texts that change" is complete, in a question that carries that
list (SKILL.md step 7). What resolves a gate is in human-gates.md › Resolved or not.>

## Acceptance criteria
- [ ] The copied core is version <new>, as the lock records: `factory-install check` prints `ok`, apart from kept files
- [ ] `factory-doctor` reports no failure on this branch, apart from checks a listed proposal fixes
- [ ] Every proposal is decided by a person: taken into this PR or left
- [ ] The repo's verify command passes on this branch
- [ ] Every row of "Rule texts that change" is described, and each row that asks something new links the owner's answer that showed it

## Checks run
<The commands you ran on this branch and their real output: factory-update check, factory-install check,
factory-doctor and the repo's verify command, all four every time.>
```

## Rule texts

`factory-update run` writes the "Rule texts that change" table from the files of the two versions; you fill in its
last two columns. A person approves a process change on what they were shown, so a rule missing here is not approved.

- **What it asks of people and agents now**: plain words for a reader who does not know the core. Say what someone must
  do, may do or may no longer do from now on, not which lines moved. A file with several changed rules gets one row
  per rule. A file that asks nothing new says so with the reason ("Nothing new: a link was corrected"). An example:
  "An agent may stop only a run it started itself, by its run id."
- **The owner's answer**: a link to the recorded answer that covers this row, "none yet" until there is one, or "not
  needed" for a row that asks nothing new. An answer covers a row only when its question showed that rule. A rule that
  was added, or whose meaning was corrected, after the question is asked again before the merge.
- Never delete a row the helper wrote. `TO FILL IN` left in the body means that the list is not complete.
- **Its acceptance criterion** holds the merge until the list is complete and answered. Tick it only when no
  cell is still `TO FILL IN` and every row has "not needed" or the link to an answer that approves it. With "None."
  under the heading, or only "not needed" rows, there is nothing to ask and you tick it. While a row says "none yet",
  or was answered with a no, it stays open. Never link an issue for its gap: the gate would then let the
  merge through. When a rule is added or corrected later, open it again until that row is answered.

Rules:

- The gate reads "Acceptance criteria" as a list only: the heading, then `- [ ]` or `- [x]` items with nothing between
  or after them but indented explanations. An intro line, a bold line or a second heading of that name inside the
  section makes the whole list unreadable. Put what you would say in "Checks run". Fill in the issue number and the
  `<new>` version; keep the rest as shown, and add a criterion only in the same form.
- Each criterion but the rule-text one, whose evidence is its table (Rule texts, above), has the step of SKILL.md
  that produces its evidence (the update's `factory-install check`, the doctor and verify item of its commit step, and
  the proposals), and you tick it only when that step ran and its output is in "Checks run". A person ticks the
  proposals criterion; with no proposals you tick it and write "None." under "Proposals". The doctor criterion is
  ticked when every failing check is named in a listed proposal that fixes it; its line then reads
  `- [x] ... apart from checks a listed proposal fixes: <check> (<proposal>)`.
- **A criterion left open** (a failing verify, or a doctor failure no proposal fixes; not the proposals criterion,
  which waits for the person's tick, nor the rule-text criterion, which waits for the owner's answers) has one
  rule, rule 5's: after the PR is open, create an issue for its gap and link it from that line
  (`- [ ] <criterion>: not met, see #<new issue>`). The gate accepts only an open issue created after the PR was opened,
  never an older one; edit the PR body to add the link.
- Never claim a check you did not run. A failed or skipped check is reported as such.
- "Before you merge: the records" goes in as it is, on every update PR. It describes the records in words; never quote
  one in the body (merge-gate.md › 6, Leave the records alone).
- Never merge it, and never set or clear labels to get it through. A person approves it.
- Keep the summary's tables as they are, apart from the rule texts you fill in; do not shorten the human-gate diff.
