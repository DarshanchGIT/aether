# Universal AI Agent Remote Control — Research & Architecture Report

> [!NOTE]
> Every agent capability and local tool finding below was verified directly against the installed binaries/extensions on this machine (`dev-laptop`) and primary documentation/specs.

---

## 1. Local Environment Audit (What You Already Have Ready)

Your current workstation already has almost the entire toolchain pre-installed:

| Category | Verified on This Machine |
|---|---|
| **AI Agents (CLI)** | `claude` (`~/.local/bin/claude`), `agy` (`~/.local/bin/agy`), `codex` (`~/.local/bin/codex`) |
| **IDEs & Extensions** | VS Code (`code`) with `anthropic.claude-code-2.1.345` & `openai.chatgpt-26.1209.21055`, plus Cursor (`cursor`) |
| **Mobile / APK Build** | **Flutter SDK** (`~/flutter`), **Android SDK** (`android-35`, `android-36`), `adb`, Java |
| **Backend / Daemon** | Node.js `v22.22.0`, `pnpm`, Python 3, `tmux`, `screen`, Docker |
| **Networking** | `avahi-daemon` (LAN mDNS discovery), **`tailscale`** (installed, currently stopped), `ssh` |

---

## 2. Prior Art — What Already Exists (and Where It Falls Short)

