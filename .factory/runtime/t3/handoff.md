# Handoff to a fresh lead

When to hand off is the lead skill's rule (factory-lead › Handoff and resuming). How, in T3:

## 1. Write the handoff record

**First: can you edit this comment?** Every change of the handoff's state is an edit of this one comment. In
agent-token mode `on` that edit is the broker's `issue-comment-edit` (its row is in
`.factory/reference/github-access.md`). Run `<bin>/factory-github help` first: a machine whose broker is older than the
verb does not list it. Without the verb there is no handoff: the outgoing lead stays the lead, keeps all its wakes, tells
the user that the machine's broker must be updated first, and launches nothing. `issue-body`, the owner's credentials
and a direct `gh` call never stand in for it.

**Then: do you own a back-off wake?** In agent-token mode `on` the broker edits no back-off record, and a handoff needs
that edit for each open record whose wake the outgoing lead owns ([back-off across a
handoff](back-off.md#across-a-handoff)). So read every open `Back-off record: <provider>` comment on the status issue
before the handoff record is written. When one names the outgoing lead as the owner of its wake, or when they cannot all
be read, there is no handoff: the outgoing lead stays the lead, keeps all its wakes, writes no handoff record, launches
nothing, and tells the user which back-off record is in the way. Only the user can edit it in this mode.

**An edit that was not confirmed** may have changed the record: the broker's exit 5 (`uncertain`), and in either mode
an edit call that failed after it was sent, or was cut off. Read the comment again before anything else. Until it has
been read, nobody knows who leads: launch nothing, send the new lead nothing, delete no wake, and do no lead work. When
it shows the new text, the edit was made: go on from the new state. When it shows the old text, make the same edit again,
and no other edit before it. When that second try is not confirmed either, read the comment again; when it still shows
the old text, make no third try: tell the user that the record cannot be edited, and stay in the state that it shows.
When it cannot be read, wait, read again, and tell the user.

`factory handoff plan --runtime t3 --highest <k>` prints the record to fill in, and `factory handoff check --runtime t3
<record url>` checks it once it is posted. `<k>` is the highest number of source 2 in [the new lead's
title](#the-new-leads-title), or `none` when the whole list was read and no title there has a number. Launch nothing
before the check has run; what each exit of the two asks is the lead skill's handoff-and-status reference › The two
commands. Their fields are declared in `handoff-record.yaml`, next to this file, and explained here. Each field has one
value in one place and the rest is your note, as that reference says: **State** starts with the state's name, **New
lead** has the planned title between its first backticks, and **Outgoing lead** has your title anywhere, marked as you
like. Of several titles in that field, yours is the one with the highest number, leaving out the planned one; so name any
other lead there without `Agent` (`Lead 14`). Write the new lead's thread in its own field only: an id that is in
**Outgoing lead** too is not taken for it.

**Name records in words.** Write "the review record on the PR says merge", never the tag of a review, gate, evidence or
other factory record: in agent-token mode `on` the broker edits no comment that holds a tag, so the handoff's state could
never change again.

One comment on the status issue (the open issue labelled `factory:status`; see the lead skill's handoff-and-status reference), headed `Lead handoff <YYYY-MM-DD HH:MM> UTC`. It keeps
what the board cannot rebuild:

- **Outgoing lead:** thread link and id, and its title when it is in the form `Lead Agent #<n> (…)`. A lead the
  owner started by hand is named by its T3 title as it stands.
- **New lead:** the planned title `Lead Agent #<n> (<YYYY-MM-DD>)` and the `clientRequestId` of the launch, both
  worked out before the first `launch-lead` call ([the new lead's title](#the-new-leads-title)); the thread link and id
  are added by editing this comment at the end of step 2. Until then the handoff is pending.
- **State:** the handoff's state in [the transitions](#the-transitions), `checking` at first, and from `probing` on the
  deadline wake's `scheduledTaskId` and `runAt`. Update it at every change of state, before the other steps.
- **New lead's home:** the choice made in [the new lead's home](#the-new-leads-home): `root`, `same worktree <path>` or
  `new worktree <branch>`. A retry reads it back.
- **Merge queue:** per PR, the next step (for example "gate after the re-review", "rebase").
- **Running children:** issue, role, task id, thread id, branch, and for a child in a back-off record its resume
  count and state. A copy of the "started" comments and the records, for speed; those stay the source.
- **Held issues** with reasons the labels do not show.
- **Open questions** for the user.
- **Temporary rules:** a link to each open back-off record (see
  [back-off across a handoff](back-off.md#across-a-handoff)), the local gate while CI is blocked, anything else in force.
- **Follow-up tasks** the lead owns besides the back-off and night wakes ([`follow-up`](../t3.md#follow-up)): per task
  its `scheduledTaskId`, schedule, what it does, its end, continues or ends with the session.
- **Scripts** the next lead needs: each in its own comment, linked from here; the lead's scratchpad dies with its
  session.

## 2. Check the home, release the wakes, then `launch-lead`

The whole step is runtime `launch-lead`: the home check, the release of the wakes, the launch and the handover.
Nothing is released before it. Where another text says "after the launch returns", it means the state `handed over`.

### The transitions

The handoff is always in one state, kept in the record. Each row gives the state after the event, who coordinates in it,
and who holds the wakes. "Old lead" is the outgoing lead. The steps below only carry out these rows.

| State | Event | Next state | Coordinator | Wakes held |
| --- | --- | --- | --- | --- |
| `checking` | a home is chosen and the deadline wake is armed | `probing` | old lead | old lead: deadline wake only |
| `checking` | no home passes | `stopped` | old lead | old lead: its own |
| `checking` | the deadline wake cannot be armed | `stopped` | old lead | old lead: its own |
| `checking` | the old lead restarts, or the deadline wake fires | `checking` | old lead | old lead: its own |
| `probing` | the home check passed, in the recorded home | `granted` | new lead | old lead: deadline wake only |
| `probing` | the home check failed | `stopped` | old lead | old lead: its own |
| `probing` | the home check passed, in another home | `stopped` | old lead | old lead: its own |
| `probing` | the launch keeps failing | `stopped` | old lead | old lead: its own |
| `probing` | the new lead's turn ended, and its last message has no answer line | `stopped` | old lead | old lead: its own |
| `probing` | no answer by the deadline | `stopped` | old lead | old lead: its own |
| `probing` | the old lead restarts before the deadline | `probing` | old lead | old lead: deadline wake only |
| `probing` | the new lead restarts | `probing` | old lead | old lead: deadline wake only |
| `granted` | the new lead's link is in the record | `handed over` | new lead | new lead: its own |
| `granted` | the old lead restarts, or the deadline wake fires | `granted` | new lead | old lead: deadline wake only |
| `granted` | the new lead restarts | `granted` | new lead | old lead: deadline wake only |
| `handed over` | the old lead restarts, or the deadline wake fires | `handed over` | new lead | new lead: its own |
| `handed over` | the new lead restarts | `handed over` | new lead | new lead: its own |
| `stopped` | a late answer | `stopped` | old lead | old lead: its own |
| `stopped` | the old lead restarts, or the deadline wake fires | `stopped` | old lead | old lead: its own |
| `stopped` | the new lead restarts | `stopped` | old lead | old lead: its own |

The answer line is the last line of the new lead's own last message: `Home check passed: <home path>` or
`Home check failed: <what failed>`. The outgoing lead reads it in the new thread; no message sent to it is an answer.

A thread's **home path** is its `worktreePath`. For a thread in the root checkout T3 gives `worktreePath: null`
([seen](verified.md#the-table)); its home path is then the workspace root from `t3_project_read`.

"Its own" wakes are a lead's back-off wakes and night wake. Follow-up tasks stay bound to the old lead until the
handover.

### The new lead's home

The new lead gets the same kind of home as the outgoing lead ([`check-home`](../t3.md#check-home-the-lead-lives-in-its-project)).
The outgoing lead checks its own home first. A home passes when `git status --porcelain` prints nothing and:

- **root checkout:** it is on the default branch, and `git pull --ff-only` succeeds;
- **home worktree:** after `git fetch origin`, `git merge --ff-only origin/<default>` succeeds, and
  `git rev-parse HEAD origin/<default>` prints one commit twice.

Run the status and the branch check first. When one fails in the root checkout, the owner is working there: run nothing
else in it. Never clean, stash or switch a home to make it pass.

| Outgoing lead's home | `workspaceStrategy` |
| --- | --- |
| root checkout, passes | left out: the new thread gets the root checkout |
| home worktree, passes | `{ type: "existing_worktree", worktreePath: <the outgoing lead's worktreePath> }` |
| either one, does not pass | `{ type: "worktree", baseRef: "origin/<default>", startFromOrigin: true, branch: "lead-home-<n>" }`: a new, clean home worktree |

In agent-token mode `on` or `staged` only the root checkout is a home: when it does not pass, no home passes, and the
handoff goes to [`stopped`](#to-stopped).

Two leads can share one home worktree, as they share the root checkout, because only one works in it. Until the
handover the outgoing lead edits and runs nothing there, since the new lead's check may move it to `origin/<default>`.
After the handover it writes nothing there.

### Release and launch

1. **Arm the deadline wake**, 20 minutes from now, as a [`follow-up`](../t3.md#follow-up) task. It wakes the outgoing
   lead whatever the new lead does:

```
schedule_task
  title:               "Follow-up: <outgoing lead thread id>: handoff deadline"
  schedule:            { type: "once", runAt: "<now + 20 minutes, UTC>" }
  bindToCurrentThread: true
  prompt:              "Handoff deadline. Read the handoff record <record url> and act on its state, as the
                        transitions in the runtime adapter's handoff say."
  clientRequestId:     "<owner>-<name>-lead-<n>-deadline"
```

2. Write the state `probing` in the record, with the wake's id and `runAt`.
3. **Release** every back-off wake it owns ([back-off across a handoff](back-off.md#across-a-handoff)) and its night
   wake ([`night-wake`](../t3.md#night-wake)). This is finished before the new thread exists, so the two leads never race
   over one wake.
4. **Launch** the new lead, with the title and `clientRequestId` already in the record (step 1):

```
t3_thread_launch
  title:           "Lead Agent #<n> (<YYYY-MM-DD>)"
  message:         <prompt below>
  workspaceStrategy: <from the table above; left out for the root checkout>
  modelSelection:  { instanceId: <resolved>, provider: <driverKind>, model: <lead model>,
                     options: { <effort option>: <lead effort> } }
  clientRequestId: "<owner>-<name>-lead-<n>"    # a retry reuses it, after a search (below)
```

### The new lead's title

`factory handoff plan` works out `<n>`, the date and the `clientRequestId` by the rule below: it reads source 1 itself,
and source 2 is the `--highest` you pass. By hand only when the lead skill's table for the two commands says so.

The outgoing lead works out `<n>` and the date **once**, before its first `launch-lead` call, and writes the planned
title and the `clientRequestId` into the handoff record (step 1) before it calls. Every retry, after an error, a lost
reply or a restart of the outgoing lead, reads them back from the record and reuses both unchanged; it never works
the number out again, and the title never changes between two tries.

**Search before a retry.** T3 does not document what a repeated `clientRequestId` does ([a call cut short](../t3.md#a-call-cut-short-in-an-audit-office)),
so a retry never relies on it. First, once: `t3_thread_list` in this project with `titleContains: "<planned title>"`
and `includeSubagents: false`. A match is the new lead: take its link and id from the list, do not launch, and go on
as if the launch had returned that thread, with [its home check](#the-new-leads-home-check). Only with no match, on a
list read in full through every `cursor` page, does the outgoing lead call `t3_thread_launch` again, with the same
title and `clientRequestId`. A failed or unfinished search is not "no match": the retry waits until the list has been read. So
a retry can never start a second lead.

- **`<n>`** is one more than the higher of two numbers:
  1. the number of the newest lead named in the latest handoff record on the status issue, headed `Lead handoff` or
     `Stopped lead handoff` (its planned new lead, or else its outgoing lead), in any of the title forms below. A
     stopped record counts even when no thread was made, so every attempt has its own title, `clientRequestId`s and
     `lead-home-<n>` branch;
  2. the highest number among this project's lead thread titles: `t3_thread_list` in this project (no
     `allProjects`, `includeSubagents: false`, `titleContains: "Lead"`, every page through `cursor`). A title counts
     only in one of these forms: `Lead 7`, `Lead #7`, `Lead 7 (…)`, `Lead 7: …`, `Lead Agent #7 (…)`.

  A title starting with `Lead Auditor`, a `Lead: …` title with no number, and a subagent thread never count. When
  neither source gives a number, the new lead is `#1`. A failed query is not "no number": the launch waits until the
  list and the record have both been read.
- **The date** is the machine's local date when the number is worked out, as `YYYY-MM-DD` (`date +%F`), not the UTC
  date of the record's heading.

### The outgoing lead's end date

Right after the handover message ([to `granted`](#to-granted)), and only then, the outgoing lead renames **its own**
thread when its title is already in the form `Lead Agent #<n> (<start>)`:

```
t3_thread_update
  action: "rename"                                # no threadId: this thread
  title:  "Lead Agent #<n> (<start> → <end>)"     # <n> and <start> unchanged; <end> = today's local date
```

A failed launch or a stopped handoff leaves its title untouched, and the active lead is the one title with no end
date. When the rename fails, the outgoing lead says so in its one-line message to the user and carries on: the record, not the title, is
the source.

**Never renamed:** a lead thread the owner started by hand keeps T3's usual name, takes no number and is not renamed
at its handoff; the next lead launched by a handoff counts on from the rule above. No title in an older form (`Lead
14`, `Lead 12 (…)`, `Lead 4: …`) is ever renamed, and no lead ever renames another thread than its own. Only a lead
launched by `launch-lead` gets the `Lead Agent #<n>` form.

### The prompt

Leave out `projectId`: the new thread inherits the outgoing lead's project. Leave out the modes: they are inherited. The
model comes from the model policy's lead entry, passed explicitly like every start.

Prompt: "You are the new lead of this project, but not yet in charge. The outgoing lead is <thread link>, thread id
<id>; it is still the lead. The handoff record is <record url>. Load the factory-lead skill and run only the Runtime and
Setup steps of its session start: they check your home. Change nothing on the board and start nothing. When the
check is done, wake the outgoing lead with `t3_thread_send` (`mode: "queue"`): `Home check done, read my thread`. Then
end your turn. The last line of your last message is your answer: `Home check passed: <home path>`, or `Home check
failed: <what failed>`. The home path is your thread's `worktreePath`, or the workspace root from `t3_project_read` when
that is `null`. When the outgoing lead sends `Handover: you are the lead`, run the whole session start and resume
from the handoff record. From then on the outgoing lead is relay-only. After a restart or a summary, read the state in
the handoff record first: you are the lead only when it says `granted` or `handed over`. When it says `probing`, you are
not the lead: end your turn with your answer line again. When it says `stopped`, or you were told `Handoff stopped`, you
never take over, whatever arrives later."

### The new lead's home check

In `probing` the outgoing lead is still the lead, but it starts, gates and merges nothing new. This lasts until the
deadline at most.

- **Wait.** Call `t3_thread_wait` on the new thread. On a timeout, call it again while the deadline has not passed, or
  end the turn when the result has a `next`. The new lead's message or the deadline wake then wakes the outgoing lead.
  That message is only a wake: it may arrive late, since a queued message waits for the running turn to end, and it
  never decides anything.
- **At every wake,** compare the time with the deadline first. Past it, the event is "no answer by the deadline", even
  when the deadline wake itself did not fire.
- **Before the deadline, read the new thread** (`t3_thread_read`, `limit: 1`) when the wait returns or a wake comes. While
  its turn still runs, there is no answer yet: go on waiting. When its turn has ended, its last message decides: the
  answer line, or no answer line. A message that was cut off is read in full first.
- **At "passed",** the same read gives the thread's `worktreePath`. Work out its home path: `null` is the workspace root.
  That path must equal the path in the answer line, and fit the recorded home: for `root` the workspace root, for `same
  worktree` the recorded path, for `new worktree` any path but the workspace root. Anything else is another home.

Then take the one row that fits: [to `granted`](#to-granted) or [to `stopped`](#to-stopped).

#### To `granted`

Only on: the home check passed, in the recorded home. In this order:

1. Write the state `granted` in the record. Until this edit has succeeded, nothing is handed over.
2. `t3_thread_send` to the new lead, `mode: "queue"`: "Handover: you are the lead".
3. Rename its own thread ([end date](#the-outgoing-leads-end-date)), and delete each follow-up task that ends with its
   session. The others stay, bound to its thread, and the new lead rebinds them first
   ([`follow-up`](../t3.md#follow-up)).
4. Edit the record: the new lead's link and id, its own new title after a rename, and the state `handed over`. Then run
   `factory handoff check --runtime t3 <record url>` and repair what it names. Whatever it prints, the handover stands
   and steps 5 and 6 follow.
5. Delete the deadline wake.
6. Tell the user in one line, with the new thread's `link`. When the two share a home worktree, add: "Do not delete the
   old lead's thread together with its worktree; the new lead works there."

A restart or the deadline wake in `granted` does these steps again from 2. A second message changes nothing. In
`handed over`, only steps 5 and 6 can be left.

#### To `stopped`

On every other ending of `checking` or `probing`. The outgoing lead stays the lead. In this order:

1. Edit the record: the heading becomes `Stopped lead handoff <YYYY-MM-DD HH:MM> UTC`, the state `stopped`, and the
   reason. No lead resumes from it, and this attempt is never granted any more.
2. When there is a new thread (search for the planned title when the launch reply was lost), `t3_thread_send` to it,
   `mode: "queue"`: "Handoff stopped. You never take over. Rename your own thread to `Lead Agent #<n> (<YYYY-MM-DD>,
   stopped)` and do nothing else".
3. Take the released wakes back: arm each back-off wake as [the new lead would](back-off.md#across-a-handoff), and arm
   the night wake when night work is queued.
4. Delete the deadline wake.
5. Tell the user in one line what failed, and go back to normal work with a wake scan (after a restart: the
   session start).

A restart or the deadline wake in `stopped` finishes the steps that are left. A late answer changes nothing: send
"Handoff stopped" again, even when the answer says that the home check passed. A later try is a new handoff, with a new
record and the next number ([the new lead's title](#the-new-leads-title) counts stopped records too). When this home was
the one that failed, it uses a new worktree.

A timely handoff is a standing rule of the lead skill, so the lead does not ask first.

**Not verified** (tool descriptions only, read on 26 Dec 2026; no handoff was run with them): `existing_worktree` on a
worktree another thread uses, `branch` with a new worktree in a lead's launch, what `t3_thread_wait` does after a
`next`, and a `once` task that wakes its own thread, also when the machine slept at `runAt`. What T3 does with a shared
worktree when one of its threads is deleted is not known. The home check catches a wrong home before the handover, and
the deadline is also checked at every other wake.

### The new lead checks the record

At every session start and resume after the handover: `factory handoff check --runtime t3 <record url> --title "<title>"`.
The record's url is in the launch prompt. The title is the `title` that `t3_thread_read` gives for its own thread, the
read [`check-home`](../t3.md#check-home-the-lead-lives-in-its-project) already makes. In `probing` it does not run it: the
state in the record decides who leads, never this check. What to report is the lead skill's handoff-and-status
reference › Taking over. When the titles differ, it reports that and renames no other thread.

## 3. The outgoing lead becomes relay-only

1. List its PRs with `list_thread_pull_requests` (its own `threadId`) and `unwatch_pull_request` each open one. The
   new lead watches them again at its session start (`watch_pull_request` on every open PR from `gh pr list`).
2. Its back-off wakes, night wake and deadline wake are gone (step 2). It never deletes, moves or edits a wake it
   does not own; from now on the new lead owns them all.
3. From then on it takes no action on the board: no labels, merges, comments, starts or gates.
4. `relay`: on each child completion that wakes it, `task_status` for the summary (for a follow-up task that fires before
   the new lead rebinds it, the task's prompt is the message), then:

```
t3_thread_send  threadId: <new lead id>  mode: "queue"
                message: "Relay from <outgoing lead title>: <child title>\n\n<summary, verbatim>"
```

If the outgoing lead restarts or is compacted, it reads the latest handoff record first. When it is named there as
the outgoing lead, it does this before any session start. It runs the session start only when the handoff ends in
`stopped`, since it is then still the lead:

- **Pending handoff:** the record holds the new lead's planned title and `clientRequestId` but not yet its thread link
  and id. The lead takes no other board action and goes on from the record's state ([the
  transitions](#the-transitions)):
  - `checking`: go on with [the new lead's home](#the-new-leads-home). Search for a deadline wake it already armed
    (`list_scheduled_tasks`) before it arms one. When that wake has already fired, arm a new one, with `-2` (then `-3`)
    after its `clientRequestId`.
  - `probing`, past the deadline: [to `stopped`](#to-stopped). Before the deadline: finish the release, [search before a
    retry](#the-new-leads-title), so a launch a lost reply already made is not made twice, and launch only with no match,
    with the title, `clientRequestId` and home from the record. Then [the new lead's home
    check](#the-new-leads-home-check). The deadline does not move.
  - `granted`: finish [to `granted`](#to-granted). Only then is it relay-only (step 3).
- **Otherwise** the record names the new lead's thread: it stays relay-only.

## Can T3 redirect a child's completion to the new lead? No

Checked on 14 Nov 2026. A `delegate_task` child's completion wakes only the thread that started it, and
no T3 tool moves a running child to another parent:

| Tool | Why it does not redirect |
| --- | --- |
| `delegate_task` | the parent is fixed at start; `task_status` reads only "a delegated task you started" |
| `t3_thread_transfer` | copies or merges context between threads (`fork`, `merge_back`); the child's parent stays the same |
| `t3_thread_launch` (`delegatedFrom`) | sets a relationship when a new thread is created; it cannot change an existing child |
| `t3_thread_configure`, `t3_thread_update` | change model or title only |

So the plan's fix stays the main path, and the adapter keeps a minimal relay as a safety net:

1. **Main path:** every child posts its final report on the issue or PR (`send-report`). The new lead reconciles from
   the board and never needs the thread.
2. **Late report:** the new lead reads the child's thread once (`read-child`), with the ids from the "started"
   comment.
3. **Relay:** the outgoing lead forwards completions, as above. It is no longer the only path, so a settled outgoing
   lead (the 2.5-hour gap of 13 Nov) loses nothing.

Two T3 behaviours may let the new lead take over children directly. Neither is relied on until the test bench
exercises it:

- `continue` (`t3_thread_send` to a finished child) returns a new task id to the sender, so the new lead seems to own
  any follow-up it sends.
- `t3_thread_wait` on a child's thread (`untilDelegatedWorkSettled: true`) says "on timeout, with `next` end your
  turn", which suggests a wake when that thread settles.

## In an audit office

The [office form](../README.md#office-forms) of `launch-lead` and `relay`. When a Lead Auditor hands over is its
skill's rule. An office has no status issue, so nothing above that writes to GitHub applies; the rest holds.

1. **The handover note** is stored with `factory-audit handover` as `handover.md` in the audit's store, then
   `factory-audit checkpoint`. It keeps what the store cannot show: the outgoing Lead Auditor's thread link and id
   (the new one's is added by storing the note again after step 2), open questions for the owner, calls it made, and
   anything in force. It names each open recovery record (`recovery/<provider>.md`) and, for each child in one, its
   resume count and state. Running children's ids are in the store already (`factory-audit status`), and the note
   does not replace them.
2. **Release the wakes, then launch.** Before the launch, the outgoing Lead Auditor releases every back-off wake it
   owns ([back-off.md › In an audit office](back-off.md#in-an-audit-office)), so the new one arms them again from the
   records and the two never race over one wake. Then it launches the new Lead Auditor with the `t3_thread_launch`
   call above, with the title `"Lead Auditor <n>: <audit id>"`, the Lead Auditor's model and effort from the model
   policy, and the `clientRequestId` `"<audit id>-lead-<n>"`. Leaving out `projectId` and `workspaceStrategy` gives
   it the office's project and root checkout, so it passes the office's
   [`check-home`](../t3.md#check-home-in-an-audit-office). An office has no home worktree, so the transitions, the
   choice of a home and the home check of step 2 above do not apply: this prompt hands over at once.

   Prompt: "You are the new Lead Auditor of audit <audit id>. Load the factory-audit skill, run its session start,
   and resume from the handover note in the audit's store and `factory-audit status <audit id>`. The outgoing Lead
   Auditor is <thread link>; it is relay-only from now on."

   Then store the note again with the new Lead Auditor's link and id, and tell the owner in one line, with the new
   thread's `link`.
3. **The outgoing Lead Auditor becomes relay-only.** It has no PRs to unwatch. From then on it writes nothing to the
   store and starts, cancels and moves nothing. `relay` is the call above, unchanged: on each child completion that
   wakes it, `task_status` for the summary, then `t3_thread_send` to the new Lead Auditor with `mode: "queue"`. After a
   restart or a compaction it reads the latest handover note first; when it is named there as the outgoing Lead
   Auditor, it stays relay-only.

The main path is the same as for a project: every office child stores its report in the store
([`send-report` in an audit office](../t3.md#send-report-in-an-audit-office)), so the new Lead Auditor rebuilds from
the store and never needs the relay; a late report is read once with `read-child`, with the ids from the store.
