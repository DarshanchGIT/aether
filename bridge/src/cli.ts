#!/usr/bin/env node
import os from 'node:os';
import path from 'node:path';
import qrcode from 'qrcode-terminal';
import {
  buildPairingPayload,
  encodeCompactPairingUri,
  getLanIp,
  getTailscaleIp,
  loadOrCreateConfig,
} from './config.js';
import { installClaudeHooks, installSystemdService } from './hooks.js';
import { createBridgeServer } from './server.js';
import type { AgentKind, ApprovalRequest } from './types.js';

// Ensure user CLI bins (~/.local/bin, active node dir, ~/.bun/bin) are always on PATH,
// especially when launched under systemd --user which provides a minimal default PATH.
function ensureUserPath(): void {
  const home = os.homedir();
  const extraDirs = [
    path.join(home, '.local', 'bin'),
    path.dirname(process.execPath),
    path.join(home, '.bun', 'bin'),
    '/usr/local/bin',
    '/usr/bin',
    '/bin',
  ];
  const existing = (process.env.PATH ?? '').split(path.delimiter).filter(Boolean);
  const merged = [...new Set([...extraDirs, ...existing])];
  process.env.PATH = merged.join(path.delimiter);
}

ensureUserPath();

function printHelp(): void {
  console.log(`Aether Host Bridge

Usage:
  aether-bridge start                        Start the bridge server and mDNS broadcaster
  aether-bridge pair                         Display QR code and pairing JSON payload
  aether-bridge install-hooks                Install Claude Code PermissionRequest & Stop hooks
  aether-bridge install-service              Write systemd user unit (~/.config/systemd/user/aether-bridge.service)
  aether-bridge test-notif [agent]           Send a dummy approval notification (claude|agy|codex|pty)
`);
}

async function runStart(): Promise<void> {
  const config = loadOrCreateConfig();
  const bridge = createBridgeServer({ config });
  const address = await bridge.start();
  const lanIp = getLanIp();
  const tailscaleIp = await getTailscaleIp();

  console.log(`Aether Bridge listening on ${address}`);
  console.log(`  machineId:    ${config.machineId}`);
  if (lanIp) {
    console.log(`  LAN URL:      http://${lanIp}:${config.port}`);
  }
  if (tailscaleIp) {
    console.log(`  Tailscale:    http://${tailscaleIp}:${config.port}`);
  }
  console.log('Run "aether-bridge pair" in another terminal to display the QR pairing code.');

  let stopping = false;
  const shutdown = async (signal: string) => {
    if (stopping) return;
    stopping = true;
    console.log(`\nShutting down (${signal})...`);
    await bridge.stop();
    process.exit(0);
  };

  process.on('SIGINT', () => void shutdown('SIGINT'));
  process.on('SIGTERM', () => void shutdown('SIGTERM'));
}

function formatCompactTerminalQr(rawQr: string): string {
  const nonEmpty = rawQr
    .split(/\r?\n/)
    .map((line) => line.replace(/\s+$/, ''))
    .filter((line) => line.length > 0);
  if (nonEmpty.length === 0) return rawQr.trim();

  // Preserve a clean 1-module quiet zone while trimming any excessive blank border rows/cols.
  const first = nonEmpty[0];
  const last = nonEmpty[nonEmpty.length - 1];
  let startRow = 0;
  let endRow = nonEmpty.length;
  while (startRow + 1 < endRow && nonEmpty[startRow] === first && nonEmpty[startRow + 1] === first) {
    startRow++;
  }
  while (endRow - 1 > startRow + 1 && nonEmpty[endRow - 1] === last && nonEmpty[endRow - 2] === last) {
    endRow--;
  }

  return nonEmpty.slice(startRow, endRow).join('\n');
}

