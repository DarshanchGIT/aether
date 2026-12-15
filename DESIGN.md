# DESIGN.md — Aether (Antigravity × Apple Liquid Glass)

> Approved visual reference: `design_v2.html` (verified clean with `impeccable detect` = 0 findings).

## 1. Visual World & Mode
- **Surface Mode:** Operate (precision, calm restraint, instant scanability for high-stakes tool approvals).
- **Theme Support:** Dark default (smoked obsidian atmospheric glass) + Light mode toggle (luminous porcelain frosted glass).
- **Zero Slop Rules:**
  - Never use emoji or Unicode glyphs as icons — use clean 1.75px stroke minimalist icons (Lucide / custom hairline SVGs / Flutter vector icons).
  - Never use zero-offset colored neon glow shadows (`dark-glow`). Depth comes from subtle downward neutral elevation + crisp optical specular rim borders.
  - Never put curved `border-bottom` directly on rounded rows — use inset hairline dividers (`1px` height, `8px` horizontal inset).
  - Never truncate shell commands inside Approval Cards — always wrap full commands in high-contrast `Google Sans Code` so the user knows exactly what they are approving.

## 2. Typography (Bundled SIL OFL Assets)
Assets located in `app/assets/fonts/`:
- `GoogleSans-Variable.ttf` → Family: `GoogleSans`
- `GoogleSansCode-Variable.ttf` → Family: `GoogleSansCode`

| Role | Family | Size | Weight | Tracking | Line Height |
|---|---|---|---|---|---|
| Screen Title (`Sessions`, `Changes`, `New Session`) | `GoogleSans` | 28 / 24 sp | 500 (Medium) | `-0.03em` | 1.15 |
| Card Heading / Session Title | `GoogleSans` | 15.5–16 sp | 500 (Medium) | `-0.015em` | 1.30 |
| Chat Prose / Body | `GoogleSans` | 15 sp | 400 (Regular) | `-0.005em` | 1.58 |
| Button Label | `GoogleSans` | 13.5–15 sp | 500 (Medium) | `-0.01em` | 1.20 |
| Subtitle / Metadata | `GoogleSans` | 12.5–13 sp | 400–500 | `0` | 1.35 |
| Commands & Diffs | `GoogleSansCode` | 12–12.5 sp | 400 | `0` | 1.60 |

## 3. Color Tokens

### Dark Mode (Default)
- Canvas base: `#0B0C10` with subtle top atmospheric radial wash (`rgba(130, 168, 255, 0.11)` fading to transparent by 58%).
- Glass Surface gradient: `rgba(28, 31, 40, 0.80)` → `rgba(18, 20, 26, 0.88)` + `BackdropFilter(blur: 24)`.
- Glass Surface directional rim: top-left `rgba(255,255,255,0.22)` → mid `rgba(255,255,255,0.04)` → bottom-right `rgba(255,255,255,0.10)`.
- Primary Sheen Pill fill: vertical gradient `#2D3240` → `#1B1F29`, text `#FFFFFF`.
- Primary Sheen Pill animated specular rim (`1.25px` stroke via `CustomPainter` + `SweepGradient` rotating slowly ~7.5s, paused when `MediaQuery.disableAnimations` is true):
  - stops: `rgba(255,255,255,0.10)` → `rgba(226,238,255,0.94)` → `#FFFFFF` → `rgba(176,210,255,0.55)` → `rgba(255,255,255,0.06)`.
- Secondary Quiet Glass Pill fill: `rgba(255,255,255,0.045)`, rim `rgba(255,255,255,0.18)` → `rgba(255,255,255,0.04)`, text `#D2D7E2`.
- Text Primary: `#F5F7FA` | Code Text: `#E8ECF4` | Text Muted: `#9AA1B2` | Text Subtle: `#828A9C`.
- User Chat Bubble: `rgba(255,255,255,0.09)` | Code Container: `rgba(0,0,0,0.38)` | Divider: `rgba(255,255,255,0.075)`.
- Status Semantic:
  - Live / Online: `#5EE09E`
  - Approval Pending: `#F5BE68` (with crisp 3px `rgba(245,190,104,0.22)` ring — no blur)
  - Accent / Tailscale / Action Link: `#8AB4FF`
  - Diff Add: bg `rgba(94,224,158,0.11)`, text `#8FF0BD`
  - Diff Delete: bg `rgba(251,113,133,0.11)`, text `#FDA4AF`

