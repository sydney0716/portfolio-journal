# Design

Portfolio Journal is a quiet, private ledger. The interface should feel like a
well-kept notebook of numbers: calm, precise, and readable for long sessions.
Numbers are the content; chrome stays out of the way.

All tokens live in `lib/theme/app_theme.dart`. Screens use theme text styles and
`AppTheme` constants; they do not define their own colors or font sizes.

## Principles

1. **Numbers first.** Amounts, prices, and returns get the strongest type.
   Labels are quieter than the values they describe.
2. **One emphasis per area.** If everything is bold or colored, nothing is.
   Use weight, size, or color for emphasis, not all three.
3. **Space before lines.** Separate groups with spacing first, a hairline
   second, and a filled surface last. Do not wrap every section in a box.
4. **Color carries meaning.** Gain, loss, warning, and selection are the only
   colored states. Decoration stays neutral.
5. **Calm by default.** No gradients, glows, shadows, or animated flourishes.
   Motion is short and only confirms an action.

## Color

Neutral graphite grays, one accent, and muted semantic colors.

| Token | Hex | Use |
| --- | --- | --- |
| `background` | `#111113` | App and rail background |
| `surface` | `#18181B` | Raised panels, dialogs, menus (use sparingly) |
| `surfaceAlt` | `#202024` | Inputs, selected rows, chips, rail indicator |
| `surfaceHover` | `#27272C` | Hover and pressed states |
| `border` | `#2A2A30` | Hairline dividers and quiet outlines |
| `borderStrong` | `#3C3C44` | Focused or emphasized outlines |
| `text` | `#ECECEF` | Primary text and values |
| `textMuted` | `#9D9DA6` | Labels, secondary text |
| `textSubtle` | `#6C6C75` | Captions, disabled, axis labels |
| `accent` | `#8DA9F4` | Selection, focus, links. Never decoration |
| `positive` | `#4CB782` | Gains, positive returns |
| `negative` | `#E5625C` | Losses, negative returns, errors |
| `amber` | `#D9A441` | Stale data and warnings |

Rules:

- Gains are green and losses are red (US convention), in every market
  including KRW assets.
- Gain and loss colors apply to the change value only (number, sign, or small
  badge), never to whole rows or backgrounds.
- Primary buttons are light (`text` fill, `background` label). Accent is not a
  button color.
- Charts use `AppTheme.chartPalette` for categories. Do not use gain/loss
  colors as category colors.
- Do not add new hex values in screens. Add a token here and in `AppTheme`
  first, only if no existing token fits.

## Typography

System font (SF Pro on macOS, Roboto on Android). Numbers use tabular figures
so columns line up. Weights are 400, 500, and 600 only.

| Theme style | Size / weight | Use |
| --- | --- | --- |
| `headlineMedium` | 28 / 600 | One hero value per screen (portfolio total) |
| `titleLarge` | 20 / 600 | Screen titles, asset name |
| `titleMedium` | 15 / 600 | Section titles, key row values |
| `bodyLarge` | 15 / 400 | Prominent body values |
| `bodyMedium` | 14 / 400 | Default text and table values |
| `bodySmall` | 12 / 400, muted | Secondary text |
| `labelLarge` | 13 / 500 | Buttons, tabs |
| `labelMedium` | 12 / 500, muted | Field and column labels |
| `labelSmall` | 11 / 500, subtle | Captions, chart axes, stale markers |

Rules:

- Use `Theme.of(context).textTheme` styles. Adjust with `copyWith(color: …)`
  for semantic color only; do not set `fontSize` in screens.
- Section titles use sentence case. No all-caps headings.
- Bold (600) is for values and titles, not for labels or whole paragraphs.

## Space and shape

- Spacing scale: 4, 8, 12, 16, 24, 32 (`AppTheme.space*`). Use 24 between
  sections, 12–16 within a section, 4–8 between a label and its value.
- Radius: 6 for small controls (chips, inputs, buttons), 10 for panels and
  dialogs (`AppTheme.radiusSmall`, `AppTheme.radius`).
- Hairlines are 1 px `border`. Tables use row dividers only, no vertical lines.
- No elevation or drop shadows. Dialogs and menus sit on `surface` with a
  `border` outline.

## Components

- **Icons:** only for icon-only controls whose meaning is conventional
  (refresh, close, paging and expand chevrons, date picker, note). No
  decorative icons: none beside titles, labels, settings rows, empty states,
  status chips, or inside text buttons. No logo glyph.
- **Navigation (macOS):** a text-only sidebar, always expanded, on the
  background color and separated by a hairline. The selected item uses
  `text` color at weight 600, not accent or a background; only the hovered
  item gets a `surfaceHover` background. Compact layouts
  use a drawer with the same text items.
- **Sections:** a title row plus content. Add a panel surface only when the
  content must read as one object (a chart, a form).
- **Tables:** muted `labelMedium` headers, `bodyMedium` values, numbers
  right-aligned with tabular figures.
- **Stale data:** a short `Stale` marker in `labelSmall` with `amber`. No ages,
  explanations, or banners (see `AGENTS.md`).
- **Empty states:** one short line and one action. No illustrations.

## Platform

- macOS keeps the navigation rail and pointer-friendly density.
- Android uses compact layouts, bottom navigation, and full-screen forms
  rather than shrunken desktop dialogs. The same tokens apply.