async function runPair(): Promise<void> {
  const config = loadOrCreateConfig();
  const lanIp = getLanIp();
  const tailscaleIp = await getTailscaleIp();
  const payload = buildPairingPayload(config, lanIp, tailscaleIp);
  const compactUri = encodeCompactPairingUri(payload);

  console.log('\nScan this QR code in the Aether Android app:\n');
  qrcode.setErrorLevel('L');
  qrcode.generate(compactUri, { small: true }, (rawQr) => {
    console.log(formatCompactTerminalQr(rawQr));
  });

  const tsPart = payload.tailscaleUrl ? ` · Tailscale: ${payload.tailscaleUrl}` : '';
  console.log(`\nLAN: ${payload.lanUrl}${tsPart}`);
  console.log('\nManual JSON fallback:');
  console.log(JSON.stringify(payload, null, 2));
}

function runInstallHooks(): void {
  loadOrCreateConfig();
  const res = installClaudeHooks();
  console.log('Installed Aether Claude Code hooks:');
  console.log(`  Permission hook: ${res.permissionScript}`);
  console.log(`  Stop hook:       ${res.stopScript}`);
  console.log(`  Settings file:   ${res.settingsPath}`);
  if (res.backupPath) {
    console.log(`  Backup created:  ${res.backupPath}`);
  }
}

function runInstallService(): void {
  loadOrCreateConfig();
  const res = installSystemdService();
  console.log(`Wrote systemd user unit: ${res.servicePath}`);
  console.log('\nActivate the service with:');
  console.log('  systemctl --user daemon-reload');
  console.log('  systemctl --user enable --now aether-bridge.service');
  console.log('  systemctl --user status aether-bridge.service');
}

const TEST_NOTIF_AGENTS: readonly AgentKind[] = ['claude', 'agy', 'codex', 'pty'];

async function runTestNotif(agentArg?: string): Promise<void> {
  const agent = (agentArg?.trim() || 'claude') as AgentKind;
  if (!TEST_NOTIF_AGENTS.includes(agent)) {
    console.error(`Invalid agent "${agent}". Expected one of: ${TEST_NOTIF_AGENTS.join(', ')}`);
    process.exit(1);
  }

  const config = loadOrCreateConfig();
  const url = `http://127.0.0.1:${config.port}/api/debug/test-notification`;

  let res: Response;
  try {
    res = await fetch(url, {
      method: 'POST',
      headers: {
        'content-type': 'application/json',
        authorization: `Bearer ${config.authToken}`,
      },
      body: JSON.stringify({ agent }),
    });
  } catch (err) {
    const detail = err instanceof Error ? err.message : String(err);
    console.error(
      `Could not reach Aether Bridge at ${url} (${detail}). Is the bridge running? (Try: systemctl --user status aether-bridge.service)`,
    );
    process.exit(1);
  }

  if (!res.ok) {
    const text = await res.text().catch(() => '');
    console.error(`Bridge returned HTTP ${res.status}${text ? `: ${text}` : ''}`);
    process.exit(1);
  }

  const data = (await res.json()) as {
    ok: boolean;
    clientsNotified: number;
    approval: ApprovalRequest;
  };
  const n = data.clientsNotified;
  console.log(
    `Sent test "${data.approval.agent}" notification (${data.approval.id}) — ${n} connected client${n === 1 ? '' : 's'} notified.`,
  );
}

async function main(): Promise<void> {
  const cmd = process.argv[2] ?? 'start';

  switch (cmd) {
    case 'start':
      await runStart();
      break;
    case 'pair':
      await runPair();
      break;
    case 'install-hooks':
      runInstallHooks();
      break;
    case 'install-service':
      runInstallService();
      break;
    case 'test-notif':
      await runTestNotif(process.argv[3]);
      break;
    case '-h':
    case '--help':
    case 'help':
      printHelp();
      break;
    default:
      console.error(`Unknown command: ${cmd}`);
      printHelp();
      process.exit(1);
  }
}

main().catch((err) => {
  console.error('Fatal error:', err instanceof Error ? err.message : err);
  process.exit(1);
});
