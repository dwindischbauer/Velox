# Velox — Design System (`unslop` + `impeccable.style` Operate Mode)

## Aesthetic Direction
Lightroom Classic darkroom precision paired with GoPro functional minimalism. The image or video frame is always the bright hero; the chrome stays quiet, matte, and out of the way.

## Color Tokens
- `canvas`: `#0D0E10` — Matte darkroom charcoal behind photos and videos
- `surface`: `#16181C` — Tool drawers, navigation bars, sheets
- `surfaceElevated`: `#1F2228` — Segmented controls, filter chips, active pills
- `hairline`: `#2A2E36` — 1pt structural dividers and subtle outlines
- `textPrimary`: `#F2F4F7` — Active labels, numeric readouts
- `textSecondary`: `#98A0AD` — Inactive tool labels, metadata
- `textTertiary`: `#676F7D` — Subtle rulers, hints, empty-state secondary copy
- **Single Accent (`accent`):** `#00A3FF` — Active slider fills, active tool underline, primary `Exportieren` CTA, live selection rings
- **Semantic Status:**
  - `statusConnected`: `#22C55E`
  - `statusRaw`: `#F59E0B` (`RAW` / `LOG` badge)
  - `statusDestructive`: `#EF4444`

## Typography & Rhythm
- System SF Pro (`Font.system`), weights restricted to `.regular` (400), `.medium` (500), `.semibold` (600).
- **Mandatory `.monospacedDigit()`** on every numeric readout: EV, Kelvin, percentages, megabytes, durations, item counts.
- Spacing scale: `4 / 8 / 12 / 16 / 24pt`. Contact sheet uses edge-to-edge `2pt` gutters.
- Uniform SF Symbols (`weight: .medium`), no mixed icon sets.

## Core Interaction Craft
- **Precision Sliders:** Bipolar (center zero tick, filled from center) and unipolar tracks with a subtle tick ruler, soft `UIImpactFeedbackGenerator` detent when crossing `0`, and double-tap to reset.
- **Press-and-Hold Before/After:** Long-press directly on the photo/video canvas shows the unedited Original with a quiet `Original` pill.
- **Live RGB Histogram:** Compact translucent overlay toggleable in the top studio bar.

## Hard Anti-Slop Bans
- No purple gradients, gradient text, colored glows, or ambient halos.
- No emoji anywhere in UI labels, buttons, badges, or empty states.
- No glassmorphism used as decoration.
- No uppercase tracked eyebrow/kicker labels above headings.
- No nested cards inside cards.
- No exclamation marks in UI copy.
- No looping or bouncy animations (crisp exponential ease-out only).
