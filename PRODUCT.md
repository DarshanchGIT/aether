# PRODUCT.md — Aether

## Product Truth
**Aether** is a personal, zero-cloud Android mobile remote-control app for steering local AI coding agents across multiple Linux laptops from a single phone.

## Target User
A single developer running multiple AI coding agents simultaneously across two or more Linux workstations (both on the same home/office Wi-Fi and remotely via Tailscale Mesh):
- **Claude Code** (primary: VS Code extension sessions + CLI)
- **Antigravity (`agy`)**
- **OpenAI Codex** (CLI + VS Code extension backend)
- **Any CLI agent or shell** (via persistent `tmux` / PTY fallback)

## Core Non-Negotiables
1. **Zero central hosted backend:** The Android phone is the fleet hub and connects directly peer-to-peer to a tiny local Node.js bridge service (`systemd --user`) on each Linux laptop.
2. **Dual-network auto-switching:** Zero-config LAN discovery via mDNS (`_aether._tcp`) on same Wi-Fi, seamless automatic failover to each laptop's private Tailscale WireGuard IP off-network.
3. **Works with existing Claude Code VS Code sessions:** Live JSONL transcript streaming, remote `PermissionRequest` Allow/Decline cards, `Stop`-hook in-panel prompt queueing, and `--resume stream-json` idle takeover.
4. **v1 Core Flows:**
   - QR pairing per laptop (stored in Android Keystore)
   - Multi-laptop Fleet triage (Approvals → Running → Idle) with instant notifications
   - Live Session chat + Allow/Decline approvals + voice-to-prompt dictation + raw terminal toggle
   - Per-session Changed Files & Git Diff viewer
   - Launch new sessions on any paired laptop in any project directory (`Claude`, `Antigravity`, `Codex`, `Shell`)

## Brand & Craft Commitments
- Visual direction: **Antigravity × Apple Liquid Glass** (approved in `design_v2.html`).
- Typography: **Google Sans** (UI) + **Google Sans Code** (commands & diffs), bundled offline as SIL OFL `.ttf` assets.
- Restraint & progressive disclosure: Calm, uncluttered surfaces; no emoji icons; no zero-offset neon glows; full unwrapped command text on approval cards for safety.
