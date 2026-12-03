# Usage — ★★★★★ × PARADOX design

> **2026-12-03: Labern's design language.** "The design language of the minimalist centred version is
> fucking incredible… this is my design language as it is right now." Minimalist · Centred is the reference
> for his apps today (also noted in `~/.claude/DESIGN-PRINCIPLES.md`).

How the Usage menu bar app looks and behaves in its current design. The values below are taken from the
code (`Sources/ClaudeUsageMonitor/ParadoxPopover.swift`, `BrandControls.swift`, `ClaudeWatch.swift`,
`SettingsRedesign.swift`). This file does not cover the old Legacy theme or the Full and Minimalist
layouts.

## Principles

- **Your brand, not an interpretation of it.** Black, white, one grey, Graphik, Canela, the real mark. No
  invented accents.
- **Less is more.** Remove before restyling. Every element earns its place; labels are short and plain.
- **No green or teal on black anywhere except inside the wheel.** The wheel is the one place with colour.
- **The wheel and its number are fixed.** Everything around them can change; they don't.
- **Borders, not shadows. Square corners.** Hairline rules separate sections; nothing is rounded except
  switches.
- **Motion is subtle and has a reason.** Short fades, one small spring, nothing that loops for show. Reduce
  Motion is always honoured.

## Colour

| Token | Value | Use |
|---|---|---|
| `ground` | `#000000` | Every background. Pure black. |
| `ink` | `#FFFFFF` | Values, titles, model names, the mark. |
| `muted` | `#A6A6A6` (white 0.65) | Labels, times, legal line, controls at rest. |
| `hairline` | `#2A2A2A` (white 0.165) | Rules between sections. |
| `hairlineInk` | white 0.40 | Off switches, the dot between grey words. |
| Menu bar preview strip | white 0.09 | The faux menu bar in Settings. |

Rules: values in white, labels in grey. No white on white or black on black. The only inverted element is
the **"Tokens < 0"** label (black text on a white block).

### The wheel's own colours (unchanged)

Defined once (`WheelPalette` in `Settings.swift`) and shared with the menu bar pie. Settings › Menu bar ›
**Pie colour: Legacy | Solid | Gradient** (shown under the Pie icon switch). Solid fills the pie with **one solid
colour** ("where you are"): the colour at the tip of the wheel for the current level (teal → violet → pink). Legacy is the
original teal / amber / red by level. Gradient: the smooth teal → violet → pink across the filled part ("how much you've done"). Default: Solid.
The **Ring** icon always uses the gradient, drawn smooth
(per pixel, no slices).

- Arc: angular gradient `#5EEAD4` → `#A78BFA` → `#F472B6`, starting at 12 o'clock.
- Track: white at 8%.
- Glow: a shadow in the usage colour at 50%, radius 16.

## Typography

| Role | Face | Size (pt) | Colour |
|---|---|---|---|
| Title "Usage" / "Settings" | **Canela Regular** (fallback: system serif) | 26 | ink |
| Session time (e.g. 23:29) | Graphik Regular, tabular digits | 22 | ink |
| Body: model names, values, facts | Graphik Regular | 13 | ink / muted |
| Secondary: times since, captions | Graphik Regular | 12 | muted |
| Section headers in Settings | Graphik Regular, UPPERCASE, tracking 1.4 | 9.5 | muted |
| Legal line | Graphik Regular | 10 | muted |
| "Tokens < 0" label | Graphik Medium | 12 | ground on ink |
| Wheel number | system bold monospaced (unchanged) | 38 | white |
| "USED" | system semibold (unchanged) | 13 | white 50% |

- Graphik is loaded by PostScript name (`Graphik-Regular`, `Graphik-Medium`); if missing, the system font
  at the same weight.
- Numbers that line up in columns use tabular digits.
- **No colons after labels**: "New session", "In 48 min", "Weekly 20%", "Top Model 20%".
- Label + value pairs: label in grey, then a space, then value in white, same size.
- Title options also drawn for comparison: Canela Deck, Canela Text, Graphik Light, Regular, Medium,
  Semibold. Canela Regular is the one in use.

## Layout — the ★★★★★ layout (default)

Width 400 pt. Padding: 24 sides, 22 top, 24 bottom.

