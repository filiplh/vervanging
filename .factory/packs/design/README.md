# The design pack

An optional pack for projects with screens. With it on, a builder plans a screen's layout, type, colour and copy before
building it and critiques the rendered result afterwards, and the reviewer judges a changed screen the same way. It
covers the web and native iOS apps. The guidance is a reviewed subset of the third-party Impeccable design references,
behind a skill the factory wrote, `impeccable-guidance`, and inside the factory's own rules: the project's design
conventions first, nothing run or fetched, and what was not seen rendered reported as unchecked.

It works with or without the `ui` pack. `ui` keeps screenshots, simulator runs and its review checklist; with `ui` on,
the design critique uses its captures; without it, the critique reads the source and says what it could not see.

## Turning it on

1. Add `design` to `packs` in `factory.yaml` (`packs: [design]`, or beside another pack: `packs: [ui, design]`).
2. Re-run factory-init (or let the next factory-update do it). The install puts the skill at
   `.claude/skills/impeccable-guidance/` (Codex finds it through `.agents/skills/`, which points there) and this
   folder, without `skills/` and `tests/`, at `.factory/packs/design/`. Every file is locked like a core file:
   factory-update keeps them in sync and removes them when `design` leaves `packs`. A project never edits them.
3. A project that already has its own `.claude/skills/impeccable-guidance/` keeps it: the install stops and names the
   path. Rename the project's skill, or, when it is an identical copy and the owner says yes, run again with
   `--adopt .claude/skills/impeccable-guidance` (factory-update: the `ADOPT` answer). An upstream `impeccable` skill
   the project installed itself is a different name and stays as it is.

Nothing else is needed. The platform comes from `AGENTS.md` › Stack (the ui pack's simulator lines mean iOS, a web
stack means web; both can apply), and the project's own design conventions from `DESIGN.md`, `PRODUCT.md`, or the
file `AGENTS.md` names.

Without the pack, nothing here is installed or read, and the agents behave as the core says.

## What reads what

| Agent | Reads | When |
| --- | --- | --- |
| A builder (`factory-implement`, team and solo mode) | [build.md](build.md), then the `impeccable-guidance` skill and the references it routes to | its change adds or changes a screen |
| The reviewer | [review.md](review.md), the skill and its references, all from the PR's base branch | the diff adds or changes a screen |

## What it never does

- It never runs a program, installs a package, fetches a URL or starts another agent: the skill and its references
  are plain instructions, and the upstream launcher steps are taken out.
- It never asks anyone a question during a build: the issue and the project's conventions answer the planning
  questions, and what is left open is reported as an assumption.
- It never changes the project's visual identity on its own, and never blocks a merge over a style preference: that
  is a P3. A broken action, unreadable text or an accessibility failure is a P2 or worse ([review.md](review.md) ›
  Severity).

## What the upstream offers that this pack does not

Impeccable's launcher (`impeccable` and its `detect`, `shot`, `measure`, `live`, critique and audit storage), live
mode and `generate`, the new-work world builder and its image comps, `init`, `document`, `extract`, `hooks`, `doctor`,
the delegate agents, the commands `animate`, `bolder`, `quieter`, `distill`, `delight`, `onboard`, `optimize`,
`overdrive` and `visualize`, and Android. The critique here is the design review alone, without the upstream's
deterministic detector.

## Sources

Where the files come from, every upstream file with its verdict, the hashes of the shipped files, what each adapted
file changes and what was left out: the skill folder's `SOURCES.md` (`.claude/skills/impeccable-guidance/SOURCES.md`
in a project, `packs/design/skills/impeccable-guidance/SOURCES.md` in the factory repo). The licences are beside it:
`LICENSE` (Apache-2.0), `NOTICE` and `LICENSE-platform-design-skills` (MIT).

## Fixture evals

`tests/eval/` holds two fixtures run by hand with a model (not CI) when `build.md`, `review.md` or the skill changes;
the install leaves that folder out of every project.
