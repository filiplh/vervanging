# The validator

Read it when the issue has an acceptance contract. [SKILL.md › Merge gate](../SKILL.md#merge-gate), rule 4,
requires its record on the current head.

**Validator.** When the issue has an acceptance contract, start the validator with the
[reference/briefs.md](../../../../.factory/reference/briefs.md) › Validator brief, on the issue's build spec, after the
[emergency stop](../SKILL.md#emergency-stop) check and with a slot (`start --slot --role validator`, [slots.md](slots.md)). Start it on a head once that head's latest
review says `merge`, or while a narrow re-review runs that you expect to close every finding; never in parallel with a
first review, whose fix round would replace the head minutes later. After a fix round, validate the fixed head, not
the old one. When the branch needs an update from the default branch, update it right before the gate, then validate
that head once. Each new head needs its own validation: a validation never carries over (merge gate, rule 4). Route
its verdict like this:
- `fail`: like a review with P1 findings, a fix round that counts toward escalation.
- `cannot-validate`: to you, not a fix round. Supply what is missing (a tool, `commands.serve` or the contract) and
  start it again.
- Its "Also seen" items are filed as [follow-ups](../SKILL.md#follow-ups).

**Covering `ui unchecked:` lines.** With the ui pack on, a validator can take the captures a review could not (the
ui pack's standard capture set, at the narrowest width and in each colour mode). Name the screens and the missing
captures in its brief's Captures line ([reference/briefs.md](../../../../.factory/reference/briefs.md) › Validator); it
posts their screens record for the head as a second comment after its validation (the factory-validator agent's
Captures, [merge-gate.md › Rendered evidence](../../../../.factory/reference/merge-gate.md#rendered-evidence)). Its
verdict does not change; only the contract decides it.