| Project | What It Does Well | Why It Doesn't Fully Fit Your Case Alone |
|---|---|---|
| **[`giuliastro/harness-remote`](https://github.com/giuliastro/harness-remote)** & **[`slopus/happy`](https://github.com/slopus/happy) / [`happier-dev/happier`](https://github.com/happier-dev/happier)** | Gold-standard architecture: local daemon + E2EE relay + mobile control room for Claude Code, Codex, OpenCode; tracks *Working / Needs Attention* states. | Assumes you launch agents *through* its CLI wrapper; does **not** natively hook into active Claude Code VS Code extension sessions or `agy`. |
| **[`siteboon/claudecodeui`](https://github.com/siteboon/claudecodeui)** (CloudCLI) & **[`QuivrHQ/247`](https://github.com/QuivrHQ/247)** | Clean mobile-responsive web UI for Claude Code / Codex sessions, git diffs, and tmux persistence. | Web-first (not native multi-laptop APK), no VS Code Claude extension steering, no `agy`. |
| **[`amantus-ai/vibetunnel`](https://github.com/amantus-ai/vibetunnel)** | Lightweight `vt` terminal-to-browser proxy — works with *any* CLI tool. | Raw terminal stream only (no structured permission cards, chat UI, or VS Code session discovery). |
| **[`Eslamasabry/opencode-mobile-next`](https://github.com/Eslamasabry/opencode-mobile-next)** | Native Android app with tool approval push notifications for OpenCode / Claude / Codex. | Doesn't cover Antigravity (`agy`) or VS Code Claude extension sessions. |
| **[Agent Client Protocol (ACP)](https://agentclientprotocol.com/)** | Open JSON-RPC 2.0 standard ("LSP for AI coding agents") backed by Zed & JetBrains. Official adapters exist for Claude (`@zed-industries/claude-code-acp`), Codex (`agentclientprotocol/codex-acp`), and **natively built into `agy acp`**. | Covers structured agent driving brilliantly, but still needs a daemon, multi-laptop routing, VS Code hook bridge, and PTY fallback for non-ACP agents. |

### Key Takeaway
No single existing tool handles **all four** of your requirements at once:
1. **Claude Code VS Code extension** (not just CLI)
2. **Antigravity (`agy`) + Codex + any future agent**
3. **Multiple laptops** controlled from **one phone app**
4. **Zero-config same-Wi-Fi** + **seamless cross-network** access

However, we can stand on the shoulders of **ACP**, **Claude Code's native hooks/JSONL**, **Codex's native `app-server`**, and **`tmux`/PTY** instead of reinventing agent runtimes from scratch.

---

## 3. Deep Dive: How to Control Every Agent (Verified Mechanisms)

```mermaid
flowchart TB
    Phone["Mobile App (Flutter APK) — Fleet View · Chat · Approvals · Diffs · Terminal"]

    subgraph Transport["Transport Layer (Auto-Switching)"]
        LAN["Same Wi-Fi (mDNS + Direct WSS)"]
        Remote["Cross-Network (Tailscale Mesh / Optional E2EE Relay)"]
    end

    Phone <--> LAN
    Phone <--> Remote

    subgraph Laptop1["Laptop 1 Daemon (Node.js / TS)"]
        Hub1["Unified Session Hub & Auth"]
        A1["Claude Adapter (VS Code Hooks + JSONL + stream-json)"]
        A2["Antigravity Adapter (agy acp + conversations)"]
        A3["Codex Adapter (codex app-server JSON-RPC)"]
        A4["Universal PTY Adapter (tmux / node-pty for ANY CLI)"]
        Hub1 --> A1 & A2 & A3 & A4
    end

    subgraph Laptop2["Laptop 2 Daemon (Node.js / TS)"]
        Hub2["Unified Session Hub & Auth"]
    end

    LAN <--> Hub1
    LAN <--> Hub2
    Remote <--> Hub1
    Remote <--> Hub2
```

### A. Claude Code — VS Code Extension + CLI (Your #1 Priority)

We inspected `anthropic.claude-code-2.1.345` and `claude` CLI directly. Here is the exact, honest engineering picture:

1. **Shared State Between VS Code Extension & CLI**
   - Both write append-only structured transcripts to `~/.claude/projects/<project-key>/<session-id>.jsonl` and both obey global hooks in `~/.claude/settings.json`.
   - **Live Session Monitoring**: Watching `~/.claude/projects/**/*.jsonl` gives instant real-time streaming of every assistant message, thinking block, tool call, and status — whether started in VS Code or terminal.

2. **Live Remote Tool Approvals (Works Inside an Open VS Code Session!)**
   - Claude Code's **`PermissionRequest`** hook fires *before* showing an approval dialog — in **both** the VS Code extension and CLI.
   - Our hook script posts the pending tool call (`tool_name`, `tool_input`, `session_id`, `cwd`) to our local daemon, which pushes an **Allow / Deny** card to your phone.
   - If you tap Allow/Deny on your phone, the hook returns:
     ```json
     {"hookSpecificOutput": {"hookEventName": "PermissionRequest", "decision": {"behavior": "allow"}}}
     ```
   - If you don't answer (or prefer answering at your desk), the hook exits cleanly with no output and falls back to the normal VS Code prompt!

3. **Driving / Sending Prompts to a VS Code Claude Session (2 Complementary Modes)**
   - **Honest Platform Constraint**: Anthropic's VS Code extension does *not* expose a public `sendMessage(sessionId, prompt)` command in VS Code's extension API, and it caches history in memory rather than live-reloading externally appended JSONL lines.
   - **Mode 1 — Live In-Panel Continuation (Active Turn via `Stop` Hook)**:
     - When Claude is actively working in VS Code, you can queue a follow-up prompt from your phone. When Claude reaches the end of its turn, our **`Stop`** hook checks the daemon's queue and returns:
       ```json
       {"decision": "block", "reason": "<your follow-up prompt from phone>"}
       ```
     - Claude stays inside the **exact same VS Code panel** and immediately executes your follow-up! (With `stop_hook_active` guard so it never loops.)
   - **Mode 2 — Seamless Takeover / Resume (Idle Session)**:
     - If the VS Code session is already idle, tapping "Send" on your phone resumes the exact same session ID via:
       `claude --resume <session-id> --print --input-format stream-json --output-format stream-json --include-partial-messages`
       (or via `@zed-industries/claude-code-acp`).
     - It runs in the exact same project directory with the same full context, skills, and MCP servers.
     - When you walk back to your desk, you reload/reopen that session in VS Code (or click **"Focus in VS Code"** using a tiny optional companion VS Code extension that invokes `claude-vscode.sessionList.resume`).

> [!IMPORTANT]
> Combining **JSONL tailing + `PermissionRequest`/`Notification`/`Stop` hooks + `--resume stream-json` takeover** gives you 100% coverage of VS Code Claude sessions: live view, live remote approvals, live in-panel follow-ups, AND full idle-session takeover — without relying on Anthropic's cloud remote control!

---

### B. Antigravity (`agy`)
- **Built-in ACP Server**: Verified directly — `agy acp --stdio` is already shipped in your installed `agy` binary!
  - Speaks standard JSON-RPC 2.0 ACP: structured streaming tokens, thoughts, tool calls, permission requests, and workspace awareness.
- **Session Discovery**: `agy conversations list` discovers existing saved sessions; when running inside an active Antigravity language server host, `ConversationService` HTTP+JSON also exposes conversation metadata and run state.
- **Fallback**: Can also attach/spawn inside `tmux` if you prefer driving an existing interactive TUI session.

---

### C. OpenAI Codex (CLI & VS Code Extension)
- **Built-in App Server**: Verified directly — `codex app-server` is already shipped in your installed `codex` binary (the exact JSON-RPC 2.0 backend that powers the Codex VS Code extension!).
  - Supports `thread/list`, `thread/start`, `thread/resume`, `turn/start`, streaming items/diffs, and bidirectional approval requests — plus `codex app-server generate-ts` can auto-generate exact TypeScript protocol bindings!
- Alternatively works through `agentclientprotocol/codex-acp` for a unified ACP path.

---

### D. Universal Fallback — "Any Agent / Any Harness"
- Any CLI agent (Cursor CLI, Gemini CLI, OpenCode, Aider, custom scripts, or plain shell) can run inside a daemon-managed **`tmux` / `node-pty`** session.
- The phone app renders a real terminal view (`xterm`) with mobile quick-action keys (`Approve / y`, `Deny / n`, `Esc`, `Ctrl+C`, `Tab`, voice dictation) AND idle/attention detection (alerts you when output pauses or a prompt pattern appears).

---

## 4. Multi-Laptop & Dual-Network Architecture

You mentioned two key scenarios:
1. **Same Wi-Fi** (primary, multiple laptops working simultaneously on your desk)
2. **Different Networks** (away from home on cellular / another Wi-Fi)

| Approach | Same Wi-Fi | Across Networks | Complexity | Security / Privacy |
|---|---|---|---|---|
| **1. Direct LAN (mDNS) + Tailscale Mesh** *(Recommended)* | Auto-discovered via mDNS (`_agentpilot._tcp`), sub-5ms local WebSocket | Automatic failover to laptop's Tailscale IP (`100.x.y.z`) via encrypted WireGuard | **Very Low** (Tailscale is already installed on your machine; free personal tier supports up to 100 devices) | **Best** — zero public ports, zero cloud relay, 100% private P2P WireGuard |
| **2. Direct LAN + Self-Hosted E2EE Relay** | Direct LAN WebSocket | Connects via a tiny WebSocket relay (VPS or Cloudflare Workers) with NaCl/X25519 E2EE | Medium (requires hosting a tiny relay service) | High (zero-knowledge E2EE) |
| **3. Direct LAN + Cloudflare Tunnel** | Direct LAN WebSocket | Outbound `cloudflared` tunnel per laptop + bearer token / CF Access | Low-Medium | Good (TLS via Cloudflare edge) |

**Recommended Connection Strategy**:
- Every laptop runs the same lightweight daemon and exposes a **pairing QR code** containing `{ machineId, name, lanUrl, tailscaleUrl, authToken }`.
- Your phone stores a **Fleet List** (e.g., `dev-laptop`, `work-laptop`) and automatically picks the fastest reachable endpoint: **LAN first → Tailscale fallback** (with a pluggable transport interface so an E2EE relay can be added later if ever wanted).

---

## 5. Tech Stack Options (Mobile App + Laptop Daemon)

### Laptop Daemon (runs on Linux / macOS / Windows WSL)
- **Recommended: TypeScript + Node.js 22**
  - Fastify or Hono (HTTP + WebSocket server), `chokidar` (JSONL watchers), `node-pty` (universal terminal sessions), `bonjour-service` (mDNS broadcast).
  - Speaks JSON-RPC natively to `agy acp`, `codex app-server`, and `claude --input-format stream-json`.
  - Same language if we add an optional lightweight **VS Code Companion Extension** (for one-tap "Focus/Reload in VS Code" + workspace/open-file awareness).

### Mobile Application (Android APK)
| Stack | Pros | Cons |
|---|---|---|
| **Option A: Flutter (Recommended)** | **Already installed on this machine** (with Android SDK 35 & 36 + `adb`!); compiles a real native Android APK locally; rock-solid mDNS (`bonsoir`), native foreground/push notifications, smooth `xterm` terminal widget, easy QR scanner & voice input. | Separate language (Dart) from the TS daemon (cleanly mitigated via a shared JSON/OpenAPI/WS schema). |
| **Option B: React + Vite (PWA) wrapped with Capacitor APK** | Shared TypeScript types with daemon; works instantly in any mobile/desktop browser *and* builds an Android APK; richest ecosystem for markdown/code-diff rendering (`shiki`, `xterm.js`). | Slightly less native feel for background notifications and mDNS discovery (needs Capacitor plugins). |
| **Option C: React Native (Expo)** | Shared TypeScript, native components. | Extra native build tooling setup vs Flutter which is already ready on your machine. |

---

## 6. Proposed MVP Scope vs. Phase 2

- **Phase 1 (Rock-Solid Core — Multi-Laptop + Your 3 Agents + Universal PTY)**
  1. **Host Daemon (Node/TS)**: Multi-laptop pairing via QR code, mDNS LAN discovery + Tailscale support, token auth.
  2. **Claude Adapter (VS Code + CLI)**: Live JSONL viewer, `PermissionRequest` remote Allow/Deny cards, `Stop`-hook in-panel continuation, and `--resume` idle session takeover.
  3. **Antigravity (`agy acp`) + Codex (`codex app-server`) Adapters**: Start, resume, stream, and approve tool calls natively.
  4. **Universal Terminal Adapter (`tmux` / PTY)**: Spawn or attach to *any* CLI agent on either laptop.
  5. **Mobile App (APK)**: Fleet dashboard (all laptops & sessions grouped by *Needs Approval*, *Running*, *Idle*), unified Chat + Diff + Tool-Approval view, raw Terminal tab, and instant attention notifications.

- **Phase 2 (Power Features)**
  - Optional tiny VS Code Companion Extension (auto-reload/focus session in VS Code, view open editor diagnostics, accept/reject inline diffs).
  - Voice-to-prompt dictation from phone.
  - Cross-agent handoff (send context summary from Claude → Codex or AGY).
  - Optional self-hosted E2EE relay (if you ever want remote access without Tailscale).
