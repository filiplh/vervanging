# What was verified and what was not

## Findings behind the rules

### `check-home`

**Finding (14 Nov 2026):** a delegated task always runs in the calling thread's own T3 project. `delegate_task` with
a `target.projectId` of another project fails:

> `invalid_request`: "A local task runs in this thread's project. Omit target.projectId, or pass
> target.environmentId to run it in that environment's project."

`target.environmentId` selects another machine, not another project. And `isolation: "worktree"` makes the child's
checkout from the parent thread's checkout. So a lead in a scratch folder, or in another project, cannot start
children in the project's repo.

### `send-report`

**Current finding (T3 0.1.15, 8 and 10 Dec 2026): a background run does not survive the end of a child's turn.**
T3 closes a session (`query.close` in its provider log, `~/.t3/userdata/logs/provider/`) some time after its turn
ends. Measured from each turn's end to the next close, over every provider log from 7 Dec 2026 on (451 closes):

| Session kind | Typical gap | Closes |
| --- | --- | --- |
| Delegated child | under 5 s, mostly 0.2 s | 84 |
| Lead (top-level thread) | 120 s | 16 |
| Any session left idle | 1800 s | 249 |

Only three child turns in those logs ended with a background run still going:
- **7 Dec:** the run finished within a minute and woke the child before any close. It does not show a run surviving
  a close.
- **8 Dec, turn end 08:02:51 UTC:** `query.close` 18 s later, while the run was still going. The run died.
- **10 Dec, turn end 09:21:16 UTC:** `query.close` 44 s later (09:22:00 UTC), with no input in between, while four
  browser checks were running. The run died in the middle of a check, and nothing woke the child until T3 reopened
  its session about four hours later.

No run that was still going at a close survived it. Both early closes came within about a minute of the lead's
session opening on the child's completion notice, though the lead made no call to the child; what sets the 18 s and
44 s is not known. T3's adapter tracks the SDK's background task events, yet `t3_background_wait` returned `matched`
for the 10 Dec run while the child thread's `pendingBackgroundTasks` stayed `[]`, and it only marks the thread as
working: it does not keep the session open. Running the same four checks again in the foreground, inside one turn
(about four minutes), finished. Hence the foreground-only rule in `send-report`.

**No longer true on T3 0.1.15** (kept for the record; the rules no longer rest on it):

**Tested 15 Nov 2026:** a background command started with the shell tool's own option woke its agent when it ended,
in a `delegate_task` child as in a top-level thread (after 95 and 92 seconds, with or without a Monitor). A detached
run (`&`, nohup, setsid) woke nobody. `t3_background_wait` only kept the thread marked working: a child that called it
and ended its turn sat idle until its lead continued it. A turn cannot stay open past one foreground call of about
ten minutes, so a longer run always ended the turn.

**Seen again 18 Nov 2026:** three children on another project ended a turn "waiting for" a run and were each steered
by their lead. Read back from their threads:
- Two builders started their end-to-end run with the shell tool's own background option and ended their turn on it.
  The run's end woke each of them (after about 4 and 25 minutes): the "finished" notice and the child's new turn
  had the same timestamp. The lead's "your turn ended while the run was still going" message arrived 15 and 20
  seconds after that, while the child was already working again.
- A re-reviewer started verify as `( … ) &` inside a background call. That call's "finished" notice came at once
  and said nothing about verify. It then ended its turn on a Monitor that watched the log for an exit line. The lead
  steered it 6 seconds after its turn ended, without checking the run. Whether that Monitor would have woken it is
  not shown.

## The table