### Light Mode
- Canvas base: `#F3F5F8` with top atmospheric radial wash (`rgba(138, 174, 255, 0.14)`).
- Glass Surface: `rgba(255, 255, 255, 0.86)` + `BackdropFilter(blur: 24)` + hairline `rgba(15, 23, 42, 0.075)` + soft ambient shadow `rgba(15,23,42,0.11)`.
- Primary Sheen Pill fill: `#252933` → `#111318`, text `#FFFFFF`, same animated white specular rim.
- Secondary Glass Pill: `rgba(255, 255, 255, 0.78)`, border `rgba(15, 23, 42, 0.08)`, text `#1F2430`.
- Text Primary: `#111318` | Code Text: `#181C24` | Text Muted: `#585F6E` | Text Subtle: `#6A7180`.
- Status Semantic: Live `#15803D`, Approval `#B45309`, Accent `#1D4ED8`.

## 4. Geometry & Floating Chrome
- **Primary & Secondary Buttons:** Full Pill (`BorderRadius.circular(9999)`).
- **Glass Cards & Modals:** Continuous smooth rounded corners (`24px`–`26px`).
- **Code Blocks inside Cards:** `14px` radius.
- **Floating Bottom Dock:** Inset frosted glass pill (`Sessions`, `Changes`, `Chat`) paired with a detached circular `46×46` specular-rimmed `+` orb button on the right, hovering over a soft bottom gradient scrim so scrolling content melts cleanly behind it.

## 5. Core Screens
1. **Home (Landing):**
   - Header: Concept 4 `aether_logo.png` + `Aether` title + quiet `N Laptops` glass status pill (expands inline Liquid Glass Connected Machines drawer with `+ Pair Laptop` & theme switch).
   - Compact Live Agent Status Strip (`Claude`, `Gemini`, `Codex`) showing real running/waiting counts (`standby` when idle); tapping filters `Sessions`.
   - Hero Approval Card (only rendered when 1+ tool approvals are pending — shows full command, `Inspect`, `Decline`, and specular `Allow`).
   - **Active now** (running / recent-today sessions, capped at 5) + `View all`.
   - **Pinned** & **Projects** 2-column Liquid Glass grids: pinned projects appear first with a subtle glacial-blue Liquid Glass gradient and pin badge; unpinned recent projects appear below with live git branch, `+N` diff badge, and active agent icons.
2. **Sessions (Paginated Browser):**
   - `Sessions` title + `Showing N of M` count, Agent filter pills (`All`, `Claude`, `Gemini`, `Codex`, `Shell`), removable Project filter chip (`Pin/Unpin`, `+ New here`), and 10-per-page infinite scroll pagination.
   - Tapping the `+` orb inside a project-filtered view prompts **`New in <project>`** vs. **`Choose another folder…`**.
3. **Active Session (Chat & Terminal):**
   - Floating glass top bar: circular Back pill, centered Project + `Agent · Host`, `+N` diff pill + Terminal toggle icon for PTY sessions.
   - Lazy `ListView.builder` + `SelectionArea` rendering rich Markdown (`AetherMarkdownView`: headings, tables, fenced code blocks with Copy, clickable Ticket/PR/Commit/Web link pills), collapsed consecutive tool runs (`Ran N steps ▾`), Git Changes summary card, quick-action chips, live `Thinking…` indicator, and floating `↓ Latest` scroll pill.
   - Floating bottom Liquid Glass composer pill: circular Mic button (voice dictation), live text input, circular specular Send button.
4. **Changes (Diff Viewer):**
   - Horizontal scrollable file pills (`file.ts +34 −9`) + clean glass diff container in `GoogleSansCode` with muted green/red hunk highlights.
5. **New Session Sheet:**
   - Segmented glass Machine selector, Workspace directory browser row (pre-filled when launched from a project), Agent pill selector (`Claude`, `Gemini`, `Codex`, `Shell` with brand icons), multiline Prompt box with Dictate button, and full-width specular-rimmed `Start <Agent>` CTA.
6. **QR Pair Screen:**
   - Camera viewfinder with clean rounded glass framing + manual URL/token fallback for testing on emulator/without camera.
