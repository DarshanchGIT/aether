# AGENTS.md — Aether Project Context & Engineering Rules

Read this file first when resuming work on **Aether** in any new session.

---

## 1. What Aether Is
**Aether** is Darshan's personal, **zero-cloud, zero-hosting** Android mobile remote-control app for steering local AI coding agents across **multiple Linux laptops** from one phone:
- **Claude Code** (primary: VS Code extension sessions + CLI)
- **Antigravity (`agy`)**
- **OpenAI Codex** (CLI + VS Code extension backend)
- **Any CLI agent or shell** (via persistent PTY/shell fallback)

### Core Architectural Principle
- **No central hosted backend, ever.** The Android phone (`app/`) is the Fleet Hub and connects directly peer-to-peer to a lightweight local Node.js bridge (`bridge/`, running as a `systemd --user` service on port `7777`) on each Linux laptop.
- **Dual-network auto-switching:** Zero-config LAN discovery via mDNS (`_aether._tcp`) on the same Wi-Fi, with automatic failover to each laptop's private **Tailscale** WireGuard IP when away from home.
- **On-demand agent processes:** Only the lightweight `aether-bridge` service runs continuously on boot; agent processes (`claude`, `agy acp`, `pty`, and next-iteration `codex app-server`) should run on-demand only.

---

## 2. Mandatory Working Rules (User Preferences)
1. **Model Orchestration (Preserve Main Model Usage):**
   - The main conversational agent (e.g. **Gemini 4 Neon**) acts as **Lead Architect & Reviewer** — owning use-case alignment, architecture, wire protocol contracts, design sign-off, code review, and tricky debugging.
   - Delegate heavy implementation, scaffolding, and routine coding slices to **lighter subagents (`Model: "flash"` or `"flash_lite"`)** with tight specs referencing `PRODUCT.md`, `DESIGN.md`, and `PROTOCOL.md`.
2. **Strict Phone & ADB Privacy:**
   - **NEVER** take a screenshot (`adb screencap`) or inspect the user's phone without explicit user permission in that turn.
   - Stay strictly inside the Aether app (`dev.aether.aether`) — never touch Android Settings, never switch to or view any other app.
3. **Design Craft (Non-Negotiable — Zero AI Slop):**
   - Visual identity is locked to **Antigravity × Apple Liquid Glass** (see [DESIGN.md](DESIGN.md) and approved HTML reference [docs/design_v2.html](docs/design_v2.html)).
   - Always activate and follow the `impeccable` skill (`SKILL.md` + `craft-floor.md`) before UI edits.
   - **Typography:** Bundled SIL-OFL **Google Sans** (`GoogleSans`) for UI and **Google Sans Code** (`GoogleSansCode`) for commands/diffs (`app/assets/fonts/`).
   - **Signature Buttons:** Full-pill (`9999px`) primary buttons with animated `1.25px` conic specular rim sheen (`SpecularPillButton` / `SpecularOrbButton`), quiet translucent glass secondary pills (`QuietGlassPill`), frosted `LiquidGlassSurface` cards (`24–26px` radius), floating bottom glass dock + detached `+` orb.
   - **Hard bans:** Zero `dark-glow` neon halos, zero emoji icons (Lucide hairline icons only), zero curved `border-bottom` on rounded rows (use inset 1px hairline dividers), and **never truncate** commands inside Approval Cards.

---

