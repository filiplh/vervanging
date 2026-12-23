# UI review checklist

The reviewer walks this checklist when the ui pack is on (`factory.yaml` › `packs` lists `ui`), after the project's
review checklist. The steps, the core protocol, the priorities and the comment format are in the reviewer agent
(`.claude/agents/factory-reviewer.md` in a project). A project without the pack never loads this file.

## How to walk it

For each item, check its trigger against the diff. An item whose trigger does not match is skipped silently; a diff
that changes nothing a user sees matches none. When it matches, look where the item says and file a finding only
when you can name the concrete case that goes wrong: which screen, at which width and mode, shows what. The P-level
given is the usual one; the core priorities decide in the end.

**Look at the screen** when the item says so and the project names a browser tool: start the app as the reviewer's
step 4 says and open the screen as [browser.md](browser.md) says, in the copy you read from the PR's base branch with
this file (the reviewer's step 1), never the PR head's. A screen a simulator shows (the project names simulator
devices) is opened as [simulator.md](simulator.md) says instead, in your base-branch copy too, on the devices the
project names; "the target viewport" below then means each of those devices, and "the narrowest width" the smallest
of them. When the tool's screenshots fail but it can run a script in the page, measure instead, as
[browser.md](browser.md) › Measuring says. Without a browser tool or simulator devices, or when the app does not start
or build, read the code and file only what the code shows for certain.

**An item you could not check** (its trigger matched, but you could neither see nor measure it on a screen) goes on
its own line under "Needs human": `ui unchecked: <item> on <screen>, <width and mode>`. Never leave it only under
"Could not check", which blocks nothing. It is not a human gate and is not counted in `human=`. The lead covers each
such line before the gate: with a narrow re-review that measures, or with validator assertions at the narrowest
width and in each colour mode. Only what neither can show goes to the user.

**Seen apart from judged.** A finding states what you saw or measured (the width, the mode, the size, the ratio, the
screen text). How a person would feel about it, or where they would tap by mistake, is a judgement: put it under
"Needs human" with the rules file's marker, not as a finding stated as fact.

The project's review checklist owns its own items (its copy item among them). Where an item here covers the same
ground, it adds what only the screen shows; it never replaces the project's rule.

## The checklist

1. **A tap target too small or too close.**
   *Trigger:* the diff adds or changes a control a user taps or clicks (a button, a link, a toggle, an icon button, a
   list row that acts), or the spacing, padding or size around one.
   *Look:* on the screen at the target viewport, each changed control's hit area against the minimum the project's
   rules name, else the target-size criterion of the accessibility standard the project follows, else WCAG 2.2
   success criterion 2.5.8 (24 by 24 CSS pixels, or enough space around it). Two targets close enough that one
   press could hit either count too.
   *Usually:* **P2**; **P1** when the control is the screen's main action or does something hard to undo.

2. **A layout that breaks at the project's widths.**
   *Trigger:* the diff changes a screen's layout, styles or content, adds a screen, or adds text that can grow (a
   name, a count, a translated string).
   *Look:* open the screen at the target viewport and at the narrowest supported width. Look for a horizontal scroll
   the screen should not have, clipped or overlapping text, a control pushed off screen or under a fixed bar, and the
   longest text in each user-facing language `AGENTS.md` › Language lists.
   *Usually:* **P2**; **P1** when an action on a main path cannot be reached at a supported width.

3. **Contrast too low.**
   *Trigger:* the diff changes colours, theme values, text over an image or a gradient, or the look of a disabled,
   placeholder or focus state.
   *Look:* measure the contrast of changed text and essential icons against what is behind them, in each colour mode
   the project supports, against the contrast threshold the project's rules name, else the contrast criteria of the
   accessibility standard the project follows, else WCAG 2.2 AA (4.5:1 for normal text, 3:1 for large text and for
   the edges of controls and focus indicators). Decorative elements and truly disabled controls are exempt.
   *Usually:* **P2**; **P1** when the text is the only way to read a main action or an error.

4. **A colour mode left behind.**
   *Trigger:* the project supports more than one colour mode (`AGENTS.md` › Stack › Colour modes) and the diff adds a
   screen, changes colours or theme values, or adds an image, icon or illustration.
   *Look:* the changed screen in every supported mode. A colour written directly instead of from the theme, an icon
   that disappears against the background, an image with a light box in dark mode, a mode that falls back to the
   other after a reload.
   *Usually:* **P2**; **P3** when only a decorative element is off.

5. **Focus and labels missing.**
   *Trigger:* the diff adds or changes a control, a form field, a dialog or sheet, a custom widget, or an icon-only
   button.
   *Look:* in the accessibility tree the browser tool exposes (or the markup, without one): every control has a name
   a screen reader would read, every field a label tied to it, and an error is tied to its field. With a keyboard:
   each control is reachable, the focus is visible, the order follows the reading order, and a dialog takes the focus
   when it opens and gives it back when it closes.
   *Usually:* **P2**; **P1** when a control on a main path has no name or cannot be reached.

6. **Copy that leaves the glossary or the voice.**
   *Trigger:* the diff adds or changes text a user sees on a screen, including error messages, empty states and
   labels read only by a screen reader.
   *Look:* each string, as it shows on the screen, against the glossary (where `AGENTS.md` names it) and
   `.factory/voice.md` when it exists: a term the glossary has under another word, a word the glossary says to
   avoid, a tone the voice file rules out. In each user-facing language `AGENTS.md` › Language lists: the text exists,
   is not left in the main language, and is not cut off.
   *Usually:* **P2** when a term contradicts the glossary or a language is missing; **P3** for tone alone.
