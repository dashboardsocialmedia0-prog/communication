---
name: "Speak with Subha"
description: "Dark-first, monochrome black-and-white AI voice communication coaching system built on deep obsidian surfaces and crisp white action cues."
---

## Overview

Speak with Subha is an AI-powered human communication and emotional intelligence training platform designed for Android mobile devices. The interface uses a strict monochrome black-and-white palette: deep matte black surfaces keep focus on the conversational orb, while crisp white triggers primary actions and neutral tonal steps organize live emotional states and post-call reports.

## Colors

The palette is strictly monochrome with both **Dark Mode** (`#0A0A0A` background, `#FFFFFF` primary) and **White Mode** (`#FFFFFF` background, `#0A0A0A` primary) supported across the system.

- **Primary:** `#FFFFFF` in dark mode and `#0A0A0A` (`light-primary`) in white mode for primary CTAs, active streak highlights, and key progress bars.
- **Secondary:** Neutral grey (`#D4D4D4` / `#525252`) for AI presence indicators and secondary analytical charts.
- **Surfaces & Text:** Matte black (`#0A0A0A`) / pure white (`#FFFFFF`) base surfaces paired with tonal card containers (`#171717` / `#F5F5F5`) and high-contrast foreground text.

```yaml
colors:
  primary: "#FFFFFF"
  on-primary: "#0A0A0A"
  primary-container: "#262626"
  on-primary-container: "#FFFFFF"
  secondary: "#D4D4D4"
  on-secondary: "#0A0A0A"
  secondary-container: "#1F1F1F"
  on-secondary-container: "#F5F5F5"
  surface: "#0A0A0A"
  on-surface: "#FFFFFF"
  on-surface-variant: "#A3A3A3"
  surface-container-low: "#121212"
  surface-container: "#171717"
  surface-container-high: "#242424"
  outline: "#333333"
  outline-variant: "#525252"
  success: "#FFFFFF"
  on-success: "#0A0A0A"
  warning: "#D4D4D4"
  on-warning: "#0A0A0A"
  error: "#FFFFFF"
  on-error: "#0A0A0A"
  light-primary: "#0A0A0A"
  on-light-primary: "#FFFFFF"
  light-primary-container: "#E5E5E5"
  on-light-primary-container: "#0A0A0A"
  light-secondary: "#525252"
  on-light-secondary: "#FFFFFF"
  light-secondary-container: "#EBEBEB"
  on-light-secondary-container: "#0A0A0A"
  light-surface: "#FFFFFF"
  on-light-surface: "#0A0A0A"
  light-on-surface-variant: "#525252"
  light-surface-container-low: "#FAFAFA"
  light-surface-container: "#F5F5F5"
  light-surface-container-high: "#E5E5E5"
  light-outline: "#D4D4D4"
```

## Typography

**Wix Madefor Display** brings geometric clarity and modern character to headings, scores, and call headers. **Instrument Sans** handles all body copy, form labels, and report insights with open counters and high legibility on mobile viewports. **Red Hat Mono** is used for call timers, streak counters, and tabular score readouts.

```yaml
typography:
  display-lg:
    fontFamily: "Wix Madefor Display"
    fontSize: 40px
    fontWeight: 700
    lineHeight: 46px
    letterSpacing: -0.5px
  display-lg-mobile:
    fontFamily: "Wix Madefor Display"
    fontSize: 32px
    fontWeight: 700
    lineHeight: 38px
    letterSpacing: -0.25px
  headline-lg:
    fontFamily: "Wix Madefor Display"
    fontSize: 28px
    fontWeight: 700
    lineHeight: 34px
    letterSpacing: -0.25px
  headline-md:
    fontFamily: "Wix Madefor Display"
    fontSize: 22px
    fontWeight: 600
    lineHeight: 28px
    letterSpacing: -0.15px
  title-lg:
    fontFamily: "Wix Madefor Display"
    fontSize: 18px
    fontWeight: 600
    lineHeight: 24px
    letterSpacing: 0px
  title-md:
    fontFamily: "Instrument Sans"
    fontSize: 16px
    fontWeight: 600
    lineHeight: 22px
    letterSpacing: 0px
  body-lg:
    fontFamily: "Instrument Sans"
    fontSize: 16px
    fontWeight: 400
    lineHeight: 24px
    letterSpacing: 0px
  body-md:
    fontFamily: "Instrument Sans"
    fontSize: 14px
    fontWeight: 400
    lineHeight: 20px
    letterSpacing: 0px
  label-lg:
    fontFamily: "Instrument Sans"
    fontSize: 14px
    fontWeight: 600
    lineHeight: 20px
    letterSpacing: 0.1px
  label-md:
    fontFamily: "Instrument Sans"
    fontSize: 12px
    fontWeight: 600
    lineHeight: 16px
    letterSpacing: 0.25px
  label-sm:
    fontFamily: "Instrument Sans"
    fontSize: 11px
    fontWeight: 500
    lineHeight: 14px
    letterSpacing: 0.3px
  mono-lg:
    fontFamily: "Red Hat Mono"
    fontSize: 24px
    fontWeight: 600
    lineHeight: 30px
    letterSpacing: 0px
  mono-md:
    fontFamily: "Red Hat Mono"
    fontSize: 14px
    fontWeight: 500
    lineHeight: 20px
    letterSpacing: 0px
```

