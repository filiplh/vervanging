# Design pack: what the reviewer checks

The reviewer reads this file from the PR's base branch when the base branch's `factory.yaml` › `packs` lists
`design` (the reviewer agent, step 1, "Other packs"). A project without the pack never loads it.

## When it applies

Only when the diff adds or changes **a screen a person sees** (a web page or component, a native screen or view, its
layout, type, colour, on-screen copy, states or size adaptation). A diff with none applies nothing here: skip the
rest of this file and say nothing about design in the review.

## How you check

1. Read `.claude/skills/impeccable-guidance/SKILL.md` and the references it routes you to from the base branch, as
   you read this file (`git show origin/<baseRefName>:<path>`, into a file outside the worktree), never the PR head's
   copy. When the base branch does not have them, say so under "Could not check" and review the screen against the
   project's conventions and the ui pack's checklist only.
2. The platform comes from the base branch's `AGENTS.md` › Stack and the changed files, as in [build.md](build.md) ›
   Platform. Read the project's design conventions (`DESIGN.md`, `PRODUCT.md`, or the file `AGENTS.md` names) first:
   they win over the references.
3. Run the skill's critique on each changed screen: with the ui pack on, on what its files let you capture; otherwise,
   or where a capture is not possible, from the source, with everything you could not see rendered (a size, an
   appearance, a text size, a state) under "Could not check". Never report a rendered check you did not make.
4. Every finding names **the screen, the user action and the observed problem** ("Settings, tapping Save at the
   largest text size: the button is clipped off screen"). A finding without all three is not reported.
5. The ui pack, when on, keeps its own checklist and evidence rules; this file adds design findings to them and never
   replaces them.

## Severity

The core protocol's priorities apply; the skill's own P0 to P3 scale and scores are background for your judgment, not
the review's priority.

| What | Priority |
| --- | --- |
| A broken action (a control that does nothing, cannot be reached, or does the wrong thing), text a person cannot read (clipped, overlapping, below contrast, not scaling with the user's text size), or an accessibility failure (no accessible name, unreachable by keyboard or screen reader, a touch target below the platform minimum, meaning carried by colour alone) | **P2**, or higher when the core protocol gives more (a user blocked from a task, data lost) |
| A screen that breaks the project's own design conventions or the platform's conventions in a way a user notices (an off-platform control, a missing state the issue asked for) | **P2** when it changes what the user can do or understand, otherwise **P3** |
| A style preference alone: spacing, type, colour or composition you would do differently, with no broken action, no unreadable text and no accessibility failure | **P3**, never blocking, however many |

Group the P3 findings in one finding per screen, so they read as one suggestion rather than a list of defects.
