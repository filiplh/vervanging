---
name: impeccable-guidance
description: Design guidance for screens, from a reviewed subset of Impeccable's references - plan a screen's layout, type, colour and copy before building it, and critique or audit it after it renders, on the web and in native iOS apps. Use when a change adds or changes a screen a person sees and the design pack's build.md or review.md sends you here, or when asked to plan or critique a screen. Not for a change that touches no screen.
---

# Design guidance for screens

This skill routes you to the right design reference for one job on one platform. The references in `reference/` are
Impeccable's, copied or adapted (each adapted file says so on its first line); this file is not. Where it comes from,
and every upstream file with its verdict: [SOURCES.md](SOURCES.md).

It is plain instructions. It runs no program, fetches nothing, installs nothing, starts no other agent and asks no one
a question. When a reference tells you to run a command, open a live browser, delegate to a sub-agent or ask the user,
that step is not available here: skip it, and say in your report which step you skipped.

## 1. The project's own conventions come first

Before any reference, read the project's design conventions when they exist: `DESIGN.md`, `PRODUCT.md`, or the file
the rules file (`AGENTS.md`) names for them, plus the components and tokens the screen already uses. They win over
everything here, as the upstream skill says itself: the brief wins, and refinement keeps the incumbent identity,
behaviour, copy and everything outside scope. A reference that would change the visual identity (a new palette,
new faces, a new visual world) is out of scope: say so in your report instead of doing it.

## 2. The platform

Read it from `AGENTS.md` › Stack and the files the change touches:

| Platform | When | References |
| --- | --- | --- |
| iOS | the Stack has the ui pack's simulator lines (`Simulator devices for ui:`), or the screen is native code for Apple hardware (SwiftUI, UIKit, an Xcode project) | the iOS column below |
| Web | a web stack (the ui pack's `Browser tool for ui assertions:` line, a web framework), or the screen is web markup | the web column below |

Both can apply in one project: each changed screen takes its own platform. Android is not in this version: for an
Android screen, use the platform-neutral references (layout, type, colour, copy, critique, harden) and say in your
report that the Android reference is not available.

## 3. The surface's mode

Choose the mode from the screen, not the product, as the upstream skill does:

- **Operate:** the visitor completes a task (apps, dashboards, tools, settings). Scanability, consistency and familiar
  controls lead. Depth: [reference/operate.md](reference/operate.md).
- **Read:** the visitor understands something (docs, articles). Structure for comprehension first; operate.md's
  typography and consistency notes apply.
- **Persuade:** the visitor decides and acts (landing pages, pricing). A clear offer and a visible primary action.
- **Experience:** the visitor is inside the work (portfolios, galleries). The work leads; chrome recedes.

## 4. The job

| Job | Web | iOS |
| --- | --- | --- |
| **Plan, before building a screen** | [shape.md](reference/shape.md) for the brief, then what the screen needs of [layout.md](reference/layout.md), [typeset.md](reference/typeset.md), [colorize.md](reference/colorize.md) and [clarify.md](reference/clarify.md) | [ios.md](reference/ios.md) first, then the same references; [adapt.native.md](reference/adapt.native.md) when the screen must work across device classes |
| **Build** | [craft-floor.md](reference/craft-floor.md) right before any UI edit | the same, inside [ios.md](reference/ios.md)'s conventions |
| **Critique, after it renders** | [critique.md](reference/critique.md) with [critique-rubric.md](reference/critique-rubric.md), then [audit.md](reference/audit.md) | [critique.md](reference/critique.md) with [critique-rubric.md](reference/critique-rubric.md), judged against [ios.md](reference/ios.md) as well, then [audit.native.md](reference/audit.native.md) |
| **Sizes, edge states, final pass** | [adapt.md](reference/adapt.md), [harden.md](reference/harden.md), [polish.md](reference/polish.md) | [adapt.native.md](reference/adapt.native.md), [harden.md](reference/harden.md), [polish.md](reference/polish.md) |

**Planning without an interview.** [shape.md](reference/shape.md) is written for a conversation. In a build there is
none: the issue, the project's conventions and the code answer its questions; what they leave open, you assume,
mark plainly as an assumption, and list in your report. Keep the brief to the three to five bullets shape.md allows for
a settled task, and write no code until it exists. Where shape.md would choose a new visual direction, take the one
the project's conventions set, or list the choice as an open decision.

## 5. Rendered evidence

A critique judges what was seen rendered. Get it this way:

- **The ui pack is on** (`factory.yaml` › `packs` lists `ui`): a web screen through `.factory/packs/ui/browser.md` at
  the project's target viewport, narrowest width and colour modes; an iOS screen through
  `.factory/packs/ui/simulator.md` on the devices the project names. Those files decide how to capture; the capture
  commands in [ios.md](reference/ios.md) › Verifying the build are background, never a second way.
- **The ui pack is off, or a capture is not possible:** judge from the source and committed screenshot fixtures, and
  never boot, change or capture a simulator or browser on your own. Every size, appearance (light, dark), text size
  (including the largest accessibility size on iOS), state and interaction you did not see rendered is listed as
  **unchecked**, with the reason. Never write a rendered check as passed when you read only the source.

## 6. What this copy leaves out

The upstream skill does more than this copy. Not available here: its launcher (the `impeccable` command and every
subcommand: context, detect, shot, measure, live, critique and audit storage, font fetching), live mode and
`generate`, the new-work world builder and its image comps, `init`, `document`, `extract`, `hooks`, `doctor`, the
delegate agents, the commands `animate`, `bolder`, `quieter`, `distill`, `delight`, `onboard`, `optimize`,
`overdrive` and `visualize`, and the Android reference. When a shipped reference mentions one of them, skip that
step and say so. A new font, icon set or image asset is a new dependency: it follows the project's licence rules and
its human gate, never a reference's advice to fetch one.
