# Aether

**Zero-cloud, peer-to-peer Android remote control for local AI coding agents across your Linux laptops.**

Aether turns your Android phone into a direct control hub for **Claude Code**, **Gemini (Antigravity / `agy`)**, **OpenAI Codex**, and **Shell** sessions running on one or more Linux laptops — with no central server, no hosted backend, and no cloud relay.

- **Peer-to-peer over LAN & Tailscale:** Auto-discovers laptops on the same Wi-Fi via mDNS (`_aether._tcp`) and seamlessly switches to each laptop's private Tailscale WireGuard IP when you leave home.
- **Live Approvals & Access Modes:** Receive high-priority Android notifications with per-agent icons when an agent wants to run a command or edit files, inspect full untruncated commands, approve/deny, or switch between `Auto-Edit`, `Full Auto`, and `Ask All` mid-session.
- **Multi-Laptop Fleet Hub:** Pair as many Linux machines as you own and steer sessions, inspect git diffs, and launch new agent sessions in any repo from one phone.

---

## Screenshots

<table>
  <tr>
    <td align="center" width="33%">
      <img src="docs/screenshots/home.png" alt="Aether Home — Fleet Hub & Approvals" width="260" /><br />
      <sub><b>Fleet Home &amp; Approvals</b></sub>
    </td>
    <td align="center" width="33%">
      <img src="docs/screenshots/chat.png" alt="Aether Live Chat & Access Modes" width="260" /><br />
      <sub><b>Live Chat &amp; Access Modes</b></sub>
    </td>
    <td align="center" width="33%">
      <img src="docs/screenshots/changes.png" alt="Aether Git Diff Viewer" width="260" /><br />
      <sub><b>Git Diff Viewer</b></sub>
    </td>
  </tr>
</table>

---

## Prerequisites

**On each Linux laptop:**
- **Node.js 22+** (`node -v`)
- **pnpm** (optional — `install.sh` prefers `pnpm` and falls back to `npm`)
- **Tailscale** (optional — for remote access outside your home/office Wi-Fi)
- Any supported coding agent CLI you use (`claude`, `agy`, `codex`, or a standard shell)

**On Android / for building the APK:**
- **Android phone**
- **Flutter SDK + Android SDK** *(only required if building the Android APK from source)*

---

## Quick Start (1 Command)

Clone the repo on your Linux laptop and run the installer:

```bash
git clone https://github.com/DarshanchGIT/aether.git
cd aether
./install.sh
```

`./install.sh` checks Node.js 22+, installs and builds `bridge/`, configures Claude Code hooks (if `claude` or `~/.claude` is detected), installs and starts the `systemd --user` service (`aether-bridge.service`), and prints your pairing QR code.

Optional installer flags:
- `./install.sh --no-hooks` — skip installing Claude Code hooks
- `./install.sh --no-service` — skip `systemd --user` service setup (for non-systemd distros/containers)
- `./install.sh --help` — print all options

---

## Install the Android App

### Option A — Download Prebuilt APK (Recommended, no Flutter needed)

1. On your Android phone, open the [latest GitHub Release](https://github.com/DarshanchGIT/aether/releases/latest).
2. Download **`aether-v1.0.7.apk`** and tap it to install (enable "Install unknown apps" if prompted).

### Option B — Build the Android APK from Source (1 Command)

If you have Flutter and the Android SDK installed:

```bash
npm run apk
# or set up the bridge AND build the APK together:
./install.sh --all
```

Build output:
```text
app/build/app/outputs/flutter-apk/app-release.apk
```

To install directly onto a USB-connected Android phone with ADB debugging enabled:

```bash
npm run apk:install
```

---

## Pair Your Phone

Print the terminal QR code at any time:

```bash
npm run qr
```

Open **Aether** on your Android phone, tap **Pair Laptop**, and scan the QR code.

---

## Useful Commands

| Command | Description |
| --- | --- |
| `npm run qr` | Print the compact pairing QR code and LAN/Tailscale URLs |
| `npm run start` | Run the bridge in the foreground (`node bridge/dist/cli.js start`) |
| `npm run service:status` | Check `aether-bridge.service` status |
| `npm run service:restart` | Rebuild the bridge and restart the user service |
| `npm run service:logs` | Follow live `aether-bridge.service` logs via `journalctl` |
| `npm run notif` | Send a test approval notification to connected phones |
| `npm run apk` | Build the release Android APK (`app-release.apk`) |
| `npm run apk:install` | Install the release APK over USB ADB |

---

## Multi-Laptop Setup

To add another Linux laptop to your fleet:

1. Clone this repository on Laptop #2 and run `./install.sh`.
2. In the Aether Android app, open the **Laptops** drawer → **Pair Laptop**, and scan Laptop #2's QR code.

Both laptops appear in one unified Fleet Hub, grouped by machine and project.

---

## Security & Privacy

- **Zero cloud, zero telemetry:** There is no hosted backend or relay server. Your phone talks directly to `aether-bridge` on port `7777` (configurable).
- **Bearer token authentication:** Each laptop generates a unique 256-bit random auth token stored locally in `~/.config/aether/config.json` and shared only via the pairing QR code / Android secure storage.
- **Private networks only:** Traffic stays on your local Wi-Fi (LAN) or your encrypted private Tailscale WireGuard tailnet.