## Layout & Spacing

Designed Android mobile-first (`390px` viewport) using a fluid single-column and 2-column card grid with `16px` horizontal page margins and an `8px` base spacing rhythm (`4px` half-step for micro-alignments). Persistent bottom navigation (`Home`, `Streak`, `Profile`) sits fixed at `72px` height with matching bottom content clearance.

```yaml
spacing:
  gutter-xs: 4px
  gutter-sm: 8px
  gutter-md: 12px
  gutter-lg: 16px
  gutter-xl: 24px
  section: 32px
  page-margin: 16px
```

## Elevation & Depth

Depth is communicated through tonal surface stepping (`#0A0A0A` → `#121212` → `#171717` → `#242424`) paired with hairline `1px` `outline` borders (`#333333`) rather than heavy drop shadows. Subtle radial ambient glows in soft white frame the central AI orb and active streak highlights.

## Shapes

Smooth, friendly rounded geometry softens the technical dark UI: `16px` (`lg`) for standard cards and scenario tiles, `12px` (`md`) for form inputs and buttons, `24px` (`xl`) for hero AI cards and bottom sheets, and `9999px` (`full`) for pills, avatars, and the AI voice orb.

```yaml
rounded:
  sm: 8px
  DEFAULT: 12px
  md: 12px
  lg: 16px
  xl: 24px
  full: 9999px
```

## Motion & Micro-interaction

Interactions feel immediate and organic. Button presses and input focus states respond in `120ms`, while sheets and report cards enter smoothly over `260ms`. During active voice calls, the central AI orb and waveform bars breathe gently to reflect live listening and speaking states.

```yaml
motion:
  state-change:
    duration: 120ms
    delay: 0ms
    timingFunction: ease-out
  surface-enter:
    duration: 260ms
    delay: 0ms
    timingFunction: cubic-bezier(0.2, 0, 0, 1)
  surface-exit:
    duration: 160ms
    delay: 0ms
    timingFunction: cubic-bezier(0.3, 0, 1, 1)
```

## Voice & Content Strategy

- **Tone of voice:** Encouraging, observant, and grounded — like a perceptive communication coach, never clinical or diagnostic. Always frame insights around observable communication behaviour rather than psychological diagnoses.
- **Capitalisation:** Sentence case for body copy, hints, and feedback; Title Case for screen headers, scenario titles, and primary navigation labels.
- **Action labels:** Clear verb phrases (`Start Conversation`, `Create Account`, `View Report`, `Try Again`, `Sign Out`).
- **Numbers & time:** Tabular numerals for scores (`/100`), call durations (`04:32`), daily limits (`15 / 60 minutes`), and streak counts (`12 DAY STREAK`).

## Components

Component implementations live as individual HTML sticker sheet files in
`components/`. Each file contains the canonical, styled HTML components with
`<!-- COMPONENT: name -->` comment markers. Read each file before use.

- **Avatar** → `@components/avatar.html` — `avatar-image`, `avatar-editable`
- **Badge** → `@components/badge.html` — `badge-numeric`, `badge-dot`
- **Button** → `@components/button.html` — `button-primary`, `button-icon`, `button-with-icon`
- **Card** → `@components/card.html` — `card-elevated`, `card-action`, `card-interactive`, `card-interactive-2`
- **Input Field** → `@components/input-field.html` — `input-field-text`, `input-field-icon`
