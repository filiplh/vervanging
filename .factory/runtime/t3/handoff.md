# Handoff to a fresh lead

When to hand off is the lead skill's rule (factory-lead › Handoff and resuming). How, in T3:

## 1. Write the handoff record

One comment on the status issue (the open issue labelled `factory:status`; see the lead skill's handoff-and-status reference), headed `Lead handoff <YYYY-MM-DD HH:MM> UTC`. It keeps
what the board cannot rebuild:

- **Outgoing lead:** thread link and id, and its title when it is in the form `Lead Agent #<n> (…)`. A lead the
  owner started by hand is named by its T3 title as it stands.
- **New lead:** the planned title `Lead Agent #<n> (<YYYY-MM-DD>)` and the `clientRequestId` of the launch, both
  worked out before the first `launch-lead` call ([the new lead's title](#the-new-leads-title)); the thread link and id
  are added by editing this comment after step 2.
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

## 2. Release the back-off wakes, then `launch-lead`

Before launching, the outgoing lead releases every back-off wake it owns ([back-off across a
handoff](back-off.md#across-a-handoff)) and its night wake ([`night-wake`](../t3.md#night-wake)): this must be finished before the new lead exists, so the two never race over one wake.
It deletes each follow-up task that ends with its session; the others stay, bound to its thread, and the new lead rebinds them first ([`follow-up`](../t3.md#follow-up)).
Then it launches the new lead, with the title and `clientRequestId` already in the record (step 1):

```
t3_thread_launch
  title:           "Lead Agent #<n> (<YYYY-MM-DD>)"
  message:         <prompt below>
  modelSelection:  { instanceId: <resolved>, provider: <driverKind>, model: <lead model>,
                     options: [{ id: <effort option>, value: <lead effort> }] }
  clientRequestId: "<owner>-<name>-lead-<n>"    # a retry reuses it, after a search (below)
```

### The new lead's title

The outgoing lead works out `<n>` and the date **once**, before its first `launch-lead` call, and writes the planned
title and the `clientRequestId` into the handoff record (step 1) before it calls. Every retry, after an error, a lost
reply or a restart of the outgoing lead, reads them back from the record and reuses both unchanged; it never works
the number out again, and the title never changes between two tries.

**Search before a retry.** T3 does not document what a repeated `clientRequestId` does ([a call cut short](../t3.md#a-call-cut-short-in-an-audit-office)),
so a retry never relies on it. First, once: `t3_thread_list` in this project with `titleContains: "<planned title>"`
and `includeSubagents: false`. A match is the new lead: take its link and id from the list, do not launch, and go on
as if the launch had returned that thread (rename, record, tell the user). Only with no match, on a list read in full
through every `cursor` page, does the outgoing lead call `launch-lead` again, with the same title and
`clientRequestId`. A failed or unfinished search is not "no match": the retry waits until the list has been read. So
a retry can never start a second lead.

- **`<n>`** is one more than the higher of two numbers:
  1. the number of the newest lead named in the latest `Lead handoff` record on the status issue (its new lead, or
     else its outgoing lead), in any of the title forms below;
  2. the highest number among this project's lead thread titles: `t3_thread_list` in this project (no
     `allProjects`, `includeSubagents: false`, `titleContains: "Lead"`, every page through `cursor`). A title counts
     only in one of these forms: `Lead 7`, `Lead #7`, `Lead 7 (…)`, `Lead 7: …`, `Lead Agent #7 (…)`.

  A title starting with `Lead Auditor`, a `Lead: …` title with no number, and a subagent thread never count. When
  neither source gives a number, the new lead is `#1`. A failed query is not "no number": the launch waits until the
  list and the record have both been read.
- **The date** is the machine's local date when the number is worked out, as `YYYY-MM-DD` (`date +%F`), not the UTC
  date of the record's heading.

### The outgoing lead's end date

Right after `launch-lead` has returned the new thread, and only then, the outgoing lead renames **its own** thread
when its title is already in the form `Lead Agent #<n> (<start>)`:

```
t3_thread_update
  action: "rename"                                # no threadId: this thread
  title:  "Lead Agent #<n> (<start> → <end>)"     # <n> and <start> unchanged; <end> = today's local date
```

A failed launch leaves its title untouched, and the active lead is the one title with no end date. When the rename
fails, the outgoing lead says so in its one-line message to the user and carries on: the record, not the title, is
the source.

**Never renamed:** a lead thread the owner started by hand keeps T3's usual name, takes no number and is not renamed
at its handoff; the next lead launched by a handoff counts on from the rule above. No title in an older form (`Lead
14`, `Lead 12 (…)`, `Lead 4: …`) is ever renamed, and no lead ever renames another thread than its own. Only a lead
launched by `launch-lead` gets the `Lead Agent #<n>` form.

Leave out `projectId` and `workspaceStrategy`: the new thread inherits the outgoing lead's project and gets the
project's root checkout, so it passes `check-home`. Leave out the modes: they are inherited. The model comes from the
model policy's lead entry, passed explicitly like every start.

Prompt: "You are the new lead of this project. Load the factory-lead skill, run its session start, and resume from
the latest 'Lead handoff' comment on the status issue (<url>). The outgoing lead is <thread link>; it is relay-only
from now on."

Then rename its own thread ([end date](#the-outgoing-leads-end-date)), edit the record with the new lead's link and
id (and, after a rename, its own new title), and tell the user in one line, with the new thread's `link`.
A timely handoff is a standing rule of the lead skill, so the lead does not ask first.

## 3. The outgoing lead becomes relay-only

1. List its PRs with `list_thread_pull_requests` (its own `threadId`) and `unwatch_pull_request` each open one. The
   new lead watches them again at its session start (`watch_pull_request` on every open PR from `gh pr list`).
2. Its back-off wakes and night wake were already released before the launch (step 2). It never deletes, moves or edits a wake it
   does not own; from now on the new lead owns them all.
3. From then on it takes no action on the board: no labels, merges, comments, starts or gates.
4. `relay`: on each child completion that wakes it, `task_status` for the summary (for a follow-up task that fires before
   the new lead rebinds it, the task's prompt is the message), then:

```
t3_thread_send  threadId: <new lead id>  mode: "queue"
                message: "Relay from <outgoing lead title>: <child title>\n\n<summary, verbatim>"
```

If the outgoing lead restarts or is compacted, it reads the latest handoff record first. When it is named there as
the outgoing lead, it skips the session start, and then:

- **Pending handoff:** the record holds the new lead's planned title and `clientRequestId` but not yet its thread link
  and id. The handoff is unfinished, so the lead is not relay-only yet: it takes no other board action and finishes
  step 2 from where it stopped. It releases any back-off or night wake it still owns, then retries the launch with
  the title and `clientRequestId` read from the record, never a new number or id, searching first
  ([search before a retry](#the-new-leads-title)), so a launch a lost reply already made is not made twice. After the launch returns, it renames its own thread, edits the record and tells the
  user (end of step 2), and only then becomes relay-only (step 3).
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
   [`check-home`](../t3.md#check-home-in-an-audit-office).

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
