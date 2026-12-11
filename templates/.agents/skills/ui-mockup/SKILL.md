---
name: ui-mockup
description: "Show a new or redesigned screen to the owner as an HTML+CSS mockup, never as text, approved before anything is built. Not for a minor tweak."
category: core
---

# UI Mockup

> The owner validates a design by looking at it, not by reading about it. A text brief, even rendered markdown, hides what a screen will look like until it is built. On one project 13 slices were built from a text brief and then rejected on first sight. On another, one HTML mockup settled a result screen in one review.

## When

- **Yes:** a new screen, a redesign of an existing screen, a new layout for a list, a table, a dashboard or a form, a change of navigation.
- **No:** a minor tweak, a copy change, a colour or spacing fix, one field added to a form that follows its existing pattern. Say "minor tweak, no mockup" in the spec and go on.
- **When in doubt, make the mockup.** It costs one file. Building the wrong screen costs slices.

## Who

Read `.agents/personas/designer.md` in full before you draw, and work as the Designer for the whole skill. Read the code repository's `DESIGN.md` (`.agents/skills/design-system/SKILL.md`) and one or two existing screens the new one must match.

## What to make

One self-contained HTML file per screen: inline CSS, no build step, no external request except a web font the product already uses. It opens with a double click.

- **The product's real look.** Colours, type, spacing and components from `DESIGN.md` and the token file. Not a generic wireframe and not a new style.
- **Realistic data.** Real names, lengths, numbers and dates in the formats `DESIGN.md` fixes. Include one long value and one unknown value, shown as the product shows an unknown.
- **The states that matter.** The main state first, then empty, loading, error and the edit state when the screen has them, as tabs or as stacked sections with a heading each.
- **Width.** The product's main width. Add the narrow width when the screen is used on a phone.
- **Static.** Hover and focus styles yes, application logic no. Links between screens of the same set may work.
- **No lorem ipsum, no placeholder boxes** where the real component exists.

Save it next to the document it illustrates, in a `mockups/` folder: `…/<Project>/blueprint/mockups/<screen>.html` for a Design Brief, `<implementation folder>/mockups/<screen>.html` for a spec. The file in the repository is the reference that Build and the reviewer use.

## How to show it

- **Your harness can publish a page** (Claude Code or claude.ai with the Claude artifacts tool): publish each mockup as a private artifact and give the owner the link. The file in the repository stays the source.
- **It cannot** (Codex, Antigravity, a terminal-only session): give the owner the absolute path and the command that opens it (`xdg-open <path>` on Linux, `open <path>` on macOS).

Then ask one question: approve, or what to change. Change the HTML and show it again. Do not move the discussion back into prose.

## The gate

- **Interactive:** no spec is locked and no slice is carved for a screen whose mockup the owner has not approved. Record the approval in the document: `Mockup approved <date>: mockups/<screen>.html`.
- **Unattended loop:** a Spec beat on a redesign with no approved mockup writes the mockup, then asks for approval in a question round (`.agents/workflows/unattended-loop.md`). Nothing is built on it until the owner answers.
- **Build and review:** Build implements the approved mockup. The Designer's Review Lens compares the built screen with it. A difference is a finding unless the spec records the reason.
