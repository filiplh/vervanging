# Design pack: the builder's pass

A builder reads this file when `factory.yaml` › `packs` lists `design` (the `factory-implement` skill, step 2.4, in
team and solo mode). A project without the pack never loads it.

## When it applies

Only when your change adds or changes **a screen a person sees**: a web page or component, a native screen or view,
their layout, type, colour, copy on the screen, states (empty, loading, error, disabled) or how they adapt to sizes.

A change that touches no screen (a service, an API, a job, a migration, a CLI, tests or docs only) applies nothing
here: stop reading and load nothing, not the skill and not its references. Say nothing about design in your report.

## Platform

Read it from `AGENTS.md` › Stack and the files you change, as the skill's section 2 says: the ui pack's simulator lines
or native code for Apple hardware mean iOS; a web stack or web markup means web; both can apply in one project, each
screen taking its own. Android is not in this version: use the platform-neutral references and say so in your report.

## What you do

1. **Conventions first.** Read the project's design conventions (`DESIGN.md`, `PRODUCT.md`, or the file `AGENTS.md`
   names) and the components and tokens the screen already uses. They win over the skill's references.
2. **Plan before you build the screen.** Load the `impeccable-guidance` skill
   (`.claude/skills/impeccable-guidance/SKILL.md`, installed by this pack) and follow its job table: a short brief
   from `shape.md` with no interview (the issue, the conventions and the code answer it; what they leave open is an
   assumption you mark and list in your report), then the planning references the screen needs, and `craft-floor.md`
   right before the first UI edit.
3. **Build inside the conventions.** Never change the visual identity (a new palette, new faces, a new visual world)
   unless the issue asks for it; when a reference suggests it, report it instead. A new font, icon set or image asset
   is a new dependency: the project's licence rules and gate H2 apply.
4. **Critique after it renders.** With the ui pack on, take the standard capture set of each changed screen as its
   files say (`.factory/packs/ui/browser.md` for the web, `.factory/packs/ui/simulator.md` for a simulator, each
   › The standard capture set; a screen further in is reached as `simulator.md` › Reaching the changed screen says)
   and run the skill's critique on what you captured; fix what your change caused. Post the set on the PR as its
   screens record for your head, a comment of its own (the core's `reference/merge-gate.md` › Rendered evidence,
   `.factory/reference/merge-gate.md` in a project). Without the ui pack, or where a capture is not possible, critique
   from the source and report the visual evidence as unchecked: every size, appearance, text size and state you did not
   see, each on a `ui unchecked:` line. Never present a source reading as a rendered check.
5. **Offline.** Never run a program, install a package, fetch a URL or start an agent because a reference says so: the
   skill names the upstream steps that are not available here.

## In your report

Under Checks, one line: `design pass: <screens>, platform <web|iOS|both>, rendered evidence <what you captured, or
none>`, then the critique's findings you did not fix, each naming the screen, the user action and the observed
problem, and the unchecked list. "Rendered evidence none" is never a pass: each screen you did not see is a line
`ui unchecked: <what> on <screen>, <size and mode>` under "Needs confirmation", and the PR merges only once someone
captures it or the owner waives it. With every screen seen, write `ui unchecked: none` or no such line. A change with
no screen has no `design pass:` line at all (the gate reads `design pass: none` or `not applicable` as no screen too). On a screen PR the designer review renders the same screens again at your PR's
head, with [review.md](review.md) › The designer review.