## 3. Repository Layout
```text
aether/
├── AGENTS.md                         # This context & rules handoff
├── README.md                         # Open-source quick-start, APK build & pairing guide
├── PRODUCT.md                        # Product truth, audience, non-negotiables
├── DESIGN.md                         # Locked Antigravity × Apple Liquid Glass tokens & screen specs
├── PROTOCOL.md                       # Canonical REST + WebSocket v1 wire contract
├── ROADMAP.md                        # Post-v1 shipped milestones & remaining backlog
├── .gitignore                        # Root ignore rules (Node, Flutter/Android, keystores, .env)
├── install.sh                        # Portable 1-command Linux setup, APK build & QR installer
├── package.json                      # Root ergonomic scripts (setup, qr, notif, service:*, apk, apk:install)
├── docs/
│   ├── research_and_architecture.md  # Primary-source agent & prior-art research
│   └── design_v2.html                # Approved, Impeccable-verified interactive design prototype
├── bridge/                           # Node.js 22 / TypeScript Linux Host Bridge
│   ├── src/
│   │   ├── cli.ts                    # CLI: start, pair (compact aether://p URI), install-hooks, install-service, test-notif
│   │   ├── config.ts                 # ~/.config/aether/config.json, LAN IPv4, Tailscale IPv4 & compact QR encoder
│   │   ├── server.ts                 # Fastify HTTP (paginated /api/sessions, /api/sessions/:id/mode, /api/debug/test-notification) + /ws
│   │   ├── hooks.ts                  # Generates ~/.config/aether/hooks/{permission,stop}.mjs & systemd unit
│   │   ├── sanitize.ts               # Strips XML/HTML harness tags outside code blocks
│   │   ├── mdns.ts                   # _aether._tcp bonjour-service broadcaster
│   │   ├── gitDiff.ts                # Staged/unstaged/untracked diff + live git branch enrichment
│   │   ├── directories.ts            # Safe remote folder browser with .git detection
│   │   └── adapters/
│   │       ├── claude.ts             # ~/.claude/projects/**/*.jsonl watcher, hooks, --permission-mode runner
│   │       ├── agy.ts                # agy conversations list, lazy transcript.jsonl loader + agy acp --stdio (--dangerously-skip-permissions)
│   │       ├── codex.ts              # codex app-server JSON-RPC 2.0 (approvalPolicy / sandbox)
│   │       └── pty.ts                # @lydell/node-pty (with script fallback) universal terminal
│   └── test/                         # Vitest suite (REST/WS, pagination, access modes, sanitize, agy, gitDiff, config)
└── app/                              # Flutter Android APK (dev.aether.aether, v1.0.7+8)
    ├── android/app/src/main/res/
    │   ├── drawable*/                # Glacial Monolith ic_stat_aether, ic_launcher_monochrome, ic_notif_agent_{claude,agy,codex,pty}.png
    │   ├── mipmap*/                  # Glacial Monolith adaptive/round/legacy launcher icons
    │   └── raw/keep.xml              # R8 resource shrinker keep rules for notification drawables
    ├── assets/
    │   ├── brand/aether_logo.png     # Concept 1 Glacial Monolith squircle
    │   ├── icons/{claude,gemini,codex}.png
    │   └── fonts/                    # GoogleSans-Variable.ttf, GoogleSansCode-Variable.ttf (SIL OFL)
    ├── lib/
    │   ├── theme/aether_theme.dart   # Dark (default) & Light palettes + GoogleSans typography
    │   ├── models/models.dart        # Immutable PROTOCOL.md Dart models (AccessMode, AgentKind.agy -> 'Gemini')
    │   ├── services/                 # host_storage (+ pinned projects + default access mode), host_connection, fleet_controller, voice_service, notification_service, link_launcher, sample_fleet
    │   ├── widgets/                  # aether_splash_overlay, agent_brand_icon, aether_markdown_view, fleet_widgets, specular_pill_button, liquid_glass_surface, floating_dock, approval_card, status_dot
    │   └── screens/                  # home_shell (PopScope + nav history), home_screen, sessions_screen, session_chat_screen, changes_screen, new_session_sheet, pair_host_screen
    └── test/                         # Flutter unit & widget tests
```

---

## 4. Build, Test & Service Commands

### Portable One-Command Setup (Recommended)
```bash
./install.sh              # Setup bridge, Claude hooks (if present), systemd service & print QR
./install.sh --all        # Full bridge setup + Android release APK build + print QR
./install.sh --apk        # Build Android release APK only
./install.sh --qr         # Print compact pairing QR code
```

### Root Ergonomic Scripts (`package.json`)
```bash
npm run qr                # Print compact pairing QR code
npm run start             # Run bridge in foreground
npm run notif             # Send test approval notification (POST /api/debug/test-notification)
npm run service:status    # Check systemd --user service status
npm run service:restart   # Rebuild & restart aether-bridge.service
npm run service:logs      # Follow journalctl --user logs
npm run apk               # Build app/build/app/outputs/flutter-apk/app-release.apk
npm run apk:install       # Install release APK over USB ADB
```

### Linux Host Bridge (`bridge/`)
```bash
cd bridge
pnpm install
pnpm typecheck            # tsc --noEmit
pnpm build                # tsc -> dist/
pnpm test                 # vitest run

# Install/refresh Claude Code hooks (~/.claude/settings.json, creates .bak) & systemd service
node dist/cli.js install-hooks
node dist/cli.js install-service
systemctl --user daemon-reload
systemctl --user enable --now aether-bridge.service
systemctl --user restart aether-bridge.service
systemctl --user status aether-bridge.service

# Display terminal QR code for pairing
node dist/cli.js pair
```

