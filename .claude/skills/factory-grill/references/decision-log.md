# The decision log

One file per grill: `<grill folder>/YYYY-MM-DD-<slug>.md`. Create it right after the homework and update it after
every resolved branch or round, so the session survives a pause, a crash or a fresh context. `factory-plan` reads it,
so keep the headings, their order and the table columns exactly as below. Write the content in the user's language;
an empty section stays, with "None." under it.

**The check.** [`bin/decision-log-check`](../bin/decision-log-check) in the grill skill's folder checks a log
against this format: `sh <grill skill folder>/bin/decision-log-check <log>`. It needs only Python 3 and reads,
never writes. It reads every line of the log under the grammar in [What the check reads](#what-the-check-reads), and
refuses a log with a line that grammar does not allow (exit 2), so a malformed edit can never hide a row as an empty
section. It fails (exit 1), naming each gap, when the title or a header field (Depth, Read, Status) is missing, a
section is missing or out of order, a table has other columns or a row has an empty cell, a risk or a `By` is not one
the rules below list, D, A or P ids skip a number or repeat, Q or C ids repeat, a `replaces` names no earlier
decision, or a `Term:` decision has no `means`. On a log marked done it also fails on a status without a date, a `?`
or `⚡` left in the map, and an Open row that is not also in Parked. The grill runs it after every edit of the log and
before marking it done; `factory-plan` runs it before it reads a log. A failure is fixed before anything else: a
missing id is a decision a scripted edit dropped, so restore it from the log's history under its own id, never by
renumbering the rest.

## Template

```markdown
# Grill: <target> (<YYYY-MM-DD>)
Depth: <quick|standard|deep> · Read: <the sources the homework covered> · Status: in progress | paused | done (<date>)

## Map
1. <decision> ✓ <answer> (<source>)
   2. <child decision> ? <the open choice>
   3. <child decision> ~ <assumption, see A1>
4. <decision> ⏸ <parked, see P1>
5. <decision> ✗ out of scope
gap: <a gap that is not a decision> → <follow-up>

## Open (frontier)
| ID | Question | Risk | Who can answer |
| --- | --- | --- | --- |

## Decisions
| ID | Decision | Why | By |
| --- | --- | --- | --- |

## Assumptions to test
| ID | Assumption | How to test | Owner |
| --- | --- | --- | --- |

## Parked
| ID | Question | Owner | Blocks |
| --- | --- | --- | --- |

## Questions for <person>
1. <question, in that person's language, ready to forward as is>

## Proposed follow-ups
- <plan or ADR change, glossary or rules change, new issue, issue update, note for in-flight work>
```

## Rules per section

**Header.** The target, the date the grill started, the depth, what the homework read (files, issues, searches, links
to outside documents) and the status. A finished log says `done (<date>)`. The fields are separated by ` · ` and may
wrap over several lines; a reopened log adds `Reopened: …` ([below](#changing-a-log-already-marked-done)).

**Map.** The current decision tree with the marks `✓` settled, `?` open, `⚡` contested, `~` assumed on purpose, `⏸`
parked, `✗` out of scope. Children are indented under their parent. A settled node carries its answer, short, so the
map reads on its own. Gaps that are not decisions go at the end as `gap: … → follow-up`. A finished log has no `?`
and no `⚡` left.

**Open (frontier).** Only open nodes whose parents are settled, riskiest first. Risk is `high`, `medium`, `low` or
`?` when it cannot be judged yet. "Who can answer" is the user, the agent (research) or a named role (an end user, a
customer). IDs: `Q<n>` for questions, `C<n>` for comments raised on a shared document; a new one takes a number the
log has not used before. Open is the frontier, not a record: a row leaves it once it is resolved, and its resolution
is recorded where the log records answers (a `D<n>` decision, an `A<n>` assumption, a `P<n>` parked row, or a `✗` in
the map). A finished log keeps only rows that wait on someone else and are also in Parked, or says "None." **Also in
Parked** means a Parked row asks the same question; the check compares the two Question cells, ignoring case,
spacing and a final `?` or `.`. A row that names the other's id (`see P2` in the Open row, `Q4` in the Parked row)
also counts.

**Decisions.** One row per decision, numbered `D<n>` in the order they were made; never renumber, so later logs and
the plan can cite them. "Why" is the reason in one line, with its evidence (a source, a number, an incident). "By" is
one of: `user`; `agent's call` (add `reversible` when it is), `agent's call, accepted` once the user agreed; `carried
over from <source>` for a decision already settled elsewhere; or a combination such as `user (name), agent's call
(prefix)`: those values separated by commas, `user` and `agent's call` each with an optional note in brackets,
`reversible` and `accepted` only after `agent's call`, and `carried over from <source>` last. Write them as listed,
not translated, like the headings; the check fails on any other `By`. A resolved term is a decision too:
`Term: <word> means …; avoid <other words>`, one `D<n>` row per term. Every term the glossary should get is such a
row; a glossary follow-up only cites them ("glossary: add D7, D12"), and never carries a term or its meaning that has
no `Term:` row, because `factory-plan` writes the glossary from those rows alone. A decision that replaces an earlier
one says so: `replaces D4`.

**Assumptions to test.** `A<n>`. Every assumption names how it will be tested (a measurement, a question, a spike, a
date) and who owns the test. A preference turned into an assumption is made concrete enough to test.

**Parked.** `P<n>`. Every parked question has an owner and says what it blocks (`nothing before <milestone>` is a
valid answer).

**Questions for <person>.** One section per person or role who must answer something the user could not, named as
the context file names them, in that person's language, numbered, ready to forward. Leave the section out when
nobody else has questions. Each question also appears as an assumption or a parked row.

**Proposed follow-ups.** What should change after the grill, one bullet each: plan and decisions-table changes, ADR
candidates (all three: hard to reverse, surprising without context, the result of a real trade-off), glossary and
rules changes, new or updated issues, notes for in-flight work, an update to the grill context file. Mark each
`(approved)` once the user said yes to it, `(declined)` when they said no. `factory-plan` takes the approved ones.

### What counts as a yes for a follow-up

One yes per follow-up, asked after the summary is confirmed. The user may answer several in one reply when each one
gets its own answer ("1 yes, 2 no, 3 yes"), or, with the structured question tool, by ticking each one in a
multi-select list of the follow-ups. Confirming the summary (skill §6) confirms the shared understanding and approves
no follow-up, even when the summary lists them; a blanket "yes" or "all fine" to a list of follow-ups is not a yes to
each, so ask again per item. A quick round (skill §3), whose single "yes" accepts every
item, is for grill decisions and never for follow-ups. Unanswered ones stay unmarked, and `factory-plan` asks about
them under this same rule.

## What the check reads

Every line of a log is one of these; the check refuses (exit 2) a log with any other line, and names the line.

- **Before `## Map`:** blank lines, the title line, then the header paragraph under it. The header holds the
  fields `Depth`, `Read`, `Status` and, on a reopened log, `Reopened`, each once, as `<field>: <value>` separated by
  ` · `; it may wrap over several lines. Nothing else comes before the first section.
- **Headings:** only the sections of the template, each once. `## Questions for <person>` may appear once per person.
  No other heading, at any level.
- **`## Map`:** numbered items (`1. …`, indented for a child) and `gap: …` lines.
- **`## Open (frontier)`, `## Decisions`, `## Assumptions to test`, `## Parked`:** one whole table, every line of it
  starting with `|`: the header row with the section's columns, right under it the separator row with one cell per
  column (`| --- | --- | --- | --- |`), then one row per id, or none. Nothing else, not even text under the table.
- **`## Questions for <person>`:** numbered items. **`## Proposed follow-ups`:** bullets starting with `- `.
- **In every section:** blank lines; in Map, Questions and follow-ups, an indented line right under an item that
  continues it; and `None.`, written as is, alone in a section that has nothing else. A section with nothing under
  its heading, not even `None.`, is refused: it is what a truncated edit leaves.
- **No code fences** (```` ``` ```` or `~~~`) anywhere: the log has no code, and a fence could hide rows.

## Changing a log already marked done

A done log is a record: `factory-plan` may have read it, and a plan may cite its ids. Change it only this way, never
by editing it in place:

1. **Reopen.** Set the status to `in progress` and add a header field `Reopened: <date>, <why>` (later reopenings add
   `; <date>, <why>` to the same field, so the history stays).
2. **Change** under the rules above. The records (Decisions, Assumptions to test, Parked) keep every row: never
   renumber or delete one. A changed decision is a new `D<n>` row that says `replaces D<m>`; the old row stays. A new
   question goes to Open with a `Q<n>` the log has not used before. Open is the frontier, so a row there (a new one or
   one kept from before) leaves it once the user resolves it, with its resolution recorded as
   [Open (frontier)](#rules-per-section) says; only a row that waits on someone else stays, and it is also in Parked.
   A row that a faulty edit lost comes back under its own id, with the text the user confirmed (from the log's
   history): restoring is not a change. Only a fix that changes no meaning (a typo, a broken link) is made in place.
3. **Confirm** the changes with the user: play back only what changed, and ask for a yes per new follow-up, as in
   §6 of the skill.
4. **Mark it done again:** status `done (<new date>)`, the `Reopened` field kept, and the check run; it must pass.
   Commit it through the project's normal flow, and name the ids that changed in the commit message.

**Completion metadata is not a change.** The grill marks a log done before it proposes the follow-ups (skill §6), so
writing the Proposed follow-ups, marking each `(approved)` or `(declined)` as the user answers, and recording an answer
to an unmarked one later, all after the status says done, needs no reopening. These edits touch only Proposed
follow-ups and their marks; run the check after them. Anything else (a decision, an assumption, a parked row, an Open
row, the map) is a change and follows the four steps above.

What `factory-plan` then does: a log not planned yet is planned like any other. If its plan PR is still open, the
plan re-reads the log, updates that PR's branch and trace table for the new, replaced and restored ids, and says in
the PR body that the log was reopened and which ids changed. If its plan is merged, the reopened log gets a new plan
PR that carries only the entries the plan does not cite yet and the rows they replace (a settled change, so gate H4),
and its trace table says the rest was planned in the earlier PR.
