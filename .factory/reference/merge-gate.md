# The merge gate by hand

The factory's merge gate rules (the `factory.yaml` schema, in the factory repo's `docs/factory-yaml.md`, "Merge gate rules"), and how to check each one with `gh`
and `git`. Stop at the first rule that fails, say which and why, and do not merge.

Contents:

- [1. Up to date, and the default branch green](#1-up-to-date-and-the-default-branch-green), with
  [the install and plan pull requests](#the-install-and-plan-pull-requests)
- [2. Required checks on the current head](#2-required-checks-on-the-current-head), with [the batch gate](#the-batch-gate)
- [3. The latest review](#3-the-latest-review), with [the designer review](#the-designer-review),
  [rendered evidence](#rendered-evidence) and [outside findings after a clean review](#outside-findings-after-a-clean-review)
- [4. The validator](#4-the-validator)
- [5. Human gates and acceptance](#5-human-gates-and-acceptance)
- [6. The records, then the merge](#6-the-records-then-the-merge)
- [After a merge that changes the release checker](#after-a-merge-that-changes-the-release-checker)
- [Lead fixes](#lead-fixes)

**The tool does most of it.** `factory gate <P>` checks rules 1 to 5 on the head and prints pass, or each rule that
fails or cannot be judged and why; `factory gate <P> --record` then writes the gate record of
[step 6](#6-the-records-then-the-merge) (items 3 and 4), reads it back and sets the gate's commit status on the head
(item 4). When the record cannot be posted or does not read back, it exits non-zero and says so after its `pass`: do not
merge, rerun it; that is never a case for the hand gate. `factory verify <P> --why "<reason>"` runs the required
checks on a clean tree of the head and posts the local evidence of [rule 2](#2-required-checks-on-the-current-head)
(item 2). Updating the branch (rule 1), the batch gate and the merge itself (item 5) stay yours. A rule the tool finds
failing (exit 2) blocks the merge. Check by hand, with the steps below, only where it cannot run or judge, and say
which case applies:

- the checkout has no `factory.yaml`;
- agent-token mode is on and the broker is older than its commit verbs (`commit-pulls` and the others in
  [github-access.md](github-access.md)): the gate cannot tell rule 1 between nightlies there. With a current broker it
  proves the tip's own merge through them, as with agent-token mode off;
- a [batch gate](#the-batch-gate): the tool accepts evidence only for the head it names;
- the fix for a red nightly, or for a red `ci.external` job on the default branch
  ([rule 1](#1-up-to-date-and-the-default-branch-green)): the tool fails rule 1 for it too;
- a PR that changes the check lists, so that the tool fails [rule 2](#2-required-checks-on-the-current-head) for it:
  its head no longer has a `commands.checks` entry that rule 2 holds it to (one the default branch's `factory.yaml`
  selects, "Which checks", or names in `covered_by`); it takes out a job `ci.external` lists, or its workflow (the
  table of "CI state per check"); or it adds `covered_by`, or adds a job to an entry that has it, while GitHub refuses
  that job ("`covered_by`: a refused job covered by factory checks");
- the install pull request of `factory-init` and a plan pull request of `factory-plan`: one that closes no issue
  fails rules 4 and 5 in the tool for that alone, and the install pull request's tip on a new repository has no
  `factory.yaml` and no release checker, so the tool refuses it
  ([The install and plan pull requests](#the-install-and-plan-pull-requests));
- with `ci.nightly` empty, the next pull request after any pull request whose merge does not prove, whatever the reason
  ([Merged without the records](#merged-without-the-records)).

A failed read (exit 1 for another reason) is fixed and run again, not gated by hand.

`<repo>` is `project.repo`, `<default>` the default branch, `<P>` the PR, `<N>` its issue.

**GitHub access.** Every `gh` and `git` command on this page is for a project whose agent-token mode is off, the
default, and runs as written. When the mode is on, each one has its broker verb in
[github-access.md](github-access.md); the merge itself is then `pr-merge` with the head this gate checked.

```sh
gh pr view <P> -R <repo> --json number,headRefName,headRefOid,baseRefName,isDraft,mergeable,mergeStateStatus,labels,files
```

A draft PR fails at once: its CI run skips every job. Mark it ready (`gh pr ready <P>`) when the work is complete,
which starts the real checks.

## 1. Up to date, and the default branch green

**Up to date:** `git fetch origin` and `git merge-base --is-ancestor origin/<default> <headRefOid>`. If not:

1. Update the branch with a merge, never a rebase or a force-push: `gh pr update-branch <P> -R <repo>`, or in a
   temporary worktree (made as for [Lead fixes](#lead-fixes), trust check included) `git merge origin/<default>` and a
   normal push. A conflict goes back to the builder
   (fix-round brief: "merge origin/<default> into the branch and resolve the conflicts"), except a conflict in a
   version file's `version` line alone: resolve it yourself, setting that line to a version higher than both sides'
   and touching nothing else, then `git add` and `git commit --no-edit` (item 3). When the merge is clean but the
   version must still go up (both sides made the same bump), raise it the same way inside the merge commit:
   `git merge --no-commit origin/<default>`, edit only that line, `git add`, `git commit --no-edit`. When the default
   branch has not moved since the head last caught up, so there is nothing to merge, but the version must still go
   up, commit only the version line on the head, as one commit of its own, and push it normally; the review carries
   over (item 3).
2. The head changed, so everything below is judged again on the new head. Evidence counts for it only when the
   tree it names is the new head's tree (`git rev-parse <headRefOid>^{tree}`), as after a
   [batch gate](#the-batch-gate); otherwise run the required local checks again and post new evidence.
3. A clean merge of the default branch keeps the review, and so does a merge that differs from git's own only in a
   version file's `version` line, set higher than both sides' (with or without a conflict there). When the default branch
   has not moved and the version must still go up, the raise may instead be one commit of its own, directly on the
   reviewed head, changing only a version file's `version` line to a version higher than the reviewed head's and the
   default branch's; merges of the default branch as above may follow it, and any other commit after the review needs a
   re-review. A merge with any other conflict resolution, or with any other edit of its own, needs a re-review. Which merges count is the
   [deploy contract](deploy-contract.md)'s rule (rule 2, link 5: a review carries over clean merges of the default
   branch, and that one version change), and the release checks it. The new head's evidence still follows item 2:
   its exact tree.

**Default branch green** means one of:

- the latest nightly run on the default branch is green and ran on the current tip, or only commits that `ci.skip_paths`
  covers came after it (a nightly that skipped because nothing changed counts for the commit it names). In agent-token
  mode on, `factory gate` does not take the `ci.skip_paths` part: only a nightly on the tip itself counts there, and
  otherwise the tip's own merge is proved;
- the tip's own merge proves under the release checker: exactly one pull request was merged as the tip, and its
  records of [step 6](#6-the-records-then-the-merge) (the review, the evidence record when the gate record cites one,
  and the gate record for its final head, in that order before the merge), the checks they relied on and every marker
  since hold as the release reads them. `factory gate` reads this only when no nightly shows the tip green: no
  finished nightly, `ci.nightly` empty, or a green nightly older than the tip with more than `ci.skip_paths` since (in
  agent-token mode on, any nightly that is not on the tip itself). It uses `<B>`'s copy of the checker (step 6, "Which
  checker judges"); by hand, run that copy as step 6 says, with `--from` the tip's first parent and `--to` the tip: no
  output means it proves.

Nothing else shows the tip green; no record of local evidence on the tip counts. A tip that no pull request merged
(a new repository's first commit, a direct push), and one whose merge does not prove, are not shown green: rule 1
then fails for every pull request until a nightly passes on the tip or a merge leaves a tip that proves. So every merge
carries the records of step 6, the install and plan pull requests included
([The install and plan pull requests](#the-install-and-plan-pull-requests)).

With `ci.external` set, the default branch is green only if, in addition, no listed job is red in the latest finished
run of its workflow on the default branch (the query is in [board.md](board.md#ci-on-the-default-branch)). A listed
job is red there unless it succeeded, with three exceptions:

- a job Actions refused is not red (rule 2, "Refused is not red");
- a job skipped by its own `if:` is not run, and not red. That holds only when the job has an `if:` of its own in the
  workflow file at the commit the run ran on, and every job it `needs:`, directly or through another, succeeded in
  that run;
- a job skipped only because GitHub refused jobs it needs is not run, and not red, as a refused job itself is. That
  holds only when, of every job it `needs:` in that workflow file, directly or through another, each one that did not
  succeed in that run was refused by GitHub ("Refused is not red", read as for the listed job) or was itself skipped
  while a job it needs did not succeed (the same test, one level up), and at least one was refused. A refusal there
  that cannot be read, or a `needs:` chain the file does not resolve (a job it does not define, a name that is an
  expression, a malformed `needs:`, a cycle), makes the skip "cannot tell" (`factory gate` exit 1), never not red. Every branch of the
  chain is read, so a red one anywhere in it, or anything else red, wins over that, whatever the order.

A job skipped because a job it needs ran and failed, was cancelled or timed out, or was skipped though every job it
needs succeeded, is red, and so is a skip whose cause the file does not show.

Every other conclusion (`failure`, `cancelled`, `timed_out`, `neutral`, any other skip) is red. A red listed job makes
the default branch red, whatever the nightly or the evidence says, until a later run of that workflow on the default
branch has it green. A listed workflow with **no finished run** on the default branch shows nothing about its jobs
there: the default branch is not green, and `factory gate` cannot tell rule 1 (exit 1) unless something else is red.
That is not a case for the hand gate, which cannot show those jobs green either: start the workflow on the default
branch where its triggers allow it (`gh workflow run "<workflow>" -R <repo> --ref <default>`) and gate again once that
run has finished. Jobs the list leaves out are not read, whatever their conclusion.

**A red latest nightly blocks every merge.** When the latest finished nightly on the default branch failed, timed
out, was cancelled, or skipped with no earlier nightly that passed on the same commit to back it, the default branch
is red, even when the tip's own merge proves green: that merge was gated before
the nightly ran, and the nightly is the later proof. `factory gate` then fails rule 1 (exit 2) and does not read the
tip's merge. Stop merging (factory-lead › Default branch red). The default branch is green again only when a later
nightly passes on the tip, or skips on a commit an earlier nightly passed on.

**The fix for a red nightly** is the one PR that merges while the default branch is red, and it goes through the
hand gate, since `factory gate` fails rule 1 for it too. It is the PR that closes the `incident:red-branch` issue,
up to date with the tip, and `factory gate <P>` passes every rule but rule 1, which fails for the red nightly alone.
In place of "default branch green", every check in `ci.nightly` (of the tip's `factory.yaml` and of the head's)
passes on its head: a manual nightly on its branch
(`gh workflow run factory-nightly.yml -R <repo> --ref <headRefName>`) that passed on exactly `<headRefOid>`, or local
evidence for each `ci.nightly` check on the head's tree. A nightly on another branch never counts as the default
branch's. Write the records of [step 6](#6-the-records-then-the-merge) by hand (`--record` refuses while a rule
fails). After the merge, start the nightly on the default branch
(`gh workflow run factory-nightly.yml -R <repo> --ref <default>`) and merge nothing else until it passes on the tip.

**The fix for a red `ci.external` job** on the default branch merges the same way: the red listed job blocks its own
fix by rule 1 too, so it is the one PR that merges while that job is red, and it goes through the hand gate. It is
the PR that closes the `incident:red-branch` issue, up to date with the tip, and `factory gate <P>` passes every rule
but rule 1, which fails for that red listed job alone. The gate stops reading rule 1 at a red listed job, so check
the rest of it by hand: the head is up to date and the latest nightly is not red (when it is, the PR must also be that
nightly's fix and follow its route too). Rule 2 already holds the head to every listed job, so the
fix's own run of that job passed on its head (or local evidence covers it there). Write the records of
[step 6](#6-the-records-then-the-merge) by hand (`--record` refuses while a rule fails). After the merge, the job's
workflow runs on the default branch (its own triggers, or
`gh workflow run "<workflow>" -R <repo> --ref <default>` where they allow it), and nothing else merges until a
finished run of that workflow on the default branch has the job green.

Between nightlies, the gate keeps the default branch green by construction: every merge ran its checks on a head up
to date with it, and a squash of an up-to-date head leaves exactly the tested tree. Do not run an extra full check on
the default branch after every merge. With `ci.nightly` empty, or while CI is refused, the tip's own merge, proved
under the release checker, is the green signal. That proof sets no deploy job aside: a deploy recipe's job on the
merged pull request's head that was still running at its gate record or merge, or failed after the gate record,
leaves the tip not shown green until a nightly passes on it or, with `ci.nightly` empty, until the way out of
[Merged without the records](#merged-without-the-records) is taken.

### The install and plan pull requests

The install pull request of `factory-init` and each plan pull request of `factory-plan` merge through the hand gate:
rules 1 to 3 as the tool judges them (by hand where it cannot), rules 4 and 5 as below, then the records of
[step 6](#6-the-records-then-the-merge), written by hand in its order and its exact form, before anyone merges. The
person who merges uses step 6, item 5's command for a person ("When a person merges"), filled in for that exact head
and base, which refuses when either moved. These
records are what keep the default branch provable: the next pull request's rule 1 proves the tip they leave, so the
first pull request an agent builds on a new project passes rule 1 with `factory gate`, whether or not `ci.nightly`
is set, as long as no nightly is red.

Rules 4 and 5 depend on whether the pull request closes an issue:

- **It closes no issue** (every plan pull request, and an install pull request with no bootstrap issue): `factory
  gate` fails rules 4 and 5 for that alone. For such a pull request only, rule 4 does not apply (no issue, so no
  acceptance contract), and rule 5 by hand is: no H1 label on the pull request, and the latest review has `human=0`,
  which for a plan pull request comes only after the user's H4 approval is linked.
- **It closes an issue** (`factory-init` closes the bootstrap issue when there is one): every check of rules 4 and 5
  holds for that issue as those rules state them, nothing waived: its acceptance contract and a validation record
  that passed on the head (rule 4); no H1 label (`agent:human`, `status:needs-human`) on the pull request or on the
  issue, the latest review with `human=0`, and each acceptance criterion met or its gap in a new issue or its planned
  exit ticket (rule 5). By
  hand while `factory gate` cannot run (the bootstrap below), with `factory gate` once it can (a re-run of the
  install).

Either way, read the labels again right before the gate record: an H1 label set after the clean review, on the pull
request or on an issue it closes, blocks the merge.

**Rule 1 by hand where no tip can show the default branch green.** Two cases below name this rule: the install
pull request on a new repository, and, with `ci.nightly` empty, the next pull request after any pull request
whose merge does not prove, whatever the reason. In place of "default branch green", rule 1 by hand then holds only
when all of these hold: the head is up to date with the tip; every check the head's `factory.yaml` defines (`verify`, and every
`commands.checks` entry whose `gate` is not `false`, whatever its `when` selects) passed on the head, in CI or locally
on the head's tree, with each command and its real output on the pull request; and the rest of rule 1 holds, each
part judged on its own: the latest finished nightly on the default branch, if there is one, is not red, and every
job that `ci.external` lists (in the tip's `factory.yaml` and in the head's) is shown not red in the latest finished
run of its workflow on the default branch, as rule 1 reads it. A listed job that is red, a listed workflow with no
finished run on the default branch, and a run, a refusal or a `needs:` chain that cannot be read each stop the hand
gate there, as they stop `factory gate`: no hand gate shows those jobs green. In the bootstrap alone, a listed
workflow whose file the install pull request itself adds, which no run on the default branch can have used yet, is
left to rule 2, which holds the head to its listed jobs. The head holds the tip's whole content, so a head that
passes all of this is the merged result, tested.

**The install pull request on a new repository** is the bootstrap. The tip is the repository's first commit, which no
pull request merged (or, on an existing repository, a commit merged before the factory was installed), and it has
no `factory.yaml` and no release checker, so `factory gate` refuses to judge (exit 3, step 6, "Which checker judges")
and nothing on the tip says which checks it has. For this pull request alone (its tip has no `factory.yaml`), rule 1
is the rule by hand above. `factory verify <P>` posts the evidence record for the checks it selects; post each other
check's command and its real output yourself. Rules 2 to 5 and step 6 by hand as above. After the merge `<M>`, prove
it as step 6 says with `<M>`'s copy of the checker, since `<B>` has none.

**A plan pull request**: the tip is the install pull request's merge, or an earlier plan's. `factory gate <P>` judges
rules 1 to 3; rule 1 passes when that merge carried its records. Write the records of step 6 by hand (`--record`
refuses while a rule fails), then prove the merge as step 6 says.

#### Merged without the records

This is the way out for every tip whose own merge does not prove, whatever the reason and whatever the pull request was
(an install, a plan, an update by `factory-update` or any other). `factory gate` then fails rule 1 for every pull
request ("its own merge does not prove under factory-release-check", with the reason). Either the merge is without its
records, or it has them and they do not hold: a check failed after the gate record, say, the default branch moved
before the merge, or a later marker contradicts a record. The records cannot be added afterwards: one written
after the merge never proves. Nor does a gate record for another head than the one merged, or a record edited after it
was posted: such a merge is without its records too ([step 6](#6-the-records-then-the-merge)). What follows is for a tip
that is already there, never leave to merge without the records or on records that no longer hold.

Some reasons can still clear, and the tip then proves after all: a check started after the merge finishes green, the
pull request's commits can be fetched again, or a marker that is not a real result is edited or deleted
([deploy contract](deploy-contract.md), rule 2). Gate again then.

**An open problem is never passed over.** A problem that the merge left on the default branch, or that showed up after
it (a check that failed, a review finding or a human gate still open), is dealt with first, or by the pull request that
goes through: the cause of the failure is fixed or shown to be gone, the finding is fixed or shown not to hold, the
human gate is approved or its change is undone. This holds on both routes below, and also for a problem you know of
that the reason does not name: the checker prints only the first reason it meets.

With `ci.nightly` set, start the nightly on the default branch (`gh workflow run factory-nightly.yml -R <repo> --ref
<default>`) and gate again once it has passed on the tip. With `ci.nightly` empty, the next pull request goes through
the hand gate, only when `factory gate <P>` passes every rule but rule 1 and rule 1 fails only because the tip does
not prove. When rule 1's output also says that a job `ci.external` lists is red, or that whether one is red cannot
be told (a workflow with no finished run on the default branch, a run or a refusal that cannot be read), stop: the
rule by hand above refuses it too, so get that workflow a finished run on the default branch and gate again. Rule 1
for that pull request is the rule by hand above. Its records, written by hand, leave a tip that proves.

## 2. Required checks on the current head

**Which checks:** `verify`, plus every `commands.checks` entry whose `gate` is not `false` and whose `when` selects a
changed file (ordered globs, last match wins; no `when` means every change), read from the head's `factory.yaml` and
from the default branch's: a check the default branch's selects and the head's does not is still required, so a PR
that takes an entry out, narrows its `when` or sets `gate: false` is held to it (one whose head no longer has the
entry is gated by hand). Changed files:
`gh pr view <P> -R <repo> --json files,changedFiles`, then `.files[].path`. That list holds at most 100 files (gh
reads no further), so it is complete only when it has `changedFiles` paths. A longer list is read page by page through
the REST API (`gh api --paginate repos/<repo>/pulls/<P>/files --jq '.[].filename'`, at most 3,000 files, all GitHub
lists); with agent-token mode on, the broker's `pr-files` reads the same pages (github-access.md › A PR's changed
files). `factory verify` does that itself in both modes, with the same checks: it refuses a PR of more than 3,000
files, a list shorter than `changedFiles`, a path listed twice, a path that is not repository-relative or is over the
byte bounds (github-access.md says which), and a list that lacks a path the first read gave (the PR changed between
the reads). A list it refuses never selects the checks: run it again, or split the PR.

**The project's own workflows:** every job listed in `ci.external` is a required check too, on every PR. Its CI state
is the check whose `workflow` is the entry's `workflow` and whose `name` is the job name, or the job name followed by
` (` for each variant of a matrix job (all of them must pass). It adds to the checks above and never stands in for
`verify` or a `commands.checks` entry. If the workflow ran on the head but a listed job has no check in it, the list
no longer matches the workflow: the gate fails until `factory.yaml` is fixed.

**Jobs the list leaves out** of a listed workflow are not required checks, and no evidence entry can name them. One
that the workflow skipped on the head (its own `if:`, a job that runs only on the default branch for example) needs
no evidence, here or in [step 6.2](#6-the-records-then-the-merge). Like every other check on the head, it still may
not have run and failed, be unfinished or be cancelled (step 6.3), since the release judges every check by name. One
that Actions refused there fails this rule, since step 6.2 needs evidence for it that no entry can give: re-run it
once CI runs again.

**Jobs of a workflow no list names** (not `factory-ci.yml`, and in no `ci.external` entry of the head's `factory.yaml`
or the default branch's): one skipped on the head needs no evidence either, here or in step 6.2, but only while the PR
leaves that workflow's file unchanged. The file is the one file directly in `.github/workflows/` at the head whose
`name:` (its path when it has none) is the check's workflow; when the PR changes that file, adds it or renames it, when
no file or two files there have the name, or when one cannot be read, the skip needs evidence by its name like every
check that did not run, which no entry can give unless it is a check of `factory.yaml`. As for every check, one that
ran must still have passed, and one Actions refused still needs evidence.

**A deploy recipe's jobs** (its `ci_jobs`, such as a preview and its comment) are jobs of a workflow no list names.
The gate never reads `ci_jobs` and sets none of them aside: one that ran and failed on the head blocks the merge
until it is re-run and passes, whatever the evidence, though the release ignores it
([deploy contract](deploy-contract.md), What each reader does with `recipe.yaml`).

**CI state per check:**

```sh
gh pr checks <P> -R <repo> --json name,state,bucket,link,workflow
```

Judge each required check with this table (the schema's, in the same order):

| CI state on the current head | Counts as passed when |
| --- | --- |
| a job ran and is green | always |
| a job ran and failed (a step, a test or a timeout) | **never** on this head. Re-run it in CI (a flaky failure is re-run, not waived) or fix and push. Local evidence never overrides it. |
| cancelled by a newer push to the same PR | not red; the newer head's run decides |
| not run by design: the check is not in `ci.pr`, `ci.hosted` is `manual` so no run started on the PR, or every changed file is in `ci.skip_paths`; for a `ci.external` job, its workflow did not start on this head (its own triggers) or skipped the job (its own `if:`) | local evidence for the current head; for a `ci.external` job, the commands its steps run, read from the workflow file at the head. A PR that takes a listed job (or its workflow) out leaves no steps to read, while the default branch's `ci.external` still lists the job: `factory gate` cannot pass it, also when the PR removes the entry, which it must do in the same PR so the list matches the workflows once it merges. Such a PR changes the list, and is gated by hand |
| refused or never started: billing, a spending limit, minutes used up | local evidence for the current head; for a `ci.external` job, the commands its steps run, or the checks its entry's `covered_by` names |
| the PR is a draft | not yet: `factory verify` refuses to post evidence on a draft, and evidence by hand waits until it is ready |

**Refused is not red.** A refused job also shows `failure`, so look inside before you call it red. Take the job id
from the check's `link` (`…/actions/runs/<run>/job/<job>`) and read that job by its id (a run's job list gives 30
jobs a page, so the job can sit on a later page):

```sh
gh api repos/<repo>/actions/jobs/<job> --jq '{id, name, conclusion, steps: (.steps | length), runner: .runner_name}'
gh api repos/<repo>/check-runs/<job>/annotations --jq '.[].message'
```

A job with **0 steps, no runner** and an annotation saying it was not started (for example "The job was not started
because recent account payments have failed or your spending limit needs to be increased") was refused: local
evidence counts. A job with steps, one of which failed, is red: it blocks. When unsure, it is red.

While CI is refused, record "local gate while CI is refused" as a temporary rule on the status issue, so the next lead
knows.

**Local evidence** is one PR comment for the tree the checks ran on. Its first line is the evidence record in the
[deploy contract](deploy-contract.md)'s format (rule 2, link 4), with the full 40-character head SHA and the full
tree SHA (`git rev-parse <headRefOid>^{tree}` in the worktree the checks ran in), and nothing else on that line. It
counts for every head with exactly that tree, and for no other:

```
<the evidence record for the head and its tree, exactly as the deploy contract gives it>
🤖 Lead: local evidence for head <SHA>, tree <tree SHA> (up to date with <default> at <SHA>)
FACTORY_TEST_WORKERS=<cap>
- `<exact command>`: passed, <pass> passed, <skip> skipped, <fail> failed (<label>)
- `<exact command>`: …
Why local: <reason>
```

Each entry ends with its label: `verify`, `check <name>` (`check <name>, heavy` for a heavy check), `setup` for
`commands.setup`, and `ci.external <workflow> / <job>` for a `ci.external` job. Such a job needs one entry per step,
in the order of its steps in the workflow file at the head, each with that step's exact `run:` command: a command two
steps run needs two entries, and evidence for part of a job does not count.

**Which `ci.external` jobs evidence can stand for:** only a job whose every step it reproduces exactly. Each step is a
`run:` with nothing beside it but `name:`, `id:` and `shell:` (`sh` or `bash`), and its command holds no expression
(`${{ … }}`). No `env:` at the workflow, the job or a step; `defaults.run` (the workflow's, then the job's) sets at most
`shell:`, `sh` or `bash`, and no working directory; no `container:` or `services:`; `runs-on:` is plain labels of a
Linux or macOS runner; and the job is not a call to a reusable workflow. The one exemption is a leading prefix of
the job: steps before its first `run:` step that are exactly `actions/checkout` pinned to a full commit SHA (40
lowercase hex digits), with only `name:` and `id:` beside it, since the evidence already runs in a checked-out tree of
the head. A checkout after the first `run:` step cleans the tree in Actions, which the evidence does not do, so it
makes the job one evidence cannot stand for, as does any other action, a local one included. Such a job has to run in
CI: rule 2 fails for it, saying why, whatever evidence is posted, unless `covered_by` covers it (below).

**`covered_by`: a refused job covered by factory checks.** A `ci.external` entry may name factory checks
(`covered_by: [verify, licences]`: `verify` or keys of `commands.checks`). A listed job of that entry whose check
**GitHub refused** on the head (billing, a spending limit, minutes used up: the "Refused is not red" signature above)
is then covered by the evidence for the current head holding the entry of **every** check `covered_by` names, each in
`factory verify`'s entry shape for its exact command, passed with 0 failed, instead of the job's own steps. It holds
only for a refusal: a job that ran and failed, timed out or was cancelled fails this rule whatever the evidence, and
one that was skipped, or whose workflow did not start, still needs its own steps. It holds only when the head's
`factory.yaml` and the default branch's both list the job in entries that all give `covered_by`; the evidence then
holds every check either names. So a PR that adds `covered_by`, or adds a job to an entry that has it, is not covered
by it (it changes the list: gated by hand), and one that narrows it is still held to the default branch's names.
Choosing `covered_by` says these checks stand for the job while CI is refused, so a person sets it, in `factory.yaml`
(human gate H4).

When the head is behind the default branch, the second line's bracket reads instead
`(not up to date with <default> at <SHA>; evidence for this head never passes merge-gate rule 1: the updated head needs its own)`.
Such evidence never passes the gate: [rule 1](#1-up-to-date-and-the-default-branch-green) needs a head that is up to
date, and updating it makes a new head, which needs evidence for its own tree.

**Why local** is one line of plain text, at most 300 characters, with no record marker. The usual reasons are
`not in ci.pr`, `skip_paths only`, `not started by <workflow>` and `CI refused: billing annotation on run <run>`;
they are examples, not a closed list, and the gate judges the CI state above, not this line.

`factory verify <P> --why "<reason>"` writes it (its second line names `factory verify` instead of you); the
template is for evidence by hand. It runs the checks rule 2 requires, read from the head's `factory.yaml` and the
default branch's: a check the default branch's selects for the diff and the head's does not still runs, with the
head's command, and one the head no longer has is named in the comment, since no entry can name its command (such a
PR is gated by hand). With `ci.external` set, it reads the PR's checks and also writes the entries of each listed job
whose workflow did not start on the head, or whose check was skipped or refused. It runs every step of the job on its
own, in order, as Actions runs it on Linux and macOS (below), so a step stops at its first failing command. A job
evidence cannot stand for (above) gets no entry at all and is named in the comment. A refused job that `covered_by`
covers (above) runs none of its steps: `factory verify` runs each check `covered_by` names instead, as it runs every
check, a check not required for the diff included, and names the job and its checks in the comment. Without a PR number it runs no
`ci.external` job. A builder's or reviewer's evidence counts for
this rule when it names the current head (or its tree) and the exact commands; the record the gate cites is the one
you post in [step 6](#6-the-records-then-the-merge), or the batch evidence below.

**Checks with `gate: false`** are never required, and neither is a check whose `when` selects no changed file, but
one that did not run in CI on the head (refused for billing, or skipped) still needs evidence
([step 6.2](#6-the-records-then-the-merge)): `factory gate` fails rule 2 until the evidence holds its entry.
`factory verify <P>` writes it: it reads the PR's checks and also runs each check of the head's `factory.yaml` that
is not required and that they show refused or skipped, labelled `check <name>` (`check <name>, heavy` for a heavy
one) like every check, and names those checks in the comment. The other checks that are not required stay under
"Left out, not gating" or "Not needed for this diff". A check cancelled on the head is different: rule 2 fails for
it whatever the evidence holds, so re-run it in CI (`factory verify` says so, and writes no entry for it). A check
that ran and passed in CI needs no evidence, so re-running it in CI once CI runs again also covers it. Evidence by
hand for such a check is needed only where `factory verify` cannot run (the cases at the top of this page) or cannot
read the PR's checks (it says so, and runs no check that is not required): the
template above, holding every entry this head needs, its entry included, in factory verify's entry shape with its
exact `run` command. Only the latest evidence record for the head counts, so that one comment carries every entry.

**Running the checks yourself:** always as a background command, since setup, verify and every selected check run in
full. `factory verify <P> --why "<reason>"` does all of this and posts the evidence. When a check it runs is heavy, it
takes one heavy slot before setup and holds it until the run ends, so no other heavy run takes the machine between
steps and the light steps run under it too; under `factory lock heavy` it uses that slot instead of queueing again.
By hand, in a temporary worktree outside the root checkout, never in the root checkout. First the trust check, in the
root checkout, once the proof at the top of the [Review brief](briefs.md#review) has passed there; the worktree only
after the check exited 0:

```sh
sh .factory/bin/factory review-checkout <P> --head <headRefOid> --check
git worktree add --detach <scratch dir>/gate-<P> <headRefOid>
```

On any other exit there is no evidence by hand: make no worktree, run nothing, post no record, and go on as
[When the trust check refuses](briefs.md#when-the-trust-check-refuses) says. `factory verify <P>` makes its own refusals.
On the install pull request of a new repository the default branch has no tool to ask yet: run `factory verify <P>`
there first, which refuses a fork and a head that moved, and run the other checks by hand only once it has passed on
that head. Then the checks:

```sh
wt=<scratch dir>/gate-<P>
cd "$wt" && export FACTORY_TEST_WORKERS=<limits.test_workers>
sh -c "<commands.setup>"                     # if set
sh -c "<commands.verify>"
sh -c "<commands.checks.<name>.run>"         # each required check
# a heavy one among them: run the whole list, setup first, under one: factory lock heavy -- sh -c "…"
bash -e -c "<run>"                           # each step of a ci.external job needing evidence (shell below)
cd - && git worktree remove "$wt"
```

A `ci.external` step runs in the shell Actions gives it: its own `shell:`, else the job's `defaults.run.shell`, else
the workflow's, else none. `bash -e -c "<run>"` when it names none (`sh -e -c "<run>"` where the machine has no
bash), `sh -e -c "<run>"` for `sh`, and `bash --noprofile --norc -eo pipefail -c "<run>"` for `bash`; a step that
names `bash` on a machine without bash cannot be run here, so stop. Run every step, a command repeated in two steps
included, and post one entry for each.

Without the lock tool, run heavy checks one at a time on the machine (`limits.heavy`), never two at once.

### The batch gate

Rule 1 voids every queued PR's finished checks at each merge, because each merge changes the tree the next PR will
merge as. When several PRs are ready, you may instead run each one's checks once, ahead, on the exact tree it will
have when its turn comes. It saves the reruns; it never skips a check. It helps only checks that run locally (not
in CI, or while CI is refused): a check CI runs on the new head still has to pass there.

**Batches use the hand gate.** `factory gate` never accepts batch evidence: evidence for a PR's tree that names
another head fails rule 2 ("batch evidence"), because there is no batch record (base, order, members), so the tool
cannot check what voids a batch. The deploy contract defines none either. A PR that merges on batch evidence
(`Ak` for k > 1, and `A1` when it was not up to date with `<B0>`) is gated like this: `factory gate <P>` passes every
rule but rule 2, which fails only with that batch-evidence reason; rule 2 is judged by hand against the batch evidence
(every check that did not pass in CI on the head has its entry there); and the records of
[step 6](#6-the-records-then-the-merge) are written by hand, the gate record with `checks=local evidence=<id of the
batch evidence>` (`--record` refuses while a rule fails). A PR whose own head has evidence for its tree (`A1` up to
date with `<B0>`, or one run again after the batch was void), or whose checks all passed in CI on its new head, goes
through `factory gate` as usual.

1. **Choose the batch and its order:** PRs `A1, A2, … An`, each passing rules 3 to 5 already. The order is the
   merge order, and it is fixed from here on.
2. **Build each combined tree** in a temporary worktree (as in "Running the checks yourself"), on the tip `<B0>` of
   `<default>`. First make that section's trust check for each PR of the batch, at its own head: any exit but 0 drops
   that PR from the batch, and every PR after it. Then `git worktree add --detach "$wt" origin/<default>`, then
   `git merge --no-edit <head of A1>`, and so on up to `Ak`, in the order. `Tk` (`git rev-parse HEAD^{tree}`) is the tree
   `Ak` will have once `A1 … Ak-1` have merged and `Ak` is updated with a clean merge of `<default>`. A merge with
   conflicts drops that PR from the batch (and every PR after it, whose trees depended on it).
3. **Run the required checks on each `Tk`** and post its local evidence on `Ak`, with `head=<Ak's head>` and
   `tree=<Tk>`, the comment saying `batch on <default> at <B0>, order A1, …, An`. `A1`'s tree is its own head's
   tree when `A1` is up to date with `<B0>`, so its ordinary evidence is `T1`.
4. **Merge in order,** each through rules 1 to 6. After `Ak-1` merged, update `Ak` with a merge of `<default>`
   (rule 1). That merge must be clean (its review carries over), and `git rev-parse <new head>^{tree}` must equal
   `Tk`: then the batch evidence for `Tk` is `Ak`'s evidence in step 6, with no new run. A different tree is a
   different content: rerun as usual.

**What voids the batch** from a PR on (for it and every later one): any PR outside the batch merging into
`<default>`, a new push to a PR in the batch, a merge out of the stated order, a merge into `<default>` that is not
the gate's squash of the next PR, and a conflict when updating. **Keeping to this is your duty, even when the tree
happens to stay equal** (an empty commit, a change and its revert, two orders with the same result): the records
carry no batch membership or order, so the release checker enforces only content, accepting evidence for exactly the
tree it names (deploy contract, rule 2, link 4). Compare the trees before step 6, never cite batch evidence for any
other tree, and once the batch is void, run the checks again as usual.

## 3. The latest review

The latest comment with a `<!-- factory:review … -->` marker. It passes when `p0=0 p1=0 p2=0 human=0` and its verdict
is `merge`. `release_hold` does not block a merge: record the hold (see the skill's human gates).

A review comment counts only **unedited**: the release reads its marker only on the comment's first line (or right after
a first-line `#` heading), in a comment never edited, by a writer (deploy contract, rule 2, "A record that proves is read
strictly"). So never fix a review whose marker is missing or malformed by editing its comment: an edited review proves
nothing, and the review in force at the gate is then the older one. Post a new review comment instead: a new review
start, or the same reviewer posting the whole review again as a new comment with a correct marker. A gate by hand checks
the marker's text and also that the review comment's `updated_at` equals its `created_at`
(`gh api --paginate repos/<repo>/issues/<P>/comments --jq '.[] | {id, created_at, updated_at, user: .user.login}'`).

The marker's `head` may be older than the current head only when the review carries over to it, as rule 1, item 3
says (the [deploy contract](deploy-contract.md)'s rule 2, link 5): merges of the default branch, clean or with only
the version raised, and one version-only commit directly on the reviewed head. Any other commit after the review (a
fix, a lead commit, any other conflict resolution, an edit inside a merge, a rebase) needs a re-review first, or the
release refuses the merge.

### The designer review

Only when the default branch's `factory.yaml` › `packs` lists `design`. On a pull request that changes a screen a
person sees (the design pack's `build.md` › When it applies), a designer review renders the screens beside the code
review and posts a record of its own kind: `factory:design`, with the code review's keys
(`.factory/packs/design/review.md` › The designer review › Comment format). It is a second record, never the review in force: the
code review rule above reads only `factory:review` records, exactly as on every other pull request, so a designer
review never stands in for a code review, and a code re-review never hides a designer's findings.

- **Which PRs.** A screen PR, as [Rendered evidence](#rendered-evidence) › Which PRs reads it: the `screens` globs,
  or what the reviews and reports on the PR say. The lead (the solo session in solo mode) starts the designer review
  on each one when the reviews start; the code reviewer's `design:` line under "Needs human" is a second opinion. A PR
  with no such sign is one judged to change no screen, and nothing here applies.
- **It passes** when the latest design record (by a person with write access, in a comment never edited, the marker on
  the first line or the line after a first-line `#` heading) says `verdict=merge` with `p0=0 p1=0 p2=0 human=0
  release_hold=0`, and is of the head or carries over to it by the code review's own rule above; and every design
  marker later than it says the same (a clean merge review of the head or of the head it rendered). A fix after the
  designer review needs a designer re-review of the new head, as a code fix needs a code re-review.
- **A gate by hand** reads it the same way, with the same `updated_at` check as the code review.
- **The release** does not read it: the gate record in force at the merge stands for it, as it does for the
  validator's record. A release checker from before the design record existed reads a designer review comment as
  nothing, so earlier releases are proved exactly as before.

`factory gate` judges it under rule 3 as "rule 3 (the designer review)". Without the pack, or on a PR with no sign
of a screen, it prints nothing about it: its output is what it was before the designer review existed.

### Rendered evidence

Only when the default branch's `factory.yaml` › `packs` lists `ui` or `design`. A screen PR merges only when someone
has seen its changed screens rendered at the head, or when the owner waives that in words. A note under "Could not
check", or a builder's "rendered evidence none", is not evidence.

- **Which PRs.** A PR is a screen PR when any of these holds:
  - a file it changes is selected by `factory.yaml` › `screens` (a glob list, ordered, last match wins). The default
    branch's list and the head's each decide on their own, and either one selecting the file is enough, so a `!` glob
    the head adds never takes back the default branch's match. This is the mechanical sign, which needs no agent to
    post anything;
  - a design marker or a screens marker is on it, or a waiver line;
  - a screen line is on it: a line that starts with `ui unchecked:`, `design pass:` or `design: screen PR`, read by
    the screen-line grammar below. Such a line is written only on a screen PR, so it is read in any comment or the
    description, from anyone. A `ui-evidence waived:` line is read the same way.

  **The screen-line grammar.** The gate reads screen lines by these three rules and by nothing else, one line at a
  time, on the normalised text the release checker reads:

  1. **The prefix.** The words count only right after a line prefix: an indent, then any run of `>` quote marks, list
     marks and task boxes (`[ ]` or `[x]`) with spaces (`> - [ ]`, and `- 1.` for a list item inside a list item), then
     optional emphasis, inline-code or inline-HTML markup around the words (`**ui unchecked:**`, `` `ui unchecked:` ``,
     `<code>ui unchecked</code>:`). A list mark is a bullet (`-`, `*`, `+`, `•`, `–`, `—`, `☐`), a number with `.` or
     `)`, `(n)`, a single letter with `.` or `)`, or a roman numeral of any length with `.` or `)` (the letters i, v, x,
     l, c, d and m only), each followed by a space. `#` is never a list mark, so a heading is no screen line. The words
     mentioned mid-line in prose are no screen line either (`No ui unchecked: lines.`, `e.g. ui unchecked: …`).
  2. **A bare label's items.** A `ui unchecked:`, `design pass:` or `ui-evidence waived:` line with nothing but markup
     after the words is a bare label. Its items are the lines after it, at its own quote level, that are indented deeper than the label
     (quote marks are part of the prefix, not indent). Under a label that is not itself a list item, list items at the
     label's own indent are its items too (`ui unchecked:` with `- <item>` lines below it). The first other line ends
     the items: a heading, a quote at another level, another screen line, any line at the label's indent or less that
     is no such item, or the end of the text. Blank lines end them only when the next line that is not blank is no
     list item at the items' quote level and at the indent of the items already read, or deeper: a loose list, with
     blank lines between its items, goes on (`ui unchecked:`, `- none`, a blank line, `- Home contrast` counts one).
  3. **Nothing values.** A value or an item that says there is nothing counts for nothing: `none`, `n/a` or `not
     applicable`, in any case, also in markup or with a full stop (`ui unchecked: none`, `- **design pass:** n/a`,
     `ui unchecked: Not applicable.`). A bare label with no item counts once. A bare label with items counts each item
     that does not say nothing once, and nothing when all its items say nothing. `design: screen PR` counts whatever
     follows it, since it says there is a screen.

  The review's "ui unchecked lines" below are counted by the same rules.

  A project that leaves `screens` empty (the default) has only the second and third signs. Whether a change touches a
  screen is otherwise the trigger of the design pack's `build.md` › When it applies, as the lead and the reviewers
  judge it.
- **What counts as evidence: the screens record.** Whoever took the standard capture set of the changed screens
  (`.factory/packs/ui/browser.md` or `simulator.md` › The standard capture set) at a head posts it in a comment of its
  own: the builder, a code reviewer, a validator or the designer review. The record is the comment's first line, or
  the line right after a first-line `#` heading, with the head's full 40-character SHA:

  ```markdown
  ## Screens: rendered evidence
  <!-- factory:screens head=<SHA> passed=<n> unchecked=<n> -->

  - <screen>: `<capture>`, `<capture>`, … (one line per changed screen, each capture named as the ui pack says)
  - not taken: <screen> `<capture>`, <reason> (one line per capture of the set that was not taken)
  ```

  `passed` counts the changed screens whose whole capture set was taken, `unchecked` the captures of the set that were
  not. The comment holds no other record tag. A designer review posts its screens record as a second comment, after
  its design record.
- **It passes** when the latest screens record (by a person with write access, in a comment never edited) has
  `unchecked=0` and `passed` of 1 or more, is of the head or carries over to it by the code review's own rule
  ([above](#3-the-latest-review)), and every screens marker later than it says the same. When the latest code review's
  **Needs human** section (from its `Needs human` heading to the next heading) has a `ui unchecked:` line, read as
  above, the screens record must also be later than that review: those are the items the reviewer could not see, and
  only captures taken after it cover them. A line the review quotes elsewhere (under Earlier findings, say) does not
  count; a review with no `Needs human` heading has every such line in it counted. A later record that is not complete fails the
  rule, even after a complete one: it says that something is still unseen. The gate takes the counts as the record
  states them, as it takes a review's counts; the reviewers check the list.
- **The owner's waiver** passes the rule without evidence: one comment of its own, by a person with write access,
  never edited, with no record tag in it, whose very first line (no blank line or heading before it) is exactly
  `ui-evidence waived: <screens>, <reason>` (the screens up to the first comma, then the reason), and with at least one
  approval line below it: the owner's words in double quotes (`"…"` or `“…”`) or as a `>` quote, or a link to the
  owner's comment on this repository (`https://github.com/<repo>/issues/<n>#issuecomment-<id>`, or `/pull/`). Only the
  owner gives it, per PR and in words, recorded as a human gate's approval is
  ([human-gates.md › The owner's waiver of rendered evidence](human-gates.md#the-owners-waiver-of-rendered-evidence)).
  An agent never decides it. The owner and the agents post with one GitHub login, so the gate cannot tell who typed
  the comment: it reads it as the owner's words and says so. It refuses the line anywhere an agent writes: in the
  description, a formal review or an inline comment, a comment that carries a record tag (a review, a report), a line
  that is not the comment's first, a comment with no approval line, an edited comment, and one by an account without
  write access or not a User.
- **A gate by hand** reads it the same way, with the same `updated_at` check as the code review.
- **The release** does not read it: the gate record in force at the merge stands for it. A release checker from
  before the screens record existed reads a screens comment as nothing, so earlier releases are proved exactly as
  before.

`factory gate` judges it under rule 3 as "rule 3 (rendered evidence)" and names the sign that made the PR a screen
PR. A refusal names its reason: no record, a record that does not carry over, captures not taken, a later marker, a
waiver in the wrong place. Without the ui and design packs, or on a PR with no sign of a screen, it reads nothing and
prints nothing: its output and its result are what they were before.

### Outside findings after a clean review

A person or a review bot may also comment on the PR (`factory-solo` › All review sources says how to collect them).
Until a factory review on the PR says `merge`, an open outside finding of P0–P2 weight goes into the next fix round
with the factory findings. Once a factory review on some head says `merge`, every outside finding not yet handled
(posted after that review, or posted earlier but first collected after it) is triaged before any further fix round,
into exactly one of three outcomes:

- **A regression the change introduced**, at P0–P2 weight: a case that works on the default branch and fails on the
  head, or a defect in behaviour the issue's acceptance criteria cover. A new implementation of an existing step (a
  tool that takes over a step the skills ran by hand) is judged against that step's contract, its safety checks
  included: a defect there is a regression even when the code is new. It goes into a fix round as before, and a
  re-review follows.
- **Not a regression:** anything else, including an edge case of behaviour the PR newly adds that its acceptance
  criteria don't cover. It does not hold the merge. File a follow-up issue ([board.md](board.md) › Follow-ups) with
  the finding's text, a link to the PR and to the finding's comment, a `tier:*` label, and `status:ready` (P0–P2
  weight) or `status:backlog`. Name the issue in a PR comment that carries the evidence: the same case run on the
  default branch (it fails there too, or the behaviour does not exist there), and that no acceptance criterion covers
  it. A deferral of P0 or P1 weight is judged once more, before the merge, by a review on
  `models.reviews.cross_check` ([model policy](model-policy.md) › Reviews: a narrower review never accepts a deferred
  finding). Otherwise the latest factory review stands.
- **Unsure which:** one question to the person, with both readings and your recommendation (the skill's human
  gates). Never another silent fix round. The PR does not merge until they answer.

Minor outside findings go to the follow-ups, as before. Every fix round counts toward the escalation bound and the
round rule, whatever raised it and whoever fixed it, except an adaptation: a round whose only cause is the default
branch moving under the PR, marked in its heading `### Fix round <n> (adaptation: <what moved>)` ([model policy](model-policy.md), rule 3).

## 4. The validator

The rule applies when an issue the PR closes has a contract section (read as below): the latest validation report on
the PR must then have passed on the current head. A PR whose issues have no section, or a section that reads as none (`none (<reason>)`,
below), owes no validation.
A project with no validator yet is not excused: a contract with no passing report fails the rule.

**What the rule reads.** Each issue the PR closes in this repository, and the PR must close at least one (none
fails: nothing says whether a contract exists). The gate reads the contract section of the issue body as a strict
subset, because a wrong "no section" would skip the validator while a wrong "unreadable" costs one rewording:

- It finds the section only as the exact `##` heading of the core's ticket template (`core/templates/ticket.md` in
  the factory repo), alone on a raw line at column 0, with the two words of that heading nowhere else in the body.
  Inline code, links, emphasis, HTML entities and look-alike letters do not hide them. A mention in a comment, a code
  fence, or a line with HTML markup outside inline code never reads as "no section": the rule fails as unreadable.
- Raw HTML before the heading makes it unreadable too, except an autolink and an HTML comment closed before the
  heading by `-->`, with no `--!>` inside it (a browser ends a comment there, CommonMark does not), that opens at
  column 0 or closes on the line it opens on. A comment that opens mid-line and runs on to a later line is refused,
  and so is one that never closes. One that opens mid-line is refused as well when an unpaired (as below) or escaped
  backtick comes before its `<!--` or its `-->` on its line, or on a line before it: such a backtick may put the
  marker in inline code and the markup between the markers outside it, so after a closed comment,
  `` `x` `<!--` <details> `-->` `` shows a live element. Markup inside inline code is not raw HTML when the span's backticks pair on its
  line with no `|` between them (a table cell ends there), on a line no HTML comment opens or closes on, and with no
  unpaired or escaped backtick on that line or before it, since such a backtick may open a span that runs across
  lines: `` `cmd <n>` `` may stand before the heading, `` `cmd <a|b>` `` may not. After raw HTML or an unpaired
  backtick, a line that may open or close a code fence or a math block also makes the body unreadable. Where an
  element ends cannot be proved without an HTML parser, so the gate does not guess.
- The section runs to the next heading. One line that says `none` with a reason in parentheses reads as none; any other
  text reads as a contract; an empty section is unreadable.
- A `size:S` fix writes `none (size:S fix)` (the ticket template, "None"): the section stays, so the gate reads
  none.

**Outcomes.** No section, or none: the rule does not apply, and says which. Unreadable: it fails and says why, and the
fix is to reword the issue body (an edited body is read again at the gate). Several closed issues with a contract
fail: a validation record names no issue, so give each its own PR. One contract: the latest validation record by a
person with write access, in a comment never edited, must pass on the current head itself, and every later validation
marker must say the same. The validator's report sets what passing means; a validation never carries over to a new
head. By hand, read the same way.

## 5. Human gates and acceptance

- No [H1](human-gates.md) label, `agent:human` or `status:needs-human`, on the pull request itself or on any issue
  it closes in this repository (`gh pr view <P> -R <repo> --json labels,closingIssuesReferences`, then
  `gh issue view <N> -R <repo> --json labels` for each). A PR that closes no issue (no `Closes #N`) fails: its issue's
  gates cannot be read. So every PR closes an issue, a docs-only change included: open its issue first. The gate cannot read a linked approval, so the label decides: H1 is resolved only when the
  approval is linked **and** the label is gone (human-gates.md), and until then a person decides.
- No unresolved merge-blocking gate in the latest review (`human=0`).
- Each acceptance criterion in the PR body is ticked, or its gap has a new issue linked from the PR. "New" means the
  linked issue is open and was created after the PR was opened: an older issue fails even when it names the PR, and
  the linked issue's body is not read (the one exception is the criterion's planned exit ticket, below). A creation
  time that cannot be read (the issue's, or the PR's) is "cannot tell" (`factory gate` exit 1), never a pass. A
  criterion left open without a follow-up fails the gate.
- **A planned exit ticket.** An older issue still counts for an unticked criterion when the plan put the criterion's
  check there before the PR (how a ticket writes that: `factory-tickets` › 4. Write each body, Acceptance criteria).
  All of these must hold, and nothing else counts:
  - an issue the PR closes has the PR's unticked line, word for word (runs of white space count as one space), as a
    task in its one "Acceptance criteria" list, read as the PR's list is (HTML comments and fenced code are not read);
    the tick on the issue's own task does not matter;
  - that line holds exactly one `#`, also counting inline code and look-alike characters, and it starts the one
    reference, `#N` of this repository, outside inline code. Each of these anywhere on the line means it names no exit
    ticket: a square bracket (every Markdown link form, reference links included), a URL or `www.`, `owner/repo#N`,
    `GH-N`, an escaped `\#`, raw HTML, an HTML entity, an invisible character, an unpaired backtick;
  - that issue's body holds no Markdown link reference definition (`[label]: …`) anywhere;
  - issue `#N` is open and labelled `agent:human`. Its age does not matter.

  The PR's line is the same text, so it links the same issue. Its reason goes on an indented line under it, which
  the list reads as the item's explanation: appended to the line, it breaks the match. No new follow-up issue is
  needed for it.

  The issue body is read as it is at the gate, not as it was when the PR opened, so a link added after the PR opened
  also counts: whoever can edit it could equally open a new issue, which the rule above accepts. The gate does not
  read the project's marker for unconfirmed claims: any criterion can be planned so, and factory-tickets plans only
  those a person checks. Labels that cannot be read are "cannot tell", never a pass.

## 6. The records, then the merge

A release proves every merge it ships from two records on the PR, in the exact formats of the
[deploy contract](deploy-contract.md) (rule 2, "The gate chain", links 2 and 4); this page does not define them
again. The proof is time-ordered: a record counts only if it was already there, in this order, when it was relied on,
so write them in exactly these steps, right before the merge. Post each as a new PR comment from your own GitHub
login (a person with write access, never a bot token), with the record as the comment's first line and full
40-character SHAs. Never edit or delete a record afterwards: an edited comment proves nothing. If one is wrong, write
both again, in order.

`<H>` is the head this gate checked (`headRefOid`), `<B>` the tip of `<default>` it is up to date with
(`git rev-parse origin/<default>` after the fetch in rule 1).

**Which checker judges.** The records, the carry-over of rule 3 and the proof of a merge are read by the release
checker of `<B>`, never by the copy on the PR's head (a PR that changes the checker could otherwise approve its own
extra edits). Run `factory gate` from your home checkout of `<default>`, up to date with `<B>`, never from the PR's
worktree: it uses the checker installed beside it, and first compares that file's bytes with `<B>`'s copy at
`.factory/bin/factory-release-check`, read from git; only verified bytes ever run. When they differ, or `<B>` has none,
it refuses (exit 3, nothing judged) before any of that checker runs: run from a PR's worktree, or from a home that is
behind `<B>`, it would read the records with another checker, or fail to load one. By hand, run `<B>`'s copy
(`git show <B>:.factory/bin/factory-release-check`, `core/bin/factory-release-check` in the factory repo), written to
a folder of its own and run with `python3 -I`. So a PR that changes the checker is judged by the old one; the new one
judges the merges after it, and proves releases from the release after the one that ships it ([deploy contract](deploy-contract.md), rule 2, "Which checker proves it").

1. **The review comes first.** The review that passed rule 3 is already on the PR, written before anything below,
   and so are the designer review's record and the screens record (or the owner's waiver) on a screen PR
   ([rule 3](#the-designer-review), [rendered evidence](#rendered-evidence)).
   The code review's marker names `<H>` in full, or an older head it carries over from (rule 3: only merges of `<default>` since,
   clean or with only the version raised, and one version-only commit directly on the reviewed head). For anything
   else since the review, a re-review of `<H>` posts its record first.
2. **The evidence record** for `<H>`: the local evidence comment of [rule 2](#2-required-checks-on-the-current-head),
   whose first line is the contract's evidence record (link 4) with `head=<H>` and `tree=` the tree of `<H>`; or,
   after a [batch gate](#the-batch-gate), the batch evidence already posted on this PR whose `tree` equals
   `git rev-parse <H>^{tree}` (no new record). Note its id: the number after `#issuecomment-` in the comment's URL.
   It must cover every check that did not run in CI on `<H>`, **required or not**: the release judges every check
   and commit status by app and name, so an optional check refused for billing needs evidence too. A job of a
   `ci.external` workflow that its entry does not list, skipped on `<H>`, and a job of a workflow no list names,
   skipped on `<H>` while the PR leaves its file unchanged, are the exceptions: they need none
   ([rule 2](#2-required-checks-on-the-current-head), "Jobs the list leaves out" and "Jobs of a workflow no list
   names"). Skip this step only when every check and status on `<H>` ran in CI and passed, or was such a skipped
   job.
3. **Every check on `<H>` has finished.** Read the checks again (`gh pr checks <P> -R <repo>`, which lists check
   runs and commit statuses): no check or status may be queued, in progress or pending, whether it is required or
   not. Wait until each one has finished; any that ran and failed stops the gate here. A job Actions refused counts
   as finished.
4. **The gate record**, only now: the contract's gate record (link 2) with `head=<H>`, `base=<B>`, `result=pass`,
   and `checks` and `evidence` set like this:
   - `checks=ci evidence=-` only when every check and status on `<H>`, **required or not**, ran in CI and passed,
     or is a skipped job that needs no evidence (step 2's exceptions, rule 2).
   - `checks=local evidence=<id>` (the comment from step 2) when any check, required or not, did not run in CI:
     not run by design, or **refused for billing** (a spending limit, minutes used up). The evidence then covers
     those checks one by one, each with its exact command in the comment, as the contract allows; every check that
     did run in CI must still have passed. Local evidence never covers a job that ran and failed.

   **Then the status.** Once the record is posted and reads back, set the commit status `factory/gate` on `<H>`,
   linking the record comment (`<URL>`: its address, `https://github.com/<repo>/pull/<P>#issuecomment-<id>`). A
   branch rule on `<default>` that requires it (factory-init proposes one to the person: its
   `references/branch-rule.md`) then refuses every merge whose head lacks it at `success`, whoever merges. The release
   checker is the one judge of that status's history, as of every status on a merged head: `factory gate <P> --record`
   sets it itself and judges the history with the checker's own reading. After a hand record, an agent runs this one
   command from the home checkout of "Which checker judges":

   ```sh
   factory gate <P> --status
   ```

   It takes the latest gate record on the PR that the checker trusts (by a person's account with write access, never
   edited) and goes on only when it is a pass for `<H>` on `<B>` and the history of `factory/gate` on `<H>` can still
   back it. It waits until two seconds past the record's time, since GitHub's times are whole seconds and the checker
   reads a status of the record's own second as in force at the record. Then it sets `pending`, reads it back and
   judges the history, then `success`, read back and judged as any later merge would see it: the checker accepts a
   status first set after the gate record only when its history starts with `pending`, and none since may be a
   failure. Exit 0 only when the history backs the record; 2 when nothing was set (no record that holds, or a history
   that cannot back it); 1 when a write failed or the history no longer backs the record after a write. Running it
   again is safe. In mode on it sets the statuses through the broker's `gate-status`, which makes the same checks
   ([github-access.md](github-access.md)). When it says the history can no longer back a record of this head (a
   status of the record's own second, or a failure set since by anyone), no later status undoes that: push a new
   commit or update the branch, and gate the new head.

   Where the tool cannot run (a checkout with no `factory.yaml`, or the install pull request of a new repository,
   whose base has no release checker: the top of this page), set it by hand. Wait until your clock is at least two
   seconds past the record comment's `created_at`, then run this one command, every value filled in:

   ```sh
   gh api --method POST repos/<repo>/statuses/<H> -f state=pending -f context=factory/gate -f target_url=<URL> -f "description=Merge gate record written for this head" && gh api --method POST repos/<repo>/statuses/<H> -f state=success -f context=factory/gate -f target_url=<URL> -f "description=Merge gate record written for this head"
   ```

   No judge reads that history before the merge then; the proof right after the merge (below) does, with the
   checker, and a `not-gated:` line that names `factory/gate` goes to the person. A `factory/gate` left at `pending`
   fails rule 2 for every later gate of `<H>`. Never set `factory/gate` on a head that has no gate record, and never
   with another state.
5. **Nothing changed, then merge.** Right before the merge, check that the PR head is still `<H>`, that `<default>`
   is still at `<B>` (`git fetch origin && git rev-parse origin/<default>`), that `factory/gate` on `<H>` is
   `success` (item 4), and that no other check or status on `<H>` is running or has failed since step 3. Then merge that exact head. An agent runs the merge as the one command of its
   shell call (the hook refuses a merge inside a list or an `if`), right after those checks:

   ```sh
   gh pr merge <P> -R <repo> --squash --delete-branch --match-head-commit <H>
   ```

   In mode on, `pr-merge <P> --head <H>` does the same. Never `--admin`. Then the skill's "after every merge" steps.

   **When a person merges** (the install and plan pull requests, any pull request whose merge you hand to a person),
   they run only what you hand them, so the base check goes into the command itself. Hand them this one line, every
   value filled in, as [human-gates.md › Commands a person pastes](human-gates.md#commands-a-person-pastes) says. It
   merges only when the read of `<default>`'s tip succeeds, that tip is `<B>` and the head is still `<H>`. Otherwise it
   merges nothing and says why: a failed read, the tip it found next to `<B>`, or gh's own message for a moved head.
   It sets one shell variable, `factory_tip`, in the person's shell. Every core file that hands a person a merge
   command points here, and a check in the factory repo refuses any other form:

   ```sh
   if factory_tip=$(gh api repos/<repo>/git/ref/heads/<default> --jq .object.sha); then if [ "$factory_tip" = "<B>" ]; then gh pr merge <P> -R <repo> --squash --delete-branch --match-head-commit <H>; else echo "Not merged: <default> is at $factory_tip, but the gate judged <B>."; false; fi; else echo "Not merged: could not read the tip of <default>, so the gate record does not hold."; false; fi
   ```

   A window of about a second remains between the base read and the merge; a `factory merge` subcommand may close it
   later. Never hand a person the merge button, or the merge line above without its base check.

**Merge in gate order.** A merge moves `<default>`, so another PR's `factory verify` that is still running then tests
a base that is no longer the tip, and its evidence never passes rule 1. `factory gate <P> --record` refuses while
`factory verify` runs for another PR of the same repo on this machine, and names each one; it records anyway only
when `--override-running <P2>` names every such PR (the plain `factory gate <P>` names them too, as a warning).

**A gate record written by hand** (a rule the tool cannot judge, see the top of this page) is the same record, and
keeps `<default>` provable for rule 1 and for releases only in this exact shape: the comment's first line (or the
line right after a first-line `#` heading) is the whole marker, and anything you say about the gate goes on later
lines, never on the marker's line:

```text
<!-- factory:gate head=<H> base=<B> result=pass checks=local evidence=<id> -->
**Hand gate: pass.** <why the tool could not judge it, each rule's state, the approvals it relies on>
```

with `checks=ci evidence=-` instead when step 4 says so. Then read it back and set the status with `factory gate <P> --status`, or the
command of item 4 where the tool cannot run (the gate's status is bound to `<H>`, so a hand gate of any head sets it). Right after the merge `<M>`, prove it as rule 1 and the
release will, with `<B>`'s checker run as "Which checker judges" says (`python3 -I <that copy> check --from <B> --to <M>
--repo <repo> --branch <default> --prove`): no output means the merge proves. A `not-gated:` line names the link that
fails; the records cannot be edited, so tell the person, who decides how to go on, with the way out in
[Merged without the records](#merged-without-the-records).

**If anything moved between the gate record and the merge**, do not merge on that record. A new push or a branch
update (a new head), a move of `<default>` (update the branch: a new head again), or a check that started and is
still running all void it. Finish what is running, judge the new head from rule 1, then write both records again,
in order: a new evidence record for the new head (unless an earlier one names its exact tree) and a new gate record
after it, then its status on the new head (item 4). Never reuse a gate record for another head; evidence and reviews
carry over only as rules 1 and 3 say.

**Leave the records alone.** No later comment, formal review or edit of the PR description may carry a
`factory:evidence`, `factory:gate`, `factory:review`, `factory:validation`, `factory:design` or `factory:screens` marker that says
something else (a quoted example, an old
marker pasted back): any marker later than a record contradicts it, and the release refuses. Reports describe the
records in words ("the review record for head `abc1234` says merge, with no findings"), never by quoting a record.
When a tag's name has to appear (a PR that changes how records are read, say), write it in prose: without the opening
`<!--` before it, and with no record field (`head=`, `verdict=`, `p1=`, `result=` and the other keys of the
[deploy contract](deploy-contract.md)) anywhere after it in the same description or comment. The checker reads a tag
followed by a record field, anywhere later in the same text, or a tag right after `<!--`, as a marker; a code fence, a
quote or inline code does not hide it, and the description always counts as later than every record.

## After a merge that changes the release checker

**Trigger:** a merge whose diff changes the release checker, `.factory/bin/factory-release-check`
(`core/bin/factory-release-check` in the factory repo; a `factory-update` PR in a project). That file holds the whole
marker grammar: `factory gate`, `factory verify` and `factory markers` load it from beside themselves, and nothing else
holds a reading of records. `git diff --name-only <merge>^ <merge> -- .factory/bin/factory-release-check` prints its
path when the merge changed it.

**Why:** the PR that changes the checker is gated and proved by the old reading ([step 6](#6-the-records-then-the-merge),
"Which checker judges"), but every gate after it, and every release from the one after it ships, reads every other
open PR's records with the new one. A description or comment that the old reading took for prose can now read as a
marker that contradicts a record, and that PR's gate refuses, or its proof does, once its records are written.

**The pre-check:** right after the merge, from your home checkout brought up to date with it, and before the next
gate, run `factory markers`. It reads each open PR's description, conversation comments, formal reviews and inline
review comments the way the gate reads markers, with the gate's own test for whether a marker agrees (rules 2 to 4
and step 6): a marker later than the latest review, evidence, validation or gate record of its kind is named when it
does not say what that record says. A marker in the description, or in a comment without a readable time, counts as
later than every record and is judged the same way, so one that agrees with the record in force is not named. Only
a gate marker there is named whatever it says, since no gate record could stand after it (step 6). A review, evidence
or validation marker with no record of its kind yet is not named: the gate judges it once that record exists, and so
does the next run. It uses the checker beside it, verified against the default branch's copy as the gate does. For each PR it
prints `clean`, `cannot tell` with the reason, or one `edit <where>` line per place: the description, or a comment, a
formal review or an inline review comment by its id. Exit 0: all clean; 2: a place to edit; 1: a PR it could not read
(read it again); 3: refused before any of the checker ran, because the checker beside it is not the default branch's
copy (run it from the updated home). `factory markers <P>` reads only that PR; it may run at any time, and it reads only.

**Acting on it:** before that PR's next gate, have each place edited.

- An example or a quote (prose the old reading let through): reword it as the wording rule of
  [step 6](#6-the-records-then-the-merge) (Leave the records alone) says. The description is yours to edit
  (`gh pr edit <P> -R <repo> --body-file <file>`); a comment is edited by its author, or by you. That is the
  [deploy contract](deploy-contract.md)'s clearing policy (rule 2: a marker that is not a real result is cleared by
  editing or deleting it).
- A real result (a later review with findings, evidence that failed): no rewording clears it; handle it as the gate
  would (a fix round and a re-review, new evidence).
- A record comment is never edited (an edited record proves nothing): when a record itself has to change, write the
  records again, in order ([step 6](#6-the-records-then-the-merge)).

Say on the PR, in words, what was edited and why. Run `factory markers <P>` again: it must say `clean` before the gate.

**Trust boundary:** the pre-check reads the PRs' text through `gh` or the broker and runs only the default branch's
checker: the bytes of the copy beside it are compared with the default branch's blob before any of them runs, and
only those verified bytes are compiled and run. It never fetches, checks out or runs
anything from a PR's branch, posts nothing and edits nothing. It only adds warnings: a `clean` result is not a gate
pass, and nothing it reads or prints can make a record prove. The gate and the release still judge every record with
the default branch's checker, so nothing a PR changes, its own copy of the checker included, can make a record prove.

## Lead fixes

A few-line fix you make yourself. First the trust check of [rule 2](#2-required-checks-on-the-current-head) ("Running the
checks yourself"), in the root checkout; on any exit but 0 there is no lead fix:

```sh
sh .factory/bin/factory review-checkout <P> --head <headRefOid> --check
```

Then:

```sh
wt=<scratch dir>/fix-<P>
git worktree add -b lead-fix-<P> "$wt" <headRefOid>
cd "$wt"            # fix, then run commands.verify and the required checks with FACTORY_TEST_WORKERS set
git commit -am "fix(<area>): <what>" && git push origin HEAD:<headRefName>
cd - && git worktree remove "$wt" && git branch -D lead-fix-<P>
```

Before you push, do what factory-implement › Addressing review findings, step 3 says about the same fault elsewhere in the PR's diff, and name in the fix-round comment what you found (`path:line` each) or say none found.

Link the PR to your thread (runtime `link-pr`), and comment what you changed and why under the heading
`### Fix round <n> (lead)`, with `<n>` counted as the fix-round report counts it: that comment is a fix-round report
and counts as a round ([model policy](model-policy.md) rule 3). Start a re-review when the fix
touched a P0–P2 finding or behaviour (at the effort the skill's re-review rule sets), and for any other fix too (a fix that should not get a re-review waits for a later round instead of being pushed): the release proof needs a review record of the new head (deploy-contract.md rule 2 link 5). The evidence comment for the new head is yours to post.
