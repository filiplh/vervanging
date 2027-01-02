# The designer review

Read it when you start the reviews of a PR in a project whose default branch's `factory.yaml` › `packs` lists
`design` ([SKILL.md › Reviews](../SKILL.md#reviews)). Without the pack, nothing here applies.

- **Which PRs.** Decide from the issue and the diff whether the PR changes a screen a person sees
  (`.factory/packs/design/build.md` › When it applies). A PR that changes none gets no designer review. The gate
  also takes a PR as a screen PR on its own signs: a changed file the `factory.yaml` › `screens` globs select, or
  a line on it that starts with `ui unchecked:`, `design pass:` or `design: screen PR` (not one that says `none`)
  ([merge-gate.md › Rendered evidence](../../../../.factory/reference/merge-gate.md#rendered-evidence)); start a designer
  review on every such PR.
- **Start it with the code review,** never after it: it takes 15 to 35 minutes, most of it rendering. Use
  [reference/briefs.md](../../../../.factory/reference/briefs.md) › Designer review, on the spec the
  [model policy](../../../../.factory/reference/model-policy.md#reviews) › Reviews gives it: a model different from the
  builder's for the first one, and from every fixer's in the round (yours when you fixed it) for a re-review. Its
  role is `design_review`, in the runtime's start and in the usage ledger; it takes a reviewer slot.
- **Its checkout** goes through the same trust check as the code review's: the brief names the PR's full head SHA, and
  a designer review that comes back "not done" rendered nothing and has no record
  ([briefs.md › When the trust check refuses](../../../../.factory/reference/briefs.md#when-the-trust-check-refuses)).
- **Its record** is its own kind (`<!-- factory:design … -->`, the code review's keys). Act on it like a code review:
  `merge`, a fix round for open P0–P2, rework, a new comment for a bad marker (`.factory/bin/factory markers --posted
  --design <PR> <comment>` reads it back). It never replaces the code review's record, and the code review's never
  replaces it.
- **Fix rounds** take the open P0–P2 findings of both reviews in one round. After any fix, start both reviews again on
  the new head, each on its re-review spec: the gate carries a designer review over only what it carries the code
  review over ([merge-gate.md › rule 1, item 3](../../../../.factory/reference/merge-gate.md#1-up-to-date-and-the-default-branch-green)), never over a fix.
- **A second opinion.** A code review whose "Needs human" has a `design: screen PR` line, on a PR you started no
  designer review for: start one now; the PR waits for it.
- **Its captures** go in a screens record, a second comment it posts after its design record; that record is the
  PR's rendered evidence when nobody else posted one for the head.
- **The gate** needs both records on a screen PR, and a complete screens record or the owner's waiver
  ([merge-gate.md › 3](../../../../.factory/reference/merge-gate.md#the-designer-review)). Never run it while a designer
  review of the head is still going: without the `screens` globs, the gate may not yet tell a screen PR from one that
  changes no screen until the designer's records are posted.
