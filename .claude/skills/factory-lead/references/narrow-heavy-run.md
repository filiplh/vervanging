# The narrow heavy run

Read it when a child's first report or fix-round report names a heavy test that it added or changed and left unrun
([SKILL.md › When a child reports](../SKILL.md#when-a-child-reports)). Run only those tests, beside the review, so
that the merge gate's full heavy check is not the first run of a new test.

**The review starts at once.** It never waits for this run.

**The cost.** Each such PR pays one short heavy run. It saves a failed full gate and a second full gate when the new
test is wrong. Run only the test files the report names, never the whole heavy check.

## Find the command

1. Take the test files and the command form from the report.
2. Check the command form against the project's `AGENTS.md` or the builder's role file, or take it from there when the
   report gives none.
3. **Skip this step** when the project has no way to run single test files, or has no `factory` tool to take the heavy
   slot. The gate then runs the tests for the first time, as it does without this step.

## Run it

Check the [emergency stop](../SKILL.md#emergency-stop) before step 1 and again before you start the tests. If it is
on while the run waits, drop the run: [clean up](#clean-up-on-every-ending).

1. Make the trust check on the PR head, in the root checkout, once the proof at the top of the
   [Review brief](../../../../.factory/reference/briefs.md#review) has passed there:

   ```sh
   sh .factory/bin/factory review-checkout <P> --head <headRefOid> --check
   ```

   Only when it exits 0, make a temporary worktree of that head, from there and outside it:
   `git worktree add --detach <scratch dir>/narrow-<P> <headRefOid>`.
   On any other exit there is no narrow run: make no worktree, run nothing, post no result, and go on as
   [When the trust check refuses](../../../../.factory/reference/briefs.md#when-the-trust-check-refuses) says.
   Run every command below from the new worktree. The heavy queue holds one ticket per worktree, so this run then never
   takes the place of a gate you queued from another one.
2. Write a script in your scratch folder that starts with `set -e`, then runs `commands.setup` (if set), then the test
   command for those files.
3. Run the script through the runtime's `heavy-gate` recipe, as two background commands:
   - `factory lock heavy --wait-only`, which waits in line and prints a claim;
   - when its end wakes you,
     `FACTORY_LOCK_HEAVY_CLAIM=<ticket>:<code> FACTORY_TEST_WORKERS=<limits.test_workers> factory lock heavy -- sh <script>`.

   Never start the test command bare, with or without the claim: it would run beside another project's heavy run. A
   runtime without that recipe runs `factory lock heavy -- sh <script>` alone, which waits in line itself.
4. Read the result, post it (below), then [clean up](#clean-up-on-every-ending).

## Clean up, on every ending

Every ending takes these three steps, in this order: the tests passed, the tests failed, setup failed or the tests
never started, you dropped the run for the full gate or the emergency stop, or the head moved and no longer needs it.
A worktree left behind blocks the next narrow run of the same PR.

1. **Settle the queue or the run.** A started run: wait until it has ended. A run still in line, or a ticket held for
   you: give the ticket back (the recipe's step 4). A claim that ran out holds nothing to give back, but the
   `factory lock heavy -- sh <script>` command you started may then be waiting in line itself, as it always does in a
   runtime without the recipe. Stop that command before you leave the worktree, or it takes the slot later in a folder
   that is gone: `factory stop <run id>`, with the run id on its first line, run from this worktree (it refuses a run of
   another one), or your shell tool's stop. Go on only when it has ended.
2. **Leave the worktree:** `cd` back to the folder you came from.
3. **Remove only the worktree this run made,** by its exact path:
   `git worktree remove --force <scratch dir>/narrow-<P>`. `--force` is for the files setup and the tests left in it.

A second run starts again at [Run it](#run-it), step 1, with a new worktree.

## Post the result

One plain comment on the PR, pass or fail:

```text
🤖 Lead: narrow heavy run, not gate evidence
Head <full SHA of the commit it ran on>. Only the heavy tests the builder left unrun:
- `<test command>`: <passed | failed>, <counts>
The merge gate still needs the full heavy check.
```

Put no factory record marker in it, not even in a quote or a code fence: the release still reads it there, and it can
void the gate's records. Never cite this comment in a gate record. Post counts and the failing test's name, not the raw
output.

**The gate** needs the full heavy check on its head, as always; a passed narrow run replaces no part of it. Before the
gate, wait for the review and for this run. If the review is done while this run is still in line, you may drop this
run and go straight to the full gate, which runs the same tests: first [clean up](#clean-up-on-every-ending). A failed
narrow run on the current head stops the gate until you have read it and settled it as below.

## Read a failure before you send it back

Read the output of the failed run first, then [clean up](#clean-up-on-every-ending), whatever the cause. Then:

| What you see | Do |
| --- | --- |
| The test or the code is wrong | A fix round for the builder, with the failing test's name and its error lines. If the review is still running, wait for its report and send both lists in one round. The fix round gets its re-review as usual. |
| The tests never started: the lock refused, the claim ran out, setup failed, or a tool is missing on the machine | Not a builder fault, unless the PR broke the setup. Fix the cause and queue again. Post no test result. |
| A slot clash: a port, device or file in use, or a timeout while another heavy run was going outside the lock | Not a builder fault. Queue the same run again when the other run has ended. |
| It looks random: nothing in the PR explains it | Run it once more on the same head, through the recipe again. If it passes, post both results, file a [follow-up](../SKILL.md#follow-ups) for the unstable test, and send nothing back. If it fails the same way, treat it as the first row. |

## When the head moves

The result belongs to the head it ran on, and the comment names that head.

- **Before the tests start:** check the PR head when you wake. If it moved, make the trust check of
  [Run it](#run-it), step 1, for the new head, in the root checkout. Only when it exits 0, check out that SHA in the
  worktree and run on that one; otherwise [clean up](#clean-up-on-every-ending). When the new head no longer needs the
  run, drop it: [clean up](#clean-up-on-every-ending).
- **While they run:** let the run finish, and post it for the head it ran on. Check a failure against the new head
  before you send it back, since the push may have fixed it. Run again only when the new commits change those tests or
  the code they test, and the new report leaves them unrun again. A plain merge of the default branch needs no new run.
