# `recover-403`

**What it is:** a child dies with "Failed to authenticate. API Error: 403" and an "Attention Required" page. It is the
bot protection in front of the model API, not a real authentication problem, and it passes. In the incident that
taught this, one child thread failed on every resume, even with a fresh context, while new children worked.

Recover at once, without asking the user and without halting the board:

1. **Resume once,** at once, so the child keeps its open run (ended already: `start --slot` first; `factory-lead` ›
   references/slots.md › The one rule). `continue` the child's thread: "Resume: your last turn stopped on a transient 403
   from the model API. Continue issue #<N> where you stopped; your worktree and branch are as you left them." Do not set
   `freshContext`: it did not help. Comment the new task and run ids on the issue.
2. **If the resumed turn dies on the same error, save the work.** `t3_thread_read` on the child's thread (`limit: 1`)
   gives `worktreePath` and `branch`. Save every commit not on the remote and every uncommitted change, outside the
   worktree, in a place that survives a lead handoff:

   `<out>` is the save folder, an absolute path: `<your home folder>/.factory/patches/<owner>-<name>/<N>-<UTC time as
   YYYYMMDDTHHMMSSZ>`. Fill it in once and write the same text, inside double quotes as shown, in every command below and in the brief of step 3.

   ```sh
   mkdir -p "<out>"
   git -C "<worktreePath>" fetch -q origin
   base=$(git -C "<worktreePath>" rev-parse -q --verify origin/<branch> || git -C "<worktreePath>" merge-base HEAD origin/<default branch>)
   git -C "<worktreePath>" format-patch -q -o "<out>/commits" "$base..HEAD"
   git -C "<worktreePath>" add --all --intent-to-add          # so new files appear in the diff
   git -C "<worktreePath>" diff HEAD --binary > "<out>/uncommitted.patch"
   ```

   Never paste a patch into an issue or PR comment. If both are empty, skip to step 3 without a patch.
3. **Start a fresh child** with the same spec: a 403 is not a depth problem, so no escalation. It is another
   child: end the dead one's run, then `factory-usage start --slot`. When the pool is full by then, queue it,
   and post the comment of step 4 now with the patch folder, so that a restarted lead does not build the work again. Its
   brief is the normal brief plus:

   ```
   Continue issue #<N> on branch <branch>. Earlier work is saved in <out>.
   git fetch origin && git switch -c <branch>-resume origin/<branch>      # branch never pushed: from origin/<default branch>
   git am "<out>"/commits/*.patch                                 # only if that folder has files
   git apply --index "<out>/uncommitted.patch"                    # only if the file is not empty
   Push with: git push origin HEAD:<branch>
   ```

4. **Tell people.** Comment on the issue (cause, the new task, thread and run ids, the patch folder) and tell the user in
   one line. Do not ask.
5. **If the fresh child also dies on a 403**, it is not transient. Start nothing more on that provider, tell the user,
   and wait. Never move the work to another provider or model.

The dead child's worktree stays until its PR is merged or closed; worktree clean-up removes it then. The patch folder
can go at the same time.

## In an audit office

The [office form](../README.md#office-forms). The cause and the rule are the same: recover at once, without asking the
owner. A turn ended by the provider's content flag is not a 403: its resume message is in
[`continue`](../t3.md#continue) (a turn ended by a provider's content flag, in an audit office). Nothing goes to GitHub, and nothing is saved as patches: an audit child has no branch, and what it filed is
already in the store.

1. **Resume once.** `continue` the child's thread, with the message's first line `request <request id>` and the
   same id as `clientRequestId` ([`t3.md`](../t3.md#a-call-cut-short-in-an-audit-office)): "Resume: your last turn
   stopped on a transient 403 from the model API. Continue scope <scope id> of audit <audit id> where you stopped;
   what you filed is in the store." (a validator: "Continue the validation of candidate <candidate id> of audit
   <audit id>"). A Codex child's message ends with the confinement resume line, so the resumed turn checks again
   ([`continue`](../t3.md#continue), a Codex child in an audit office). Do not set `freshContext`.
   The new task id goes into the store, not an issue comment.
2. **If the resumed turn dies on the same error, start a fresh child** with the same spec, with no escalation; it
   takes over the dead child's place in the audit's share. When the dead child has a line in a back-off record, the
   fresh child takes over its line and its count ([back-off.md › In an audit office](back-off.md#in-an-audit-office)).
   A specialist and a validator are kept apart: a scope's brief, `scope start` and every scope state change are for
   a specialist only. A Codex child goes by the Lead Auditor's skill, "A Codex child", first: when none of its
   thread's turns brought a confinement line, the Lead Auditor stores `cannot-tell` for its last turn, starts no more
   Codex children and tells the owner, and the fresh child starts only on their acceptance by name.
   - **A specialist:** the fresh child works on the same scope. Its brief is the scope's normal brief plus the
     candidates already filed for that scope (`factory-audit candidate list`): "This scope was started before and
     stopped on a transient error. Already filed for it: <candidate ids>. Do not file them again; continue from what
     they do not cover." `factory-audit scope start` records the new task and thread ids.
   - **A validator:** the fresh child validates the same candidate. Its brief is the normal validator brief with that
     candidate's packet, and nothing from the scope's discovery brief. Its ids are recorded with its candidate, as at
     every validator start ([`start` in an audit office](../t3.md#start-in-an-audit-office)). The candidate keeps its
     validator assignment, and the specialist's scope is left as it is.
3. **Record and tell.** `factory-audit recovery` records what was done in `recovery/<provider>.md` in the store: the
   cause, the dead child's thread id, the new task and thread ids, and the candidates already filed. Tell the owner in
   one line in the Lead Auditor's thread. Do not ask.
4. **If the fresh child also dies on a 403**, it is not transient. Start nothing more on that provider, record it the
   same way, tell the owner, and wait. Never move the work to another provider or model.