1. **Header**: "Usage" (Canela 26) on the left; cog and Quit on the right.
2. **Wheel + facts** (36 pt below header): the wheel (136 × 136) on the left; on the right, aligned
   right:
   - "New session" (13, grey)
   - the time (22, white), 5 pt below
   - "In 48 min", 5 pt below
   - 20 pt gap, then "Weekly 20%", then "Top Model 20%" 7 pt below
3. Hairline rule, 28 pt below.
4. **Usage per turn**: header (12, grey) 20 pt below the rule; five rows, 13 pt apart:
   model name (13, white) left; time since (12, grey) right-aligned beside its figure; figure (13, white,
   tabular) at the right edge. Model names are written "Fable 5.2", "Opus 5.5" (from `claude-fable-5-2`).
5. **Notices** (only when there is something): just above the branding.
6. Hairline rule, 24 pt below.
7. **Footer** (16 pt below the rule): the one-line ★★★★★ × PARADOX™ mark, 150 pt wide, on the left;
   "© 2026 PARADOXICA Ltd." (10, grey) on the right. The whole footer opens paradoxica.co.uk.

## Layout — Centred

The same content as the ★★★★★ layout, centred:

- Header: "Usage" alone, on the right.
- The wheel centred, 30 pt below the header.
- Beneath it (26 pt), centred in one stack: New session / time / In …; then 18 pt; then Weekly / Top
  Model as a small grid: labels share a left edge, percentages a right edge. (A two-column version also exists: session details left, weekly and top model right.)
- Usage per turn as in the ★★★★★ layout.
- Footer: mark with the legal line beneath it on the left; **"Settings  Quit" as words at the bottom right**.

## The mark

- The **one-line** ★★★★★ × PARADOX mark from the brand kit (`paradox-horizontal-paradox-white.svg`),
  flattened to plain outlines (`Resources/paradox-horizontal.svg`), drawn in white.
- **TM**: the letters "TM" in Canela Regular at one fifth of the PARADOX size, cap top on PARADOX's cap
  line, 5 units after the X.
- Never recoloured, never redrawn, never retyped as text.
- The bracketed lockup is the alternative footer (with the long legal line
  "© 2026 PARADOXICA Ltd. · ★★★★★ × PARADOX™").

## Controls

- **Cog and Quit**: grey at rest, white under the pointer (0.22 s ease-out fade); the cog turns an eighth
  (45°) on hover. With Reduce Motion: fade only, no turn.
- Styles drawn for comparison: hairline glyphs (cog + power), words ("Settings  Quit"), small capitals
  ("SETTINGS · QUIT"), a single ellipsis menu. Recommendation: the word "Settings" beside "Quit", because
  everything else is type.
- Touch targets at least 22 × 22 pt.

## Resets and Credits (2026-12-03)

