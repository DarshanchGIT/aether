# ROADMAP.md — Aether Post-v1 Roadmap

Living roadmap capturing live-testing feedback, UX/IA upgrades, and performance/infrastructure milestones for **Aether**.

---

## Shipped (v1.1 — Brand & Polish)
- [x] **App Logo (Concept 4 — Levitating Command Chevron):** Android Adaptive Icon (`ic_launcher` + monochrome themed vector), legacy `mipmap-*` densities, dark `#0B0C10` cold-start launch background, and bundled splash mark.
- [x] **Agent Brand Icons:** Exact `claude`, `gemini`, and `codex` icons from `../agent-monitor/icons/` + Lucide terminal icon displayed across Sessions, Approval Cards, Chat header/empty state, New Session selector, and Changes header.
- [x] **Liquid Glass Splash & Micro-Motion:** Non-blocking ~820ms animated startup overlay, smooth tab transitions, animated drawer/approval expansion, and tactile press scale.

---

## Milestone 1 — Home IA, Paginated Sessions & Rich Live Chat *(Shipped)*
- [x] **Rename `Antigravity` → `Gemini` in UI:** Update `AgentKind.agy` display label to `Gemini` everywhere (keep wire value `agy` backwards-compatible).
- [x] **New `Home` Landing Screen (Approved Option A in `design_v2.html`):**
  - Concept 4 logo + `Aether` header + `N Laptops` Machines drawer.
  - Compact clickable Live Agent Strip (`Claude`, `Gemini`, `Codex`) that jumps to filtered Sessions.
  - Hero Approval Cards → **Active now** (running/recent today) → **Projects** (recent directories with active agent icons).
  - Updated floating bottom dock: `Home | Sessions | Changes` + detached `+` orb.
- [x] **Paginated & Filterable `Sessions` (`10` per page + infinite scroll):**
  - Bridge `GET /api/sessions?limit=10&offset=0&agent=...&cwd=...` returning `{ sessions, total, hasMore }`.
  - App loads first 10 sessions and fetches 10 more on scroll / `Load 10 more`, with Agent filter pills + removable Project filter chip (`+ New here`).
- [x] **Fix Gemini (`agy`) Historical Transcript Loading:** Read `~/.gemini/antigravity-cli/brain/<id>/.system_generated/logs/transcript.jsonl` (and `~/.gemini/antigravity/brain/...`) on demand, inferring project `cwd` and loading real user/assistant/tool turns instead of hanging on empty transcript.
- [x] **Rich Markdown Rendering & Raw HTML/XML Stripping:**
  - Bridge + Flutter sanitizer stripping raw harness XML/HTML tags (`<USER_REQUEST>`, `<ADDITIONAL_METADATA>`, `<system-reminder>`, `<ide_opened_file>`, etc.) outside code blocks.
  - Custom Liquid Glass `AetherMarkdownView` rendering headings, bold/italic, inline code, syntax-styled fenced code blocks with Copy button, lists, blockquotes, tables, and links.
- [x] **Alive Chat UX (Optimistic Send + Live "Thinking / Working" Indicator):**
  - True optimistic user message append + instant auto-scroll on send.
  - Distinct initial loading vs. empty transcript states (never stuck on "Waiting for agent transcript…").
  - Live contextual activity indicator (`Thinking…`, `Working on <tool>…`, `Streaming response…`) while agent is running.

---

## Milestone 1.5 — Bugfixes, Notification Icon, Projects Grid & Interactive Git Chat *(Shipped)*
- [x] **Fix Live Agent Active Counts on Home:** Count only `running` / `needs_approval` sessions as active (stop counting 24h-old idle sessions as "21 Gemini active").
- [x] **Fix Scroll Freeze / Crash on Long Transcripts (e.g. "Google AI Dslop"):** Switch Chat from eager `ListView(children: ...)` to lazy `ListView.builder` + `SelectionArea` + bounded `Table` widths in `AetherMarkdownView`.
- [x] **Fix Android Notification Small Icon:** Switch `NotificationService` from `@mipmap/ic_launcher` to monochrome vector `@drawable/ic_launcher_monochrome`.
- [x] **Fix Full-Screen Splash Overlay:** Ensure `AetherSplashOverlay` covers 100% edge-to-edge physical screen (including status/nav bar area) cleanly above app content.
- [x] **Redesigned `Projects` Section + Real `gitBranch`:** 2-column Liquid Glass project card grid on Home showing live git branch (`git rev-parse --abbrev-ref HEAD`), diff stats, and active agent icons.
- [x] **Interactive Git-Aware Chat + Collapsed Tool Runs + `↓ Latest` Pill:** Git/MR/commit cards & icons, colored inline diff previews, grouped consecutive tool calls, interactive quick-action chips, and floating `↓ Latest` scroll-to-bottom pill.

---

