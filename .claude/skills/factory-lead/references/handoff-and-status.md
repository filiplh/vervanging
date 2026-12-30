# Handoff, relay and the status issue

The runtime adapter holds the mechanics (its "Handoff to a fresh lead" section): the handoff record's fields, the
launch, how the outgoing lead unwatches its PRs and relays, and how back-off wakes and follow-up tasks change owner.
This file says what the lead decides and writes.

## When to hand off

Hand off **at the first quiet point** (no gate or merge in progress, no PR mid-update) after **any** of:

- the harness has summarised the conversation **twice** since you started;
- you have run **2 days**, counted from your `Lead handoff` record, or from the first status comment when there is
  none (`factory handoff-due` exits 3, and `factory status` shows "handoff due");
- a big new wave of starts is about to begin.

The harness may say that a summarised conversation needs no early wrap-up or handoff mid-task. That means: never drop
a task halfway. It does not cancel this rule, which still applies at the next quiet point. Better one step early than
late. A timely handoff is a standing rule, so you do not ask first; you tell the user.

Handoff is cheap because almost everything is on the board already: labels, "started" comments, review markers,
evidence comments, back-off records. The record keeps only what the board cannot rebuild.

### The handoff check

`factory handoff-due` turns the time case into a check, so it does not hang on remembering the prose. Run it in every
wake scan and right after each summary of the conversation (the resume step); act on exit 3 at the next quiet point.
It reads the status issue and its comments (two reads), posts nothing, and prints one line, plus the line about an
edited status issue body when there is one ([below](#the-line-about-an-edited-body)):

- exit 3, `handoff due: lead since <time> UTC (<source>), over 2 days; hand off at the next quiet point, starting with
  factory handoff plan`;
- exit 0, `handoff not due: ...; due after <time> UTC`;
- exit 1, `cannot tell (<why>)` on stderr: a failed read, no status issue or several, or no time to count from. Find
  your start by hand (your handoff record, the first status comment) and apply the trigger yourself.

It counts the time exactly as the status update's "Lead since" line does (one function behind both), so the two never
disagree. The summary case stays prose, since no tool sees the harness's summaries: the check running right after
each one is the moment to count them.

## Handing off

Build the handoff from `factory handoff plan` and these steps only. A project note or a memory that lists handoff steps
never replaces them.

**The record must be editable.** Each change of the handoff's state is an edit of the same comment. In agent-token mode
`on` that edit is the broker's `issue-comment-edit`
([github-access.md](../../../../.factory/reference/github-access.md)). Where you cannot make it (the machine's broker is
older than the verb: `<bin>/factory-github help` does not list it), do not hand off: you stay the lead, keep your wakes,
tell the user that the broker must be updated first, and launch nothing. Replacing an issue's body, the user's
credentials or a `gh` call around the broker is never the way round it.

**No handoff while you own the wake of an open back-off record, in agent-token mode `on`.** The handoff would have to
edit that record, and the broker does not. Read the open back-off records before step 1. When one names you as the owner
of its wake, or when they cannot all be read, you stay the lead, keep your wakes, write no handoff record, launch nothing,
and tell the user which record is in the way.

**An edit that was not confirmed** (the broker's exit 5, `uncertain`, or an edit call that failed after it was sent or was
cut off) may have changed the record. Read the comment again before anyone decides who leads, and go on as the adapter
says. After a second try that was not confirmed and did not change the record, make no third one: tell the user.

1. **Compound first.** Run `factory-compound` (lead-handoff trigger) over the temporary rules in force and the calls you
   made: each one it makes permanent goes through its destination and gate, and is no longer temporary; the rest end
   with your session and are listed below as ending. A compound run still waiting on a gate or a draft stays on the
   board, and the record points to it.
2. **Write the record.** `factory handoff plan --highest <k>` prints it: the heading `Lead handoff <YYYY-MM-DD HH:MM>
   UTC`, the new lead's title and request id, the adapter's fields and `Compound`. The adapter says how to find `<k>`,
   the highest number among the lead thread titles, and which `--runtime` to add. Save the output, fill in every field
   (`none` where there is nothing; `Compound` with the outcome of step 1), and post it as one comment on the status
   issue. Then run `factory handoff check <its link>`, before anything is launched. What each exit asks of you is in
   [the two commands](#the-two-commands). Name review, gate, evidence and other factory records in words, never by
   their tag: in agent-token mode `on` a record that holds a tag cannot be edited afterwards, so its state could never
   change. What only you know goes in the record:
   - the merge queue with the next step per PR ("gate after the re-review", "update with the default branch, then
     gate", "waits for a reviewer slot");
   - the review queue (PRs waiting for a reviewer slot), in order;
   - held issues and the reasons labels do not show;
   - open questions to the user, with your recommended answers;
   - temporary rules in force, after the compound run above ("local gate while CI is refused", a lower slot count
     while the machine struggles, an open back-off record), each marked as continuing or ending with your session;
   - calls you made that a child is waiting on;
   - every follow-up task you own, apart from the back-off and night wakes (a scheduled task you created for a promised
     later check, see [Keeping the user informed](../SKILL.md#keeping-the-user-informed)): its id, schedule, what it
     does, when it ends, and whether it continues or ends with your session;
   - scripts the next lead needs, each in its own comment, linked from the record;
   - the outgoing lead in its `Lead Agent #<n> (…)` title when it has one (a lead the user started by hand keeps its
     own name), and the new lead's planned title, so the next lead can read the number from it.
3. **Hand over with runtime: `launch-lead`**, on `models.agents.lead`, with the adapter's prompt. Release no wake and
   delete no follow-up task before it: the adapter does each at its moment, in this order:
   - check the new lead's home; when none passes, nothing is released;
   - release your back-off wakes and night wake, then launch the new lead, which only checks its home and answers;
   - hand over when it passed. Only then delete each follow-up task that ends with your session. A task that continues
     stays, listed in the record: it can only be bound to a thread from that thread, so the new lead rebinds it. Never
     leave one out of the record.

   **On any failure, or no answer by the deadline,** you stay the lead: the adapter marks the record as stopped, tells
   the new thread never to take over, and gives you your back-off wakes and night wake back. Go on with normal work, and
   hand off again later with a new record.

   The new lead's title is `Lead Agent #<n> (<YYYY-MM-DD>)`: the number and the local date are worked out once, before
   the first launch, and written with the launch's request id into the record, so a retry reuses both. Before any
   retry, look for a thread with the planned title first and launch again only when there is none, so a retry never
   starts a second lead (the adapter says where `<n>` comes from and how to search).
4. Right after the handover, add your end date to your own title, `Lead Agent #<n> (<start> → <end>)`, only
   when your title is already in that form. Edit the record with the new lead's link, and tell the user in one line
   with that link. A thread the user started by hand, and any title in an older form, is never renamed. After your
   last edit of the record, run `factory handoff check <its link>` again and repair what it names. It never undoes the
   handover.
5. **Become relay-only** (below).

### The two commands

`factory handoff plan` and `factory handoff check` only read: they post nothing, change no state and give nobody the
lead. One lead coordinates at a time, by the adapter's states; two leads that both ran `plan` would both get a draft, so
the command is no lock. What to do after each exit:

| Command, exit | What it means | What you do |
| --- | --- | --- |
| `plan`, 0 | the draft is on stdout | step 2 |
| `plan`, 64 | an argument is missing or wrong | correct it. `--highest none` only when the whole title list was read and no title has a number; a failed read is never `none` |
| `plan`, 3 | the latest handoff is pending, or its record does not say how it ended | start no new one. Resume that attempt from its state, with its saved title and request id ([Relay](#relay), after a restart); when the record is unclear, first look for its thread with the adapter's search. Write only a state that the adapter's steps have really reached, never one that makes `plan` succeed. One case: the record's state already gives **you** the lead, and its outgoing lead never wrote the last step. That step is your own thread's link and the state that goes with it: write both, then run `plan` again. A thread that the record does not give the lead never does this |
| `plan`, 1 | `cannot tell`: there is no draft | you stay the lead and launch nothing. After a failed read, run it again later. Only when the adapter's file is missing or broken, and the record and the title list have both been read, write the record by hand with the adapter's rules, and tell the user |
| `check`, 0 | every part is there | go on |
| `check`, 2 | one line per part to repair | edit the record and check again. After a second exit 2, go on and tell the user the lines |
| `check`, 1 or 64 | it did not check | correct a wrong argument; otherwise go on and tell the user what it printed |

**`check` is advice.** Going on after its exit 1 or 2 is the one exception to the rule that a tool's refusal is never
passed by hand, and it covers this check only. It never stands in for a step of the adapter: the home check, each edit of
the state that must succeed, the full search before a retry, the deadline and the emergency stop hold whatever it
printed. A failed read of the threads or the record is still never "no match".

**One value per field, the rest is your note.** Each value stands in one place and is read whole. What else you write in
the field is never read, whatever states or titles it names:

- **the state:** its name, first in the field, up to a comma, semicolon, colon, full stop, bracket, dash or line break
  (`handed over (granted 20:19 UTC, the wake is deleted)` is handed over; `handed over at 20:19` is no state);
- **the planned title:** all of the text between the first backticks in the new lead's field, where `plan` writes it;
- **the outgoing lead's end date:** in its own title, `Lead Agent #<n> (<start> → <end>)`, anywhere in its field, plain
  or marked. Of several titles there, its own is the one with the highest number, leaving out the new lead's planned
  number; so name any other lead in that field without `Agent` (`Lead 14`), which is never read as a title;
- **ids and links:** whole, anywhere in their field. The new lead's thread is an id that the outgoing lead's field does
  not have, so write it in the new lead's field only.

A repair line says what was expected and what was found.

`check` reads the form, not the truth: that a field is filled in, not that the compound run took place; that the end
date is in the record, not that the thread was renamed. A heading more than 30 minutes from the time the comment was
posted is named, because the 2 days count from the heading. Keep the heading's time when you edit the record, except to
repair it.

## Relay

An outgoing lead does only this, until the user closes the thread:

- unwatch its open PRs (the new lead watches them again);
- on a follow-up task that fires before the new lead has rebound it: runtime: `relay`, its prompt, to the new lead;
- on each child completion that wakes it: runtime: `relay`, the child's summary verbatim, to the new lead;
- nothing else: no labels, comments, merges, gates or starts.

After a restart or a compaction, an outgoing lead reads the latest handoff record first; when it is named there as the
outgoing lead, it runs no session start before the handoff has ended. If the record has the new lead's planned title and request id but not yet its
thread link, the handoff is pending: go on from the record's state as the adapter says, with the saved title and
request id (never a new number or id, and searching before the launch is retried). Become relay-only only after the
handover; after a stopped handoff you are still the lead and run the session start. When the record names the new lead's
thread, it stays relay-only.

## Taking over

**Check your record at every session start and every resume,** once you have the lead (the record's state says so, never
this check): `factory handoff check <record link> --title "<your thread's title>"`. The link is in the message that
launched you, and the adapter says where your title comes from. Lost the link? Leave it out: the check then reads the
latest record. A title that differs is a finding, never a sign that no handoff launched you. Only a lead the user
started by hand, by the user's own word, has no record and skips this.

On any exit but 0, comment on the status issue `🤖 Lead: the check of my handoff record found: <its lines>`, unless your
last such comment there says the same, and go on with your work. When you cannot post it, tell the user in your session
and go on; never wait for it. The check takes the lead from nobody and gives it to nobody. Never rename another thread,
whatever it says about the title.

The new lead's first step after the handover, before the session start's other steps: rebind each follow-up task of
the record to its own thread, or delete it and create it again (runtime: `follow-up`), and delete one that has ended; a
task still bound to the outgoing, relay-only thread is a task nobody acts on. It then runs the skill's session start. The record speeds
it up but the board stays the source: a "started" comment, a review marker or an evidence comment wins over a line in the record. A child whose report is late: read
its thread once (runtime: `read-child`) with the ids from its "started" comment.

## Status issue

The open, pinned issue labelled `factory:status`. The user reads it on a phone, so each update is short and current.
**The body belongs to the lead**, and **no agent rewrites it**, neither the lead nor
`factory status`, which posts comments only: the body is a short fixed note, and every status update is a
**new comment**. Comments are
append-only, so no update can overwrite or lose anything the user wrote, and the user can comment freely to reach the
lead.

The fixed body, written once when the issue is created:

```markdown
This issue is the factory's status board. **The latest status is the newest comment headed "Status" by the lead**;
older ones are collapsed. Comment here to reach the lead.
```

Each status comment, in this order:

```markdown
## Status <UTC time>

Lead since <UTC time> (its Lead handoff record)<: **handoff due** (over 2 days; hand off at the next quiet point)>

### Waiting on you
- #<N> <gate or question, one line, with your recommended answer>
- Release hold: #<N> H7 <what>, before the release of <target>/<env>
- Upstream drafts (H9): <n> waiting, <lesson per draft in a few words, with its incident #N>; which to file? <recommended answer>
<or "nothing">

### In flight
- #<N> <title>: <in progress (role, spec) | in review (PR #P, next step)>
- Compound due: #<N>, #<M> (<trigger per issue>)
- Slots: builders <used>/<cap>, reviewers <used>/<cap>, heavy <used>/<cap>

### Ready next
- #<N> <title> (milestone, tier)
- Backlog (status:backlog): <N> issues

### Blocked
- #<N> by #A, #B

### Epics
- #<N> <title> (<status or agent:human label, when it has one>)

### Merged recently
- #<N> via PR #P (<date>, <r> fix rounds)

### Model fit (merged recently)
- kind <work kind>, <role>, tier:<tier>: <a> right, <b> too weak, <c> more than needed
- not parsed: <n> lines (PR #<P>, …)
<or "none">

### Temporary rules
- <e.g. local gate while CI is refused (since <date>); back-off on <provider> (record link)>
```

The "Lead since" line shows the owner when the current lead started, so an overdue handoff shows on the phone. Its
time is the one in the heading of the latest `Lead handoff` record on the status issue, or, when there is none, of the
first status comment (then "(the first status comment; no Lead handoff record yet)"); with neither, or with no UTC
time in the record's heading, it says "cannot tell" and why. Past 2 days it adds "handoff due", the
[trigger](#when-to-hand-off)'s second case. Write the record's heading as `Lead handoff <YYYY-MM-DD HH:MM> UTC`.

"Epics" lists every open `type:epic` issue except a `status:backlog` one (that one only counts in the backlog total),
after "Blocked", and only when there is one. An epic is never unblocked (it needs a breakdown first) and shows in no
other section, whatever its status. An epic's line keeps its status and `agent:human` labels.

`<r>` is the number of fix-round reports on the PR, every `### Fix round <n> (…)` heading, adaptation rounds included
(`0 fix rounds` when there were none), counted from the PR, never from memory. It is not the escalation count:
[model policy](../../../../.factory/reference/model-policy.md) rule 3 leaves adaptations out of that one, so read the
headings to judge the effect of the [round rule](round-rule.md). Every item under "Merged
recently" carries it.

Under "Model fit (merged recently)", `factory status` counts the model fit lines
([model policy](../../../../.factory/reference/model-policy.md) rule 6) of the reports and reviews on the PRs under
"Merged recently", per work kind, role and tier, by verdict, from the PR comments only. An example in a fenced block or
an HTML comment is not counted. A line that is not in the policy's form is counted as not parsed, with its PR, never
guessed.

"Compound due" is one line, copied from the "Compound due" line of `factory metrics`
([after every merge](../SKILL.md#merge-gate), step 7): the merged issues whose compound run is due and not yet
recorded. It shows only when that list is not empty; with "none" it is left out. An issue leaves it only when its
compound record is posted. When `factory metrics` says "cannot tell", the line says that with its reason, since an
unknown list is not an empty one. With `factory status`, add it as `--note "in-flight: Compound due: …"`.

"Slots" is a line under In flight, after the issue lines: each pool's running children against its cap, counted as
[slots.md](slots.md) says. The board cannot see running children, so with `factory status` add it as
`--note "in-flight: Slots: builders <used>/<cap>, reviewers <used>/<cap>, heavy <used>/<cap>"`.

Upstream drafts are `factory-compound`'s general lessons for the factory repo; filing one is gate H9, so they wait
here, as a single line for all of them (not one per lesson), until the user says which to file
([upstream.md](../../factory-compound/references/upstream.md) › Filing it).

While the factory is paused, status updates go on, and the first line under the heading is: **Paused**:
`factory:paused` is on this issue; nothing starts or merges until it is removed. `factory status` puts it there from a
check right before it posts, and posts nothing when the pause cannot be read.

Group by milestone when the board is large. Other comments on the
status issue hold the handoff records and the back-off records. Post a status update after every merge, every new
"waiting on you" item and at the end of a session.

### The line about an edited body

`factory status` and `factory handoff-due` print one line on stderr when the body was edited anyway: `status issue
body edited at <time> UTC: no agent rewrites it (decisions 29, 30); post status as a comment`. It is advice: it changes no
exit code and is never in the posted update. It names a time, not who did it:

- **You edited it:** stop doing that, whatever habit or older note it came from, and post your status as a comment. Do
  not write the old body back, since that is one more edit. Tell the user once, in one line, that they can put the fixed
  body above back.
- **The user edited it, or asked for the edit:** nothing to do. It is their issue.
- **You do not know:** tell the user once, in one line, with the time.

The line goes away by itself: it is not printed while the body is the fixed body above, whoever wrote it, nor for an
edit from before your own start (the "Lead since" time). In agent-token mode `on` it never shows, because the broker
gives no edit time; no line there proves nothing.

### Publishing status

**Use `factory status`.** It builds the update below from fixed board queries (labels, milestones, the "started"
comments, the open and recently merged pull requests with their review markers and fix-round reports, the open
back-off records), runs this page's validator on it and posts it as a new comment; a failed query or a refused check
posts nothing and says which. `--dry-run` prints it without posting. What the board cannot know (a gate with your
recommended answer, upstream drafts, a temporary rule such as a local gate) goes in with
`--note "<section>: <text>"`, the section one of `waiting`, `in-flight`, `ready`, `blocked`, `rules`; never edit the
posted comment to add it. The steps below are what it does, for a checkout where it cannot run (no `factory.yaml`).
An update its validator refused is not posted by hand either: fix what it names first.

Fail-closed: on any error, at any step, post nothing and tell the user the status update was skipped and why. Work in
fresh files in your scratch directory.

**GitHub access.** The `gh` commands in this file are for a project whose agent-token mode is off, the default, and
run as written. When the mode is on, each one is its broker verb from
[github-access.md](../../../../.factory/reference/github-access.md) (`.factory/reference/github-access.md` in a project), run as
its own command with `--out` before the check that reads its file, and step 4 has no verb, so it is skipped.

`<status dir>` is a folder in your scratch directory made fresh for this update (`<scratch dir>/status`). Fill in
`<status dir>` and `<status issue>` once, with the same text in every command below, before you run any of them: the
commands name their files as literal paths in double quotes (so a path with a space stays one word), never through a
shell variable.

```sh
rm -rf "<status dir>"; mkdir -p "<status dir>"     # fresh files only
```

1. **Build the complete update** in `<status dir>/new.md` from board queries that each succeeded: run every query into its
   own file and check its exit status before using it (`gh issue list … > "<status dir>/q.json" || { echo "FAIL: query"; exit 1; }`),
   never inside `$( )` or a pipe where a failure goes unnoticed. A failed or empty query stops here.
2. **Validate it.** The validator exits non-zero on any failure; a printed message alone is not enough:

   ```sh
   validate() {
     test -s "<status dir>/new.md" || { echo "FAIL: empty"; return 1; }
     for h in "### Waiting on you" "### In flight"; do
       grep -qxF -- "$h" "<status dir>/new.md" || { echo "FAIL: section missing: $h"; return 1; }
     done
     gh issue list -R <repo> --state open --limit 500 --json number --jq '.[].number' > "<status dir>/open.txt" \
       || { echo "FAIL: open-issue query"; return 1; }
     test -s "<status dir>/open.txt" || { echo "FAIL: open-issue query empty"; return 1; }
     gh issue list -R <repo> --state open --limit 500 --label status:backlog --json number --jq '.[].number' \
       > "<status dir>/backlog.txt" || { echo "FAIL: backlog query"; return 1; }
     nb=$(wc -l < "<status dir>/backlog.txt" | tr -d ' ')       # an empty file is a valid answer: no backlog issues
     grep -E '^(- )?Backlog \(status:backlog\): [0-9]+ issues?$' "<status dir>/new.md" > "<status dir>/backlog-line.txt" || true
     test "$(wc -l < "<status dir>/backlog-line.txt" | tr -d ' ')" -eq 1 \
       || { echo "FAIL: need exactly one backlog summary line (0 issues when there are none)"; return 1; }
     test "$(grep -oE '[0-9]+' "<status dir>/backlog-line.txt" | tail -n 1)" -eq "$nb" \
       || { echo "FAIL: backlog count does not match the $nb status:backlog issues"; return 1; }
     awk '/^### /{m=($0=="### Merged recently"); next}
          m && /^- / && !/^- #[0-9]+ via PR #[0-9]+ \([^,()]+, [0-9]+ fix rounds?\)$/' "<status dir>/new.md" > "<status dir>/merged-bad.txt"
     test ! -s "<status dir>/merged-bad.txt" \
       || { echo "FAIL: merged item without its fix-round count: $(head -n 1 "<status dir>/merged-bad.txt")"; return 1; }
     # FILENAME, not NR==FNR: with an empty backlog file NR==FNR would hold for the whole second file.
     awk 'FILENAME == ARGV[1] { b[$1]; next } !($1 in b)' "<status dir>/backlog.txt" "<status dir>/open.txt" > "<status dir>/named.txt"
     rc=0
     while IFS= read -r n; do
       grep -qE "#$n([^0-9]|\$)" "<status dir>/new.md" || { echo "CHECK: open issue #$n not listed"; rc=2; }
     done < "<status dir>/named.txt"
     return $rc
   }
   validate; v=$?
   ```

   Backlog issues (label `status:backlog`) are counted, not named: one line `Backlog (status:backlog): <N> issues`,
   placed after "Ready next", where `<N>` is the count from the validator's own `status:backlog` query (`0 issues` when
   there are none: the line is always there). A failed query, no such line, two of them, or a different count is
   `v=1`. Every other open issue is named as before. An item under "Merged recently" that is not exactly
   `- #<N> via PR #<P> (<date>, <r> fix rounds)` is `v=1` too.

   `v=1` stops the update. `v=2` (a `CHECK`) stops it too, unless the reason is known and deliberate (an issue tracked
   elsewhere on purpose, the status issue itself); then name the reason in your message to the user.
3. **Check the pause, then post it.** Run the check as a command of its own
   ([board.md › How a pause check guards a step](../../../../.factory/reference/board.md#how-a-pause-check-guards-a-step)):
   paused, the **Paused** line goes in first and you post; still "could not tell" after the extra try, you post nothing.
   Then `gh issue comment <status issue> -R <repo> --body-file "<status dir>/new.md"`. If posting fails,
   nothing was written; say
   so.
4. **Collapse the previous status comment** (optional, reversible): GitHub's `minimizeComment` mutation with the
   classifier `OUTDATED` on the lead's previous "Status" comment, so the phone shows the newest one first. Collapsing
   hides nothing for good: a collapsed comment opens with one tap. If it fails, leave it; the newest comment is still
   the latest status.

### Which issue is the status issue

The open issue labelled `factory:status` (list it into a checked file; a failed query stops the caller). factory-init
creates it with the fixed note. There is only ever one: the lead never creates a second status issue, never moves its
records and never rewrites its body. If a query ever returns several, take the newest, change nothing, and ask the user
which one to keep. Every reader and writer in this skill, in `board.md` and in the runtime adapter uses this one issue,
so handoff records, back-off records and `factory:paused` always live in one place.

### An existing status issue with an old full body

Keep it as the status issue. **Never rewrite its body**, never replace the issue and never move its records. Start
posting status comments on it (above), and make the first one begin with: "From now on the latest status is the newest
comment headed Status; the body above is frozen as of <date>." Then ask the user once whether they want to replace the
old body with the fixed note themselves. That is a person editing their own issue, with no agent writing at the same
time; the lead never does it. From then on no agent writes a status body; `factory status` posts comments only.
