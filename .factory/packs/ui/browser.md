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

## Measuring

When screenshots time out or fail but the tool can run a script in the page, measure what the checklist asks instead
of looking at it: computed styles and box sizes (a tap target's size, a font size), `scrollWidth` against
`clientWidth` for a horizontal overflow at the narrowest width, and the contrast ratio worked out from the computed
text and background colours in each colour mode. A measured value is evidence like a screenshot; name how you got it.

## Evidence

Every result you report from a screen names the viewport (name or size), the colour mode, the language and what you
saw: the screen text, a measured value (a size, a contrast ratio) or a screenshot path. A screenshot is evidence of
what the browser showed at that size; it is not proof of how the real device shows it.
