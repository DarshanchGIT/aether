#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
BRIDGE_DIR="$ROOT_DIR/bridge"
APP_DIR="$ROOT_DIR/app"
APK_REL_PATH="app/build/app/outputs/flutter-apk/app-release.apk"
APK_ABS_PATH="$ROOT_DIR/$APK_REL_PATH"

MODE="bridge"
INSTALL_HOOKS=true
INSTALL_SERVICE=true

log()  { printf '[aether] %s\n' "$*"; }
warn() { printf '[aether] warning: %s\n' "$*" >&2; }
die()  { printf '[aether] error: %s\n' "$*" >&2; exit 1; }

print_help() {
  cat <<'EOF'
Aether Setup & Build Installer

Usage:
  ./install.sh [options]

Modes:
  (default)       Check Node.js >= 22, install & build the Linux bridge,
                  configure Claude Code hooks (if present), start the
                  systemd --user service, and print the pairing QR code.
  --all           Run default bridge setup + build the Android release APK
                  + print the pairing QR code.
  --apk           Build only the Android release APK.
  --qr            Display the pairing QR code for the bridge.
  -h, --help      Show this help message and exit.

Options:
  --no-hooks      Skip installing Claude Code hooks (~/.claude/settings.json).
  --no-service    Skip installing/starting the systemd --user service.

Examples:
  ./install.sh
  ./install.sh --no-service
  ./install.sh --apk
  ./install.sh --all
  ./install.sh --qr
EOF
}

parse_args() {
  while [[ $# -gt 0 ]]; do
    case "$1" in
      --apk)
        MODE="apk"
        ;;
      --all)
        MODE="all"
        ;;
      --qr)
        MODE="qr"
        ;;
      --no-hooks)
        INSTALL_HOOKS=false
        ;;
      --no-service)
        INSTALL_SERVICE=false
        ;;
      -h|--help)
        print_help
        exit 0
        ;;
      *)
        warn "Unknown option: $1"
        print_help
        exit 1
        ;;
    esac
    shift
  done
}

check_node() {
  if ! command -v node >/dev/null 2>&1; then
    die "Node.js >= 22 is required, but 'node' was not found on PATH.
Install Node.js 22+ from https://nodejs.org/ or your distro package manager (nvm, fnm, apt, etc.) and retry."
  fi

  local node_version node_major
  node_version="$(node -v)"
  node_major="${node_version#v}"
  node_major="${node_major%%.*}"

  if [[ ! "$node_major" =~ ^[0-9]+$ ]] || (( node_major < 22 )); then
    die "Node.js >= 22 is required (found $node_version). Upgrade Node.js and retry."
  fi

  log "Using Node.js $node_version ($(command -v node))"
}

setup_bridge() {
  check_node

  if command -v pnpm >/dev/null 2>&1; then
    log "Installing bridge dependencies with pnpm..."
    (cd "$BRIDGE_DIR" && pnpm install)
    log "Building bridge..."
    (cd "$BRIDGE_DIR" && pnpm build)
  elif command -v npm >/dev/null 2>&1; then
    log "pnpm not found; installing bridge dependencies with npm..."
    (cd "$BRIDGE_DIR" && npm install)
    log "Building bridge..."
    (cd "$BRIDGE_DIR" && npm run build)
  else
    die "Neither pnpm nor npm was found. Install Node.js 22+ with npm (or pnpm) and retry."
  fi

  if [[ "$INSTALL_HOOKS" == true ]]; then
    if command -v claude >/dev/null 2>&1 || [[ -d "$HOME/.claude" ]]; then
      log "Installing Claude Code hooks..."
      node "$BRIDGE_DIR/dist/cli.js" install-hooks
    else
      log "Claude Code not detected ('claude' / ~/.claude absent); skipping hooks."
    fi
  else
    log "Skipping Claude Code hooks (--no-hooks)."
  fi

  if [[ "$INSTALL_SERVICE" == true ]]; then
    if command -v systemctl >/dev/null 2>&1 && systemctl --user show-environment >/dev/null 2>&1; then
      log "Installing and starting aether-bridge.service (systemd --user)..."
      node "$BRIDGE_DIR/dist/cli.js" install-service
      systemctl --user daemon-reload
      systemctl --user enable --now aether-bridge.service
      systemctl --user restart aether-bridge.service
      log "Service active: systemctl --user status aether-bridge.service"
    else
      warn "systemd --user session is unavailable; skipping service installation."
      log "Start the bridge manually anytime with: npm run start"
    fi
  else
    log "Skipping systemd --user service (--no-service)."
  fi
}

find_flutter() {
  if command -v flutter >/dev/null 2>&1; then
    command -v flutter
    return 0
  fi
  if [[ -x "$HOME/flutter/bin/flutter" ]]; then
    printf '%s\n' "$HOME/flutter/bin/flutter"
    return 0
  fi
  return 1
}

build_apk() {
  local flutter_bin
  if ! flutter_bin="$(find_flutter)"; then
    die "Flutter SDK not found (checked PATH and \$HOME/flutter/bin/flutter).

To build the Android APK from source:
  1. Install the Flutter SDK: https://docs.flutter.dev/get-started/install/linux
  2. Install the Android SDK (Android Studio or Android command-line tools, SDK 36 / build-tools 36.x).
  3. Ensure 'flutter' is on PATH (or at \$HOME/flutter/bin/flutter) and run:
     ./install.sh --apk"
  fi

  log "Using Flutter: $flutter_bin"
  if [[ -z "${ANDROID_HOME:-}" && -z "${ANDROID_SDK_ROOT:-}" && ! -d "$HOME/Android/Sdk" && ! -f "$APP_DIR/android/local.properties" ]]; then
    warn "Android SDK not detected via ANDROID_HOME, ANDROID_SDK_ROOT, ~/Android/Sdk, or app/android/local.properties."
    warn "If the Gradle build fails, install the Android SDK and run: flutter config --android-sdk <path>"
  fi

  log "Fetching Flutter packages..."
  (cd "$APP_DIR" && "$flutter_bin" pub get)

  log "Building Android release APK..."
  (cd "$APP_DIR" && "$flutter_bin" build apk --release)

  if [[ ! -f "$APK_ABS_PATH" ]]; then
    die "Build finished, but expected APK was not found at $APK_REL_PATH"
  fi

  log "APK built successfully:"
  log "  $APK_REL_PATH"
  log "  ($APK_ABS_PATH)"
  log "Install over USB ADB with: npm run apk:install"
}

show_qr() {
  check_node
  if [[ ! -f "$BRIDGE_DIR/dist/cli.js" ]]; then
    die "Bridge is not built yet ($BRIDGE_DIR/dist/cli.js missing). Run ./install.sh first."
  fi
  node "$BRIDGE_DIR/dist/cli.js" pair
}

main() {
  parse_args "$@"

  case "$MODE" in
    bridge)
      setup_bridge
      show_qr
      ;;
    apk)
      build_apk
      ;;
    all)
      setup_bridge
      build_apk
      show_qr
      ;;
    qr)
      show_qr
      ;;
  esac
}

main "$@"