- **Resets N**: limit resets left (claude.ai's "Limit resets · N available"), shown under Weekly / Top Model only
  when there is at least one; hovering shows what they are ("1 full reset, until 10 Dec · 2 Fable resets, until 9 Mar").
- **Credits X/Y**: usage credits remaining of the monthly cap ("£11.50/£50"), or "Off". Settings › Developer ›
  Developer mode, **on by default**.
- Source: `/api/organizations/{org}/usage?cedar_ember=1` (`cedar_ember.grants`, `spend`); parsers in
  `UsageCore/ResetsCredits.swift`; Sentinel check `usage-api-resets`.
- Settings › Menu bar › **Preset**: a two-column grid of dot + word cells, full width (2026-12-03: the two
  right-aligned lines were "hideous").

## Out of usage

When Claude Code hits a plan limit (read from the transcripts: `usageLimitNote: "wrap_up"`,
`apiError: "usage_limit_reached"`, `usageLimitNote: "release"`):

- Just above the branding, **one white bar the full width of the content**, black type (Graphik 12),
  12 × 8 pt padding, three items spread across it with space between:
  **"Tokens < 0"** (Medium) · "Wrapping up…" (only while Claude is finishing past the limit) ·
  "Refill in 48 min".
- Menu bar text becomes "Out until 23:30".

## Size

Settings › Appearance › Size: a slider from **85% to 130%** in steps of 5. 100% is the design size and the
default. It scales the whole popover, wheel included, and everything stays sharp.

## Appearance choices

Settings › Appearance offers only:

- **Style: Legacy | Minimalist.** Legacy is the app as it was before this design (gradient, full layout).
  Minimalist is this design.
- **Layout: Full | Centred**, shown only when Minimalist is chosen (fades in).
- **Size**: the 85–130% slider.

## Settings (redesign)

Width 420 pt, black ground, padding 28 sides, 26 top, 30 bottom.

- Title "Settings" in Canela 30, with a quiet × at the right (Esc closes too; so does clicking away).
  Rows 15 pt, details 12.5 pt, section labels 10.5 pt, choices 14 pt: Settings is read, so it sits a size
  above the popover.
- Appearance: one row of three looks, no label: Legacy · Minimalist · Centred. Then Size, then Model Usage
  Show | Hide (Centred only; Standard always shows Weekly and Top Model).
- Sections, each with a hairline above and an UPPERCASE 9.5 pt tracked label: Appearance, Menu bar, Claude,
  Startup (proposed: Alerts).
- Every row: label (13, white) and optional detail beneath (11, grey) on the left; its control on the right
  edge, so the controls form one column.
- **Choices: underline** (the segmented hairline was tried live and rolled back the same day, "it looks
  terrible here"). ~~Segmented hairline~~ (2026-12-03, "absolutely brilliant" as a mock-up): one 1 pt grey hairline box, a hairline
  between cells, every cell 76 pt wide × 28 pt, the chosen cell solid white with black type, sliding to a new
  choice. Equal cells make every control line up down the right edge. (Underline kept in code to switch back.)
- ~~Text choices (Theme, Layout, Separator): plain words, the chosen one white with a 1 pt white line
  under it, the others grey. The line slides to a new choice (spring, response 0.32, damping 0.86).
- **On/off settings**: the words **On | Off**, the chosen one white with a hairline under it, the same
  control as every other choice. ~~Capsule switch~~ removed 2026-12-03 ("I can't stand it"). Being
  considered: a rounded checkbox, a dot.
- **Menu bar preview**: a strip in white 0.09, 26 pt tall, showing the pie icon and text exactly as the
  menu bar will.
- Wording: "Open at login". (⇧⌘N moved out of Usage into a personal helper, 2026-12-03.)
- Proposed additions: Alerts (warn at 70/80/90%, when I run out, new in Claude Code); a choice of key to
  open Usage. Proposed removals: Theme (does nothing on the ★★★★★ layouts), Last turn (unreadable at
  menu-bar size), Separator (four near-identical marks).

## Motion

- Hover fades: 0.12–0.22 s ease-out.
- Cog: 45° turn on hover.
- Choice underline and switch knob: short springs.
- Nothing loops except a deliberate status pulse; Reduce Motion removes turns and springs.

## Rejected (don't bring back)

- "New in Claude Code": the transcript watcher, its popover line and its .md report. Removed 2026-12-03
  ("absolute trash … never want to see it ever again").

- Green or teal accents on black.
- The five-star meter and big serif percentage in place of the wheel.
- A verbose, outlined out-of-usage card with weekly and model lines; a full white card.
- Grey backgrounds, shadows, rounded cards.
- "A ★★★★★ × PARADOX app" / "Made by" wording.

## Presets drive every menu bar option (2026-12-03)
"If you try the presets, all of the things below it need to modify it." A preset
is a complete menu bar: the look, plus icon, pie colour, percentage, last turn,
next session and separator (`MenuBarLook.preset`). No two presets set the same
values. Change any option afterwards and the picker shows **Custom** in the sixth
cell (`AppSettings.activePreset == nil`). Every look shows exactly what the options
turn on. Ultra Minimalist no longer hides segments.

| Preset | Icon | Pie colour | % | Next session | Separator |
|---|---|---|---|---|---|
| Original | Pie | Legacy | On | On | › |
| Two Tone | Pie | Gradient | On | On | › |
| Compact | Pie | Solid | On | On | ∙ |
| Two Tone Alternate | Ring | – | On | On | › |
| Ultra Minimalist | Ring | – | On | Off | › |

## Settings › Details (2026-12-03)
Appearance holds only how the app looks: Style, Layout, Size. A separate **Details**
section, straight after it and shown only with the Minimalist style, holds the
Show | Hide switches for the facts the popover lists: Predicted token burn, Model
Usage (Centred only) and Reset Tokens; Credits joins it once redesigned. Labern
named the resets "Reset Tokens"; claude.ai's own term is "Limit resets".
With Show on, Predicted token burn always has a line: "After reset" when you won't
run out this session. Hiding it when there was no prediction made Show and Hide
look the same.