### Flutter Android App (`app/`)
```bash
cd app
flutter pub get
flutter analyze
flutter test
flutter build apk --release
# Output APK: app/build/app/outputs/flutter-apk/app-release.apk
```

---

## 5. Toolchain & Platform Gotchas Already Solved
1. **Android SDK 36 vs 37:** This machine has `android-35`, `android-36`, `build-tools 36.1.0`, `ndk 28.2.13676358`, and cached `gradle-9.8.1-bin`. Keep `gradle-wrapper.properties` on `gradle-9.8.1-bin.zip`, `compileSdk = 36`, `targetSdk = 36`, `flutter_local_notifications: ^19.5.0`, and `bonsoir: ^7.1.5` (v23 of `flutter_local_notifications` forces `androidx.core:1.19.0` / SDK 37 which conflicts with AGP 9.1.0).
2. **Systemd minimal `PATH`:** `aether-bridge.service` sets `Environment=PATH=...` including `~/.local/bin` (where `claude`, `agy`, `codex` live) and the active Node bin dir, and `cli.ts` reinforces `PATH` at startup. Claude hooks in `~/.claude/settings.json` invoke the absolute Node binary (`process.execPath`), never bare `node`.
3. **Claude new vs. resume sessions:** `ClaudeAdapter` tracks `hasPersistedSession` / `.jsonl` existence so newly created phone sessions run `claude --session-id <uuid>` on turn 1 and switch to `--resume <uuid>` once persisted on disk.

---

## 6. Shipped Features (through `v1.0.7+8`) & Current Status
- **Shipped through `v1.0.7+8`:**
  1. **Concept 1 (Glacial Monolith `A`) Logo & Icons:** Adaptive, round, and legacy launcher icons (`mipmap-*`), `AetherSplashOverlay`, `ic_stat_aether` 5-density monochrome notification PNGs, and `res/raw/keep.xml` R8 protection.
  2. **Per-Agent Floating Notification Icons:** Transparent floating `largeIcon`s (`ic_notif_agent_{claude,agy,codex,pty}.png`) delivered on the `aether_approvals_v2` Android notification channel.
  3. **Agent Access Modes (`auto_edit`, `full_auto`, `ask`):** Persisted default + picker in `NewSessionSheet`, live per-session switcher in `SessionChatScreen` (`PATCH /api/sessions/:id/mode`), `Allow & switch session to Full Auto` action on `ApprovalCard`, and native CLI/RPC enforcement (`claude --permission-mode`, `agy --dangerously-skip-permissions`, `codex` `approvalPolicy`/`sandbox`).
  4. **Chat Approval Auto-Scroll:** Automatic scroll on incoming approvals plus floating `Approval needed` jump pill when scrolled up.
  5. **Android Back Navigation (`PopScope`):** `PopScope` + navigation history stack in `HomeShell` for predictable back navigation across tabs and project filters.
  6. **Compact QR & Debug Notification CLI:** Compact `aether://p?...` terminal QR framing, root `package.json` ergonomic scripts, and `POST /api/debug/test-notification` (`npm run notif`).
  7. **Open-Source / GitHub Readiness:** Portable `./install.sh` (`--apk`, `--all`, `--qr`, `--no-hooks`, `--no-service`), `README.md`, clean root `.gitignore`, and scrubbed default paths (`'~'`).
  8. **Per-Laptop Pause / Resume Toggle (`v1.0.7+8`):** 1-tap `Pause` / `Resume` pill in `ConnectedMachinesDrawer` (persisted via `PairedHost.paused` without unpairing), suppressing reconnects & approval alerts while paused, paired with a Home `N Laptops · Paused` indicator and bridge 0ms hook pass-through when 0 phones are connected.
- **Local Workstation Status (`dev-laptop`):** `aether-bridge.service` running from `bridge/dist/cli.js`, Claude hooks active, `v1.0.7+8` release APK verified on Android over Wi-Fi LAN.
- **Remaining Backlog (Milestone 2):**
  1. Make `codex app-server` **on-demand** (lazy-spawn only when phone requests Codex, auto-shutdown after idle timeout) — zero idle child processes.
  2. Lazy-load historical Claude JSONL messages on demand (index metadata only at boot) so bridge startup is sub-second and peak RAM drops from ~880 MB to ~40 MB.