## Milestone 1.6 — Pinned Projects, Context-Aware `+`, Clickable Ticket/PR Links & Notification Icon Fix *(Shipped)*
- [x] **Fix Android Notification Small Icon (`ic_stat_aether`):** Dedicated `24dp` monochrome vector `drawable/ic_stat_aether.xml` passed as bare resource name `'ic_stat_aether'` in `AndroidInitializationSettings` and `AndroidNotificationDetails` (and verify `AndroidManifest.xml` default notification icon meta-data).
- [x] **Pin Projects on Home:** Persist pinned projects (`machineId|cwd`) in `HostStorage`; pinned projects always stay pinned at the front of the Home **Projects** grid with a pin badge and 1-tap toggle (long-press card or pin button inside project-filtered `Sessions`), plus quick-start `+` directly in that project.
- [x] **Context-Aware `+` Floating Orb:** When inside a project-filtered `Sessions` view (or `Changes` for a project), tapping `+` presents a clean 2-option Liquid Glass sheet: **New in `<project>`** vs. **Choose another folder…**; opening a new session from a project always opens inside that project.
- [x] **Clickable Links + Semantic Ticket / PR / MR Icons:** Native Android `Intent.ACTION_VIEW` URL opener via `MethodChannel` (`dev.aether.aether/links`); make both `[label](url)` and bare `https://...` URLs clickable in `AetherMarkdownView`, with semantic **Atlassian / Jira / Linear ticket** icons, **PR / MR** icons, **Commit** icons, and external link styling.
- [x] **Separated `Pinned` vs `Projects` Grid + Glacial Glass Gradient:** Distinct `Pinned` (glacial-blue Liquid Glass gradient) and `Projects` sections on Home, synced into `docs/design_v2.html`, `DESIGN.md`, and `AGENTS.md` (`version: 1.0.1+2` cache-bust).

---

## Milestone 1.7 — Glacial Monolith Logo, Agent Access Modes, Chat Approval Auto-Scroll & Compact QR *(Shipped)*
- [x] **Glacial Monolith App & Notification Icons (`1.0.2+3`):** Replaced launcher/notification assets with the Glacial Monolith design (`ic_launcher_foreground` + `ic_stat_aether` 5-density PNGs across `mdpi..xxxhdpi`, `ic_launcher_monochrome.xml`, `mipmap/ic_launcher` + `mipmap/ic_launcher_round`, and `res/raw/keep.xml` R8 shrinker protection), synced with `AetherSplashOverlay`.
- [x] **Agent Access Modes (`Auto-Edit`, `Full Auto`, `Ask All`):** Added `AccessMode` wire serialization and persisted default access mode, an Access Mode picker in `NewSessionSheet` (for AI agents, hidden for `Shell`/`pty`), and live per-session Access Mode switching in `SessionChatScreen` and the bridge adapters.
- [x] **Chat Approval Auto-Scroll & Floating Pill:** `SessionChatScreen` now auto-scrolls smoothly (with settled layout follow-up) when a new approval request arrives, and surfaces a floating `Approval needed` jump pill when scrolled up.
- [x] **Compact Pairing QR (`aether://p?...`):** Bridge `aether-bridge pair` encodes a compact `aether://p` URI with trimmed terminal quiet-zone framing (`encodeCompactPairingUri`), parsed directly by `PairedHost.fromQrPayload` and `PairHostScreen`.

---

## Milestone 2 — Bridge Performance & Zero-Idle Architecture
- [ ] **Lazy-load historical Claude JSONL messages:** Index lightweight metadata (title, cwd, updatedAt, status) at bridge boot and parse full JSONL transcripts on-demand when a session is opened (target: sub-second startup, ~40 MB idle RAM instead of ~880 MB).
- [ ] **On-demand `codex app-server`:** Lazy-spawn `codex app-server` only when requested by the phone and shut it down automatically after an idle timeout (zero idle child processes).

---

## Milestone 3 — Multi-Laptop Onboarding & Further Live Feedback
- [x] **One-command Linux laptop setup script (`./install.sh`):** Fast onboarding for Laptop #2 (build bridge, install hooks, register `systemd --user` service, print pairing QR, plus `--apk`, `--all`, `--qr`, `--no-hooks`, `--no-service`).
- [x] **Per-Laptop Pause / Resume Toggle & Zero-Phone Hook Pass-Through (`v1.0.7+8`):** 1-tap `Pause` / `Resume` toggle per paired laptop in `ConnectedMachinesDrawer` (persisted via `PairedHost.paused` without unpairing or re-scanning QR, suppressing LAN/Tailscale reconnects & approval notifications, plus Home `· Paused` indicator), combined with bridge 0ms hook pass-through when 0 phones are connected.
- [ ] *(Additional live-testing feedback items to be appended here as we test Chat, Approvals, Changes, New Session, Voice, and Notifications.)*
