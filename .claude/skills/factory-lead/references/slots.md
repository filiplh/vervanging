# Slot pools

Read it when you start, continue or cancel a child. [SKILL.md › Slots](../SKILL.md#picking-work) says how
slots are taken and given back; this table says which pool each kind of child takes.

| Pool (cap) | Kinds of child |
| --- | --- |
| Builder (`limits.builders`) | builder, fix round, adaptation round, hunter, maintenance lane, architecture review |
| Reviewer (`limits.reviewers`) | first review, re-review, cross-check, validator |
| Heavy (`limits.heavy`) | a heavy run, through `factory lock heavy` or `factory verify`; it is counted on top of the pool of the child that runs it |

- A child keeps its slot until it reports or is cancelled, including while it waits on a background run.
- A `continue` that starts work (a fix round on the builder's thread, a resumed child) takes a slot again, from the
  pool of its kind; a `continue` that only answers a question takes none.
- The status's In flight section shows each pool as used/cap ([handoff-and-status.md](handoff-and-status.md)).
