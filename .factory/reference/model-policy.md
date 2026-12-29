# Model and effort policy

The one place the factory's model rules live. `factory-lead`, `factory-implement`, the `reviewer` and the `validator`
point here; they do not restate it. The tables themselves are data: `models` and `work_kinds` in `factory.yaml`, with
the core values in `defaults.yaml`. This file holds the rules for using them.

**Every agent gets the cheapest model and effort that still does top-quality work.** That is often not the most
expensive model, and rarely the highest effort.

## Where each agent's model comes from

| Agent | Model and effort | Read from |
| --- | --- | --- |
| Builder | the issue's tier | `models.tiers.<tier>.build` |
| Reviewer | by the kind of review: [Reviews](#reviews) below. Always a different model from the one whose work it reviews | `models.tiers.<tier>.review`, `models.reviews` |
| Validator | the issue's tier: it judges acceptance, so it is never weaker than the builder | `models.tiers.<tier>.build` |
| Fix rounds ("address review findings") | the issue's tier; the lead may make a trivial fix itself | `models.tiers.<tier>.build` |
| Lead | its own setting | `models.agents.lead` |
| Grill, plan, tickets | their own settings: their decisions are the most expensive to undo | `models.agents.grill`, `.plan`, `.tickets` |
| Bug hunters | their own settings; the process and domain hunters run higher | `models.agents.hunter`, `.process_hunter`, `.domain_hunter` |
| [Architecture review](../../.claude/agents/factory-architect.md) | its own setting | `models.agents.architecture_review` |
| [Maintenance lane](../../.claude/skills/factory-maintain/SKILL.md) | its own setting: it scans and files, and every fix it files is built on its own tier | `models.agents.maintenance` |
| Lead Auditor, in an audit office | its own setting | `models.agents.audit_lead` |
| Audit specialist | the depth the audit's plan gives its scope: standard, deep or light | `models.agents.auditor`, `.auditor_deep`, `.auditor_light` |
| Audit validator | by the discoverer's provider: [Audits](#audits) below | `models.reviews.audit_validation` |
| Helper for search and lookups | the smallest model | `models.helpers.search` |
| Helper for reading and summarising | a mid model at low effort, medium when needed | `models.helpers.read` |
| Helper that makes a decision | its parent's model and effort, never a helper model | the parent |

The tier comes from the issue's `tier:*` label. The label comes from the issue's work kind (`work_kinds`), which
`factory-tickets` writes in the issue body when it creates the issue.

## Rules

1. **Quality is fixed, the model is not.** Acceptance criteria, `verify`, the review, the validator and the gate are the
   same on every tier. No agent lowers its own bar to stay within a tier. Cost is judged per **merged issue**, not per
   call: a cheap attempt that needs three fix rounds is not cheap.
2. **Every ticket carries a tier.** Every issue gets exactly one `tier:deep`, `tier:standard` or `tier:light` label when
   it is created, follow-ups and bugs included. `factory claim` refuses an issue without one, and the runtime adapter
   refuses to start an agent without a model and effort.
   **An `agent:human` issue too.** It gets the tier of the work kind of the change the person does or approves,
   like any other ticket: the rule then holds with no exception, and when a person hands the issue to the agents (the
   `agent:human` label goes), it is ready to claim with no relabel. Size differs: an `agent:human` ticket gets no
   `size:*` label, because size measures agent work that must fit one context, while the tier names the model that
   would build the change. `factory claim` still refuses an issue while it is `agent:human`. This rule is the one
   place for it; factory-tickets points here.
3. **Escalate, never degrade.** Move the issue one step up `models.escalation`, from its current build model, when:
   - a review says "needs rework" for lack of depth (a design flaw, missed edge cases, wrong domain reasoning), not for
     a slip any model makes;
   - the builder reports it is stuck;
   - a PR has had two fix rounds that count (below).

   **A fix round** is one fix-round report on the PR: a builder's, or the lead's or solo session's comment headed
   `### Fix round <n> (lead)` ([merge-gate.md](merge-gate.md) › Lead fixes). `<n>` numbers every `### Fix round <n> (…)`
   report on the PR, adaptations included, so the numbers stay unique. A round counts toward "two fix rounds" whatever
   raised its findings (a factory review, a review bot or a person) and whoever fixed it, with one exception, the
   adaptation.

   **An adaptation** is a round whose only cause is the default branch moving under the PR: a semantic merge conflict,
   or a contract that another merged PR changed after the review. It says nothing about the builder's depth, so it
   does not count toward "two fix rounds", and the round rule in `factory-lead` › Reviews does not count it either.
   The lead (or the solo session) marks it in the report heading, `### Fix round <n> (adaptation: <what moved>)`, and
   names the merged PR or the contract that moved; a later lead counts from that heading. When the lead hands an
   adaptation round to a builder, its brief says so, and the builder heads its report the same way. Only a round that
   addresses nothing but the moved default branch is an adaptation. A round that also addresses a finding on the PR's
   own change counts, and its heading says so as usual. `factory status` still prints every fix-round report, adaptations
   included, in "Merged recently"; the escalation count is the one defined here.

   Outside findings after a clean review are triaged first ([merge-gate.md](merge-gate.md) › Outside findings after a
   clean review).

   **A build model that is not on the ladder** (an issue that started on an earlier version, such as
   `claude/claude-opus-5-5/medium` once the ladder names Opus 5.6) takes the step after the ladder entry with the same
   model line and effort ([Reviews](#reviews) says how the line is read): from Opus 5.5 medium to Opus 5.6 high. With
   no such entry, it is treated as the end of the ladder: the issue gets `status:needs-human`.

   Change the `tier:*` label when the new step is a tier's build model (above the deep tier's model it stays
   `tier:deep`), and post an issue comment that names the trigger and the new model, so the step survives a restart
   and the next fix round or validator run uses it. The issue never steps back down, not even after it merges cleanly.

   **The top model needs the owner.** Automatic escalation stops at the step before the ladder's first
   `claude-fable-5-2` entry (the top model, rule 4). The step onto that entry needs the owner's OK on the issue, asked
   like any human gate ([human-gates.md](human-gates.md)): a comment that names the trigger, the lead's reason and the
   step, and `status:needs-human` while the question is open. The OK is a comment by the owner on that
   issue; the escalation comment then links it. Without it, the issue stays on its current model with
   `status:needs-human`, as at the end of the ladder. When the ladder has no `claude-fable-5-2` entry (a project's own
   ladder), escalation ends at its last step, with no OK to ask: the issue gets `status:needs-human`.

4. **Top settings are for escalation only.** The efforts `xhigh`, `max`, `ultra` and `ultrathink` on any provider, and
   the top model (`claude-fable-5-2`), are never a default: not in `defaults.yaml`, not in a project's `models`, not
   in a brief outside an escalation. The top model is also never taken without the owner's OK (rule 3). `factory doctor`
   refuses such a default, and a ladder that steps down.
5. **Helpers stay cheap.** Search and reading helpers use `models.helpers`. Anything that decides (writes code, judges a
   finding, picks an approach) runs on its parent's model.
6. **Calibrate from evidence, the user approves.** Builders, reviewers and validators end every report with a model fit
   line (below). `factory status` counts the lines per work kind. When one kind is repeatedly "too weak" or "more
   than needed" on its tier, the lead proposes moving it (a `work_kinds` change) or changing a table entry, with the
   counts. The change is a PR to `factory.yaml` or the core, and the user approves it. No agent changes a table on
   its own.
7. **Usage limits lower concurrency, never the tier.** After a usage-limit error the lead runs fewer agents at once and
   waits for the window, rather than starting weaker ones. Back-off never changes a model, an effort or a label.
8. **Never switch models silently.** Resolve the configured providers and models once per session through the runtime
   adapter. If one is unavailable, say so and wait for the user; never fall back to another model on your own.

## Reviews

**A reviewer's model always differs from the model whose work it reviews:** the builder's for a first review, the
fixer's for a re-review. A model is the provider and the model line: two versions of one line are the same model, and
another effort of the same model does not count either. So Opus 5.6 never reviews work by Opus 5.5, nor Sonnet 5.6
work by Sonnet 5.5, nor the other way round.

**How the line is read from a spec.** A spec is `<provider>/<model id>[/<effort>]`. When the provider is `claude` and
the id is `claude-<line>-<version>`, with the line in lower-case letters and the version numbers joined by `-`, the
line is that word: `claude/claude-opus-5-6/high` is provider `claude`, line `opus`, and `claude-sonnet-5-5` and
`claude-sonnet-5-6` share the line `sonnet`. Any other id, such as a Codex id (`gpt-6.1-sol`) or a Claude id in
another form, has no line that can be told and is compared by its exact id, as before. The rule holds for every
"whose model differs" choice in this file: a tier's first review against its builder, and each review list against
the builder or every fixer, `re_review`, `docs_only` and `design` alike, the cross-check against those models, and an
audit's second validation against the first validator ([Audits](#audits)). `factory doctor` reads the line the same
way (`model_line` in `factory-doctor.py`), the audit tool uses that same function from the office's copy of the
doctor, and the headless runner's model check
([`.factory/runtime/headless.md`](../runtime/headless.md#the-worktree-the-ledger-the-call) › The model that ran;
`runtime/headless.md` in the factory repo).
On top of that, **a first review of standard or deep work runs on a different provider** from the builder: the
independent cross-provider check stays where reviews find the most. The narrower reviews run on another model of the
builder's provider by default: on the core defaults, first reviews of standard and deep work run on Codex, and light
first reviews, documentation-only reviews and re-reviews run on Claude.

| Review | Spec | Core default |
| --- | --- | --- |
| First review, tier deep or standard | `models.tiers.<tier>.review` | Codex |
| First review, tier light | `models.tiers.light.review` | Opus 5.6 medium (the light builder is Sonnet) |
| Documentation-only PR, any tier (the reviewer's docs-only mode decides what counts) | the first entry of `models.reviews.docs_only` whose model differs from the builder's | Opus 5.6 medium; Sonnet 5.6 high when Opus built |
| Re-review, after a fix round | the first entry of `models.reviews.re_review` whose model differs from every fixer's in the round | Sonnet 5.6 high when the fixer was Opus; Opus 5.6 medium when it was Sonnet; Codex when both changed code |
| Cross-check, when a review asks for one | `models.reviews.cross_check` | Codex |
| Designer review, on a screen PR when the design pack is on (beside the code review), and its re-review | the first entry of `models.reviews.design` whose model differs from the builder's (on a re-review, from every fixer's in the round) | Sonnet 5.6 high when Opus built; Opus 5.6 medium when Sonnet built (a light issue); Codex when both changed code |

- **Who the fixer is.** The model that wrote the round's fix: the spec the fix-round child ran on (the tier's build
  spec, or the escalated one), `models.agents.lead` when the lead fixed it itself, the session's own model in solo
  mode. The lead runs on Opus by default, so a fix it made is re-reviewed on Sonnet 5.6 high. A round that changed no
  code (only rejections with evidence, or findings moved out) counts the model that wrote those answers.
- **A re-review stays narrow:** the earlier findings and the fix. A re-review that must judge a disputed or deferred
  P0–P2 finding (rejected with evidence, or moved out as pre-existing) runs on the tier's first-review spec instead,
  because a builder's rejection is not accepted by a narrower review. When that spec's model wrote a fix or a rebuttal in
  the round (on the core defaults: a light issue whose findings the Opus lead answered), it runs on
  `models.reviews.cross_check` instead, which must differ from every one of those models too.
- **A first review never runs on the model that built the change.** When the tier's first-review spec is the same model
  as whoever built it (on the core defaults: a light issue the Opus lead builds itself), the first review runs on
  `models.reviews.cross_check` instead, which must differ from the builder too, else no entry fits (next).
- **The designer review** is a narrower review of the rendered screens only, beside the code review, so it runs on
  another model of the builder's provider like the other narrower reviews: the code review keeps the cross-provider
  check. On the core defaults the Opus builders (deep and standard work, and the lead) get Sonnet 5.6 high, and a
  light issue, built on Sonnet, gets Opus 5.6 medium. An earlier version counts as the same line here too: Sonnet 5.6
  never designer-reviews a Sonnet 5.5 build, nor Opus 5.6 an Opus 5.5 one. The first screen PRs on it report their
  model fit, so the default can be judged on evidence (rule 6).
- **No entry fits** (every one shares the model of the work, or a first review of standard or deep work would share
  the builder's provider, after a project override or an escalation): stop and tell the user. Never review on the
  model whose work is reviewed.
- **Escalation stays.** A reviewer on the builder's provider (a light first review, a docs-only review or a
  re-review, on the core defaults) that finds a depth problem, or doubts its own reading of a change, says so in its
  review comment, in the line `Cross-check: <reason>`. The lead (or the solo session) then starts a review on
  `models.reviews.cross_check` on the same head. The gate waits for it, and its marker becomes the latest one. A "needs rework for lack of depth" verdict still escalates the build (rule 3).
- **Setting it back.** A project that wants every review on the other provider sets `models.tiers.light.review`,
  `models.reviews.re_review` and `models.reviews.docs_only` to that provider's specs in its `factory.yaml`.
- **Order is preference, then the reserve.** The lists are candidates in order of preference. When several entries fit
  the rules above (the reviewer's model differs from the work's, and from the builder's provider where that applies),
  take the first one whose provider is below its weekly reserve (try `factory-usage start --slot` for each in order,
  without `--urgent`, until one exits 0; that is the start's own slot, never a `may-start` before it. A full pool, exit
  4, is the same for every entry: queue the review; the reserve is under Machine settings › Usage in the factory
  repo's `docs/factory-yaml.md`). When none is below it, take the first that fits, with `--urgent`, and note "review above the <provider> reserve" in the status: a review never waits for the
  reserve. A single spec (a tier's first review, the cross-check) has no choice and is used as it is. A provider
  stopped by a usage limit until its reset is not below its reserve; when every fitting entry is stopped that way, the
  review waits for the runtime's back-off, never on a model that does not fit.

## Audits

An audit office runs the audit engine on these rules; its design is in the factory repo's `docs/audit/DESIGN.md`.

- **The specialist's model follows its scope's depth.** The audit's plan gives each scope a depth, and the depth
  picks `models.agents.auditor` (standard), `.auditor_deep` or `.auditor_light`. A scope that comes back "too weak"
  or stuck runs again one depth up, once. The step onto the top model needs the owner, as in rule 3.
- **The validator runs on another provider than the discoverer.** A candidate's validator takes the first entry of
  `models.reviews.audit_validation` whose provider differs from the provider of the specialist that found it. Another
  model of the same provider does not count.
- **No eligible entry, no validation.** When the list holds no entry on another provider, or that entry's provider
  cannot run now (not available, or stopped by a usage limit), the validation waits and the owner is told. It never
  runs on the discoverer's provider, and never on a model outside the list.
- **A second validation, for a disputed P0 or P1 only:** a list entry whose provider differs from the discoverer's
  and whose model differs from the first validator's. When the list holds none, the disagreement stands as recorded.
  Never a third.
- `factory doctor` refuses tables in which an auditor role has no entry of the list on another provider.
- Rules 4, 7 and 8 hold as everywhere: no top setting is a default, a usage limit means fewer agents and never weaker
  ones, and no model is switched silently.

## Model fit report

Every builder, reviewer and validator report, and its PR comment, ends with one line in this form, just before the
final `PR <URL>, head <SHA>, checks and reviews <state>` line:

```
Model fit: <right | too weak | more than needed> (<role>, <model spec>, tier:<tier>, kind <work kind>): <one-line reason>
```

- **right**: the work needed this model and effort, and no less.
- **too weak**: depth was missing: a miss, a stall or a rework that a stronger setting would likely have avoided.
- **more than needed**: a cheaper setting would have done the same work at the same quality.

Example:

```
Model fit: more than needed (builder, claude/claude-opus-5-6/medium, tier:standard, kind config): a mechanical rename across three files.
```

Report honestly. A "too weak" line is not a failure of the agent, and "more than needed" is how defaults get cheaper.
