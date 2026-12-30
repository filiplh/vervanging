# A child whose turn ended without a report

**A child whose turn ended without a report** (none on its PR or issue). Read its last message once, as in
[`read-child`](../t3.md#read-child).

Look at the PR or issue first, once per wake, whatever woke you: a child may have posted its report there while the
notice that reached you shows an older line (`task_status` still shows it as `summary`,
`latestTerminalSummary: null`; [`result`](../t3.md#result)). A report found there is its result: act on it. Of this page only
the check of a run it left alive still counts, before you end its ledger run.

- **It waits for a run** ("Waiting for <command>, started <time>"): the [`send-report`](../t3.md#send-report-what-every-child-does-at-the-end)
  block forbids this, because on this T3 version the child's session is closed within seconds of its turn's end and
  a background run dies with it ([seen 8 and 10 Dec 2026](verified.md#send-report)). Nothing wakes that child.
  **On every wake, not only when its continuation seems late**, check for such a child that both are still alive:
  - the run: look for its process on this machine (`ps -Ao pid,etime,command`, matching the command it named; when
    several match, `lsof -a -d cwd -p <pid>` shows which runs in the child's worktree);
  - the child: a newer turn in its thread than the waiting line (`read-child`).

  If the child has a newer turn, it is working: leave it alone, on its one open ledger run. If the run is gone (dead or finished) and the child
  has no newer turn, `continue` it at once (its run: slots.md › The one rule): "Your turn ended while <command> was running, and T3 closed your session,
  which stopped the run. Run it again in the foreground, split over several calls if it is longer than one, then push
  and report. Never end your turn while a run of yours is still going." If the run is still alive (it survived the
  close, so it was most likely detached), count the child's slot as busy and check again on your next wake; its end
  will not wake the child, so the check above, not the child, notices when it is gone.
- **Anything else** (no run named, or it simply stopped): it ended its turn without finishing, which the
  `send-report` block forbids but a child can still do. Nothing wakes it, so it holds a slot while doing nothing:
  `continue` it at once. If it stopped on a question or a block, act on that as for any report.
