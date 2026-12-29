# Looking at a screen

How the validator, the reviewer and the `ui` hunter open the app's screens when the ui pack is on (`factory.yaml` ›
`packs` lists `ui`). Each agent starts the app as its own file says; this file says how to look at it.

## What the overlay names

Read these lines from `AGENTS.md` › Stack (the validator reads `AGENTS.md` from the PR's base branch, as its file
says):

| Line | Gives |
| --- | --- |
| `Browser tool for ui assertions:` | the tool you drive the screens with, as the runtime offers it to you |
| `Target viewport for ui:` | the name, width and height of the main screen size |
| `Narrowest supported width for ui:` | the smallest width the app must still work at |
| `Colour modes for ui:` | light, dark, or both |

And from elsewhere in the overlay: the user-facing languages (`AGENTS.md` › Language, the first is the main one),
the glossary (where `AGENTS.md` names it) and `.factory/voice.md` when it exists.

- **No browser tool line, or `none`:** you cannot look at a screen. `ui` assertions are unchecked, "no browser tool
  named by the project", as the validator's file says.
- **The tool is named but this session or machine does not have it:** what needs it is unchecked, and the missing
  piece goes under "Could not check" for the lead. Never install a browser or a tool yourself.
- **No viewport line:** use the tool's default size, write that size in your evidence, and say under "Could not
  check" that the project names no target viewport. Never pick a device for the project.
- **No colour modes line:** check the mode the app opens in, and say which one.

## Opening a screen

1. Set the viewport **before** the first load: the target viewport for assertions and reviews, unless the assertion
   or the checklist item names another size. Check the narrowest supported width when a checklist item or the area
   asks for it.
2. Set the colour mode through the tool's colour-scheme setting, or through the app's own setting when it has one.
   Reload after a change, so the app starts in that mode.
3. Set the language through the app's own language setting when it has one, otherwise through the browser's
   preferred language. The main user-facing language is the default.
4. Load `http://127.0.0.1:$PORT<path>` on the app you started yourself, never a deployed environment.
5. Act the way a user does: tap or click the visible control, type into the visible field. Read the result from the
   screen and the accessibility tree the tool exposes, not from the page source.
6. **Check the true width.** A desktop browser's classic scrollbar takes width from the page: in a 360 px window it
   left 345 px, while the page's media queries still saw 360. A phone's scrollbar overlays the page and takes
   nothing. Run `innerWidth - document.documentElement.clientWidth` in the page; when it is not 0, set
   `document.documentElement.style.scrollbarWidth = 'none'`, check the difference is now 0, and say so in your
   evidence. A tool that cannot run a script states the window size only, and that the scrollbar was not measured.

## Capturing

Take screenshots with the browser tool the project names, in this order:

1. **The tool itself:** open, resize, set the colour mode, then its screenshot (a snapshot saved as a PNG). A rule
   in the project that says the tool times out is a reason to try once and record the result, not to skip it: such
   timeouts depend on the machine and the tool's version.
2. **When the tool's screenshot fails or times out** (name the call and its error): the project's own Playwright,
   only when the project already depends on it (its lockfile lists it, and `commands.setup` installed it into the
   worktree), with the browsers already on the machine. From the worktree root:
   `node_modules/.bin/playwright screenshot --viewport-size=<width>,<height> --color-scheme=<light|dark>
   --wait-for-timeout=1000 http://127.0.0.1:$PORT<path> <scratch>/<name>.png`. Never `npx` a version the project does
   not pin, never `playwright install`, never a new package (a new tool is gate H2). A browser it says is missing
   goes under "Could not check" for the lead.
3. **Neither works:** measure, as below.

## The standard capture set

For every screen a change adds or changes, capture these. Each capture is one screenshot (or measurement) and one
line of evidence.

1. **The target viewport.**
2. **The narrowest supported width**, at its true width (step 6 above).
3. **Each colour mode** the project names.
4. **Text at 200 %:** at the target viewport and at the narrowest width, double the app's own root size in the page:
   `r = document.documentElement; was = r.style.fontSize`, then
   `r.style.fontSize = 2 * parseFloat(getComputedStyle(r).fontSize) + 'px'`.
   A percentage such as `'200%'` would be twice the browser's default, not twice the app's root size. Put it back
   (`r.style.fontSize = was`, or reload) before the next capture, so each one starts from the app's own size. It
   grows what is sized in `rem` and `em`, as a browser's text-size setting does; text that does not grow is part of
   what you report.
5. **Data at the app's length limits:** the longest name, the largest number and the longest translation the app
   allows, in each user-facing language, entered or loaded the way a user or the app's own test data does. A limit
   you could not load is unchecked, with why.

A capture you could not take is listed, with its reason, under "Could not check" (or as a `ui unchecked:` line when
the ui checklist asks for it). On a pull request, the set goes on the PR as its screens record: one comment of its own
for the head, as the core's `reference/merge-gate.md` › Rendered evidence says (`.factory/reference/merge-gate.md` in a
project). The simulator's set is in [simulator.md](simulator.md).

## Measuring

When screenshots time out or fail but the tool can run a script in the page, measure what the checklist asks instead
of looking at it: computed styles and box sizes (a tap target's size, a font size), `scrollWidth` against
`clientWidth` for a horizontal overflow at the narrowest width, and the contrast ratio worked out from the computed
text and background colours in each colour mode. A measured value is evidence like a screenshot; name how you got it.

## Evidence

Every result you report from a screen names the viewport (name or size), the colour mode, the language, the text
size when it is not the default, and what you saw: the screen text, a measured value (a size, a contrast ratio) or a
screenshot path. A screenshot is evidence of what the browser showed at that size; it is not proof of how the real device shows it.