| Fact | How it is known |
| --- | --- |
| `t3_thread_read` gives `worktreePath: null` for a thread in the root checkout, with `branch: "main"`; `t3_project_read` gives the path as `workspaceRoot` | Seen on 26 Dec 2026 on T3 0.1.15, on two lead threads in a root checkout |
| `t3_thread_update` with `action: "rename"`, a `title` and no `threadId` renames the calling thread, a delegated child included: it answers with the `threadId`, `action`, the new `title` and `updatedAt`, and `t3_thread_list` (`titleContains`) then lists the thread under the new title | Seen on 15 Dec 2026: a builder renamed its own thread to "Build #839: rename check" and read it back. Renaming another thread by `threadId` was not tried |
| `delegate_task` refuses a `target.projectId` of another project (exact error above) | Seen on 14 Nov 2026 |
| `delegate_task` returns `taskId`, `childThreadId`, `link`, applied `options`, `executedModel` and `next` ("Completion wakes this thread, so end your turn") | Seen on 14 Nov 2026 |
| A child's completion wakes the parent with "Delegated task "<title>" finished" | Seen on 14 Nov 2026 |
| `orchestrator_capabilities` lists instances with `driverKind`, `canRunChildTask`, `canRunCrossProviderChildTask`, `constraints`, models and their effort options (`effort` on Claude, `reasoningEffort` on Codex); two instances of one driver can exist, one disabled | Seen on 14 Nov 2026 |
| A cross-provider review child (`codex` instance, `reasoningEffort`) runs from a Claude lead | Seen on 14 Nov 2026 |
| A top-level child's `t3_thread_send` reaches the lead as a queued message with its sender's thread id | Seen on 14 Nov 2026 |
| A lead thread with a merged linked PR stays unsettled | Seen on 14 Nov 2026 |
| `watch_pull_request` wakes on checks, comments, reviews and conflicts; one watch per PR | Used in daily lead work before the factory existed; tool description |
| No tool re-parents a running child | All T3 tool descriptions read on 14 Nov 2026 |
| `continue` on a finished child returns a new task id; `t3_thread_wait` wakes on a timeout with `next` | Tool descriptions only; to exercise on the test bench |
| `notify`: `steer` reaches a running child's turn, a refused steer is an error the lead sees, and what a steer to an idle thread or a finished child does | Tool description only (the four modes, and "a send to a finished child thread starts a fresh task"); the description does not say what `steer` does without a running turn, so `notify` never steers an idle or finished child. To exercise on the bench |
| `task_cancel` on a task started by an earlier lead | Not known; the description does not say. To exercise on the bench |
| `recover-403` | From the incident; a 403 cannot be triggered on demand, so it is documented, not exercised |
| `back-off` | From the model policy; a usage limit cannot be triggered on demand, so it is documented, not exercised |
| `schedule_task` with `type: "once"` and `bindToCurrentThread: true` posts into the lead thread at `runAt`; an update by `scheduledTaskId` moves it; `list_scheduled_tasks` shows the whole project's tasks | Tool descriptions only; to exercise on the test bench |
| The office forms (`check-home`, `start`, `back-off`, `recover-403`, `launch-lead` and `relay`, `send-report` in an audit office) | Written from the audit design, not yet exercised; the audit engine's validation run is the first to use them |
| T3 with a child's worktree moved into `factory gc`'s quarantine: whether the settled child's thread still opens and reads, and what a continued thread does without its worktree | The thread still opens and reads: `t3_thread_read` answered with status `completed`, `settled: true` and readable items, its `worktreePath` still naming the old, now missing path. A `t3_thread_send` (mode `queue`) was refused before any turn started, with error `thread_not_sendable`: "Couldn't recreate the missing workspace of thread …, so the message was not sent. Could not recreate the worktree for branch '…' at …". T3 tried to recreate the worktree at the old path and could not, because git still had the branch checked out in quarantine; nothing ran, and nothing was left at the old path. `git worktree move` from quarantine back to the old path restored the worktree, clean, on its branch. Seen on 20 Dec 2026, T3 0.1.15, on a settled builder child whose PR was merged and whose worktree was clean, moved by hand as `factory-gc --remove-worktrees` moves it. The same day, `factory-gc-nightly run --dry-run` ended `ok` for 6 repositories, with 0 errors |
