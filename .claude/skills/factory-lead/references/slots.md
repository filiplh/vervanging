# Slot pools

Read it when you start, continue or cancel a child. Every child takes a slot from one pool, by its kind:

| Pool (cap) | Kinds of child |
| --- | --- |
| Builder (`limits.builders`) | builder, fix round, adaptation round, hunter, maintenance lane, architecture review |
| Reviewer (`limits.reviewers`) | first review, re-review, cross-check, designer review, validator |
| Heavy (`limits.heavy`) | a heavy run, through `factory lock heavy` or `factory verify`; it is counted on top of the pool of the child that runs it |

The builder and reviewer pools are shared by every project on the machine: leads, solo sessions and headless runs. A
run in the usage ledger that has started and not ended holds a slot. `factory-usage` below is
`sh .factory/bin/factory-usage`.

## Taking a slot and giving it back

1. **Before the start,** as its own command after the emergency stop check:
   `factory-usage start --slot --spec <spec> --project <project name> --role <role>`, with `--urgent` for urgent work
   and `--claude-logs <folder>` when the adapter names one. In one step it checks the usage reserve, takes the slot and
   records the run. Where another page says `factory-usage may-start` before a start and `factory-usage start` after
   it, this one command replaces both.
   - **0:** the slot is yours; it prints the run id. Start the child now.
   - **4:** the pool is full, and stderr says who holds each slot. Queue the start; a slot that comes free is a reason
     to look again at your next wake, never to poll. The holders can be other projects: tell the user, and post only
     used/cap to GitHub.
   - **3 or 1:** as for `may-start` ([SKILL.md › Usage reserve](../SKILL.md#usage-reserve)). What cannot be read counts
     as full.
   A refusal records no run and uses up nothing.
2. **Start the child, with the run id in it,** where the adapter's `start` and `continue` put it (its title, its request
   id, the first line of its message), so that it can be found by that id when you stop before the next step. When the
   runtime refuses the start: `factory-usage end <id> --not-started`, at once. A lost reply is no refusal: look the
   child up by the run id first ([below](#after-a-restart-match-every-open-run-to-its-child)).
3. **Comment the "started" line** with the run id, right after the start.
4. **When the child is no longer at work:** `factory-usage end <id>`, by the rule below.

## The one rule

**A child at work has exactly one open run. A child that is not at work has none.** At work means: a turn of it runs, or
a process it started in the background is still alive. Wherever a page says to take a slot or to give one back (when a
child reports, is parked, is cancelled, is resumed), this is what it means. It looks at the child as it is now, not at
what happened before, so it holds after a restart too:

- **Before you let a child work** (a start, a fix round, an answer to its question, a resume): does it have an open run?
  Then that is its run. None: `start --slot` first; a full pool queues it. A message that starts no work needs neither.
- **Before you end a run,** see that the child is not at work: its turn is over by the runtime's own answer, and it left
  no process behind (the adapter's late-child check). Then end it at once, before you handle what the child left.
- **A turn that broke off and that you did not cancel** (the runtime was restarted, say) may go on by itself. Keep the
  run open: continue the child, or cancel it first and then end the run.
- **A child found at work without an open run** (you ended it too early): `start --slot` now. Refused with 4: cancel the
  child, queue its `continue`, and tell the user. Its worktree keeps the work.
- **A fresh child that replaces a dead one is another child:** the dead one's run is ended, and it gets its own. Never one
  run for two children, never two open runs for one.

## The role

`--role` decides the pool; the tool knows this table, so never pick a pool yourself:

| Takes | `--role` |
| --- | --- |
| Reviewer slot | `review`, `reviewer`, `re_review`, `cross_check`, `design_review`, `validator`; also read: `validate`, `validation`, `verification`, `audit_validation` |
| One of each | `test`: a validator and a hunter can both have it as their runtime role, so give their own word instead |
| Builder slot | every other role, such as `implementation`, `fix_round`, `research`, `hunter`, `maintenance`, `architecture_review` and a project's own role names |

A dash counts as an underscore.

## Who holds a slot, and stale runs

`factory-usage slots` lists both pools as used/cap, with each holder's project, role, start time and run id. Read it at
session start, when a start is refused with 4, and for the status's In flight section
([handoff-and-status.md](handoff-and-status.md)).

- **A run of your own project that you do not know, or that is marked STALE** (open more than 5 hours): match it to
  its child, as below. A headless run ends its own (`factory-headless runs` lists them).
- **A run of another project** is never yours to end, stale or not. When it keeps the pool full, tell the user which
  project holds it and the command its line names; that project's lead or the user decides.
- **No timer frees a slot,** since a child may outlive any limit.
- **A lead on an older core** is counted but checks nothing: it records its start after the child runs and is never
  refused. So the pool can stand over its cap; you then start nothing until it is below.
- **A lowered cap** stops no child; nothing new starts until fewer run than the cap.

## After a restart: match every open run to its child

A lead can stop between taking the slot, starting the child and posting the "started" comment. The child then works on
with no comment that names it. So at session start, before you put an issue back to ready or start anything again, take
each open run of your own project from `factory-usage slots`. Find its child by the ids in the "started" comment that
names the run; without one, look the run id up in the runtime (the adapter's `read-child`), once. Then:

| What you find | Do |
| --- | --- |
| Its child, at work | It keeps this one open run. No "started" comment yet: post it now, with the ids you found |
| Its child, with proof that it is not at work: the runtime's own answer that its last turn is over, or that round's final report on its PR or issue; and no process of it left | `factory-usage end <id>`, then act on what it left |
| Its child, and nothing says whether it is at work | Leave the run open and look again at the next wake; tell the user |
| No child, or the search failed | Leave the run open. Not finding a child is no proof: it may run where the search does not look, or carry no run id. Tell the user the run (role, since when), what you searched, and the command that frees it: `factory-usage end <id>`. You run it only on their word |

A run stays open for want of proof, however old it is: a slot too few costs time, a slot freed under a running child
breaks the cap.
