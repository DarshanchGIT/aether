import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import { DEFAULT_PORT, getConfigDir, getConfigPath } from './config.js';

function buildHookScript(endpointPath: string, timeoutMs: number): string {
  return `#!/usr/bin/env node
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';

const configDir = process.env.AETHER_CONFIG_DIR?.trim() || path.join(os.homedir(), '.config', 'aether');
const configPath = path.join(configDir, 'config.json');

let port = ${DEFAULT_PORT};
if (process.env.AETHER_PORT) {
  const parsed = Number.parseInt(process.env.AETHER_PORT, 10);
  if (Number.isFinite(parsed) && parsed > 0) port = parsed;
} else {
  try {
    const raw = fs.readFileSync(configPath, 'utf8');
    const cfg = JSON.parse(raw);
    if (typeof cfg.port === 'number' && cfg.port > 0) port = cfg.port;
  } catch {
    // use default port
  }
}

const chunks = [];
for await (const chunk of process.stdin) {
  chunks.push(chunk);
}
const rawInput = Buffer.concat(chunks).toString('utf8').trim();
const body = rawInput || '{}';

try {
  const res = await fetch(\`http://127.0.0.1:\${port}${endpointPath}\`, {
    method: 'POST',
    headers: { 'content-type': 'application/json' },
    body,
    signal: AbortSignal.timeout(${timeoutMs}),
  });
  if (!res.ok) {
    process.stdout.write('{}');
    process.exit(0);
  }
  const text = await res.text();
  process.stdout.write(text.trim() || '{}');
} catch {
  process.stdout.write('{}');
}
`;
}

export interface InstallHooksResult {
  hooksDir: string;
  permissionScript: string;
  stopScript: string;
  settingsPath: string;
  backupPath: string | null;
}

/**
 * Generates `permission.mjs` and `stop.mjs` in `~/.config/aether/hooks/`
 * and safely merges them into `~/.claude/settings.json` (creating `.bak` first).
 */
export function installClaudeHooks(options?: {
  configDir?: string;
  settingsPath?: string;
}): InstallHooksResult {
  const configDir = options?.configDir ?? getConfigDir();
  const hooksDir = path.join(configDir, 'hooks');
  fs.mkdirSync(hooksDir, { recursive: true, mode: 0o700 });

  const permissionScript = path.join(hooksDir, 'permission.mjs');
  const stopScript = path.join(hooksDir, 'stop.mjs');

  fs.writeFileSync(
    permissionScript,
    buildHookScript('/internal/claude-hook/permission', 115_000),
    { mode: 0o755 },
  );
  fs.writeFileSync(
    stopScript,
    buildHookScript('/internal/claude-hook/stop', 5_000),
    { mode: 0o755 },
  );

  // Ensure config.json exists before hooks run
  const cfgPath = getConfigPath();
  if (!fs.existsSync(cfgPath) && !options?.configDir) {
    fs.mkdirSync(path.dirname(cfgPath), { recursive: true, mode: 0o700 });
  }

  const settingsPath =
    options?.settingsPath ??
    process.env.CLAUDE_SETTINGS_PATH?.trim() ??
    path.join(os.homedir(), '.claude', 'settings.json');
  fs.mkdirSync(path.dirname(settingsPath), { recursive: true });

  let backupPath: string | null = null;
  let settings: Record<string, unknown> = {};

  if (fs.existsSync(settingsPath)) {
    const raw = fs.readFileSync(settingsPath, 'utf8');
    backupPath = `${settingsPath}.bak`;
    fs.writeFileSync(backupPath, raw, 'utf8');
    if (raw.trim()) {
      settings = JSON.parse(raw) as Record<string, unknown>;
    }
  }

  const existingHooks =
    settings.hooks && typeof settings.hooks === 'object'
      ? (settings.hooks as Record<string, unknown>)
      : {};

  const mergeHookEvent = (
    eventName: string,
    scriptPath: string,
    timeoutSec: number,
  ): void => {
    const command = `"${process.execPath}" "${scriptPath}"`;
    const legacyCommand = `node "${scriptPath}"`;
    const list = Array.isArray(existingHooks[eventName])
      ? (existingHooks[eventName] as Array<Record<string, unknown>>).filter((entry) => {
          if (!entry || typeof entry !== 'object') return true;
          const inner = Array.isArray(entry.hooks) ? entry.hooks : [];
          return !inner.some(
            (h) =>
              h &&
              typeof h === 'object' &&
              (h as Record<string, unknown>).command === legacyCommand,
          );
        })
      : [];

    const alreadyPresent = list.some((entry) => {
      if (!entry || typeof entry !== 'object') return false;
      const inner = Array.isArray(entry.hooks) ? entry.hooks : [];
      return inner.some(
        (h) =>
          h &&
          typeof h === 'object' &&
          (h as Record<string, unknown>).command === command,
      );
    });

    if (!alreadyPresent) {
      list.push({
        hooks: [
          {
            type: 'command',
            command,
            timeout: timeoutSec,
          },
        ],
      });
    }
    existingHooks[eventName] = list;
  };

  mergeHookEvent('PermissionRequest', permissionScript, 120);
  mergeHookEvent('Stop', stopScript, 10);

  settings.hooks = existingHooks;
  fs.writeFileSync(settingsPath, `${JSON.stringify(settings, null, 2)}\n`, 'utf8');

  return {
    hooksDir,
    permissionScript,
    stopScript,
    settingsPath,
    backupPath,
  };
}

export interface InstallServiceResult {
  servicePath: string;
  execStart: string;
}

export function installSystemdService(options?: {
  systemdUserDir?: string;
}): InstallServiceResult {
  const systemdUserDir =
    options?.systemdUserDir ??
    process.env.AETHER_SYSTEMD_DIR?.trim() ??
    path.join(os.homedir(), '.config', 'systemd', 'user');

  fs.mkdirSync(systemdUserDir, { recursive: true });
  const servicePath = path.join(systemdUserDir, 'aether-bridge.service');

  const currentFile = fileURLToPath(import.meta.url);
  const bridgeRoot = path.resolve(path.dirname(currentFile), '..');
  const distCli = path.join(bridgeRoot, 'dist', 'cli.js');
  const execStart = `${process.execPath} ${distCli} start`;

  const home = os.homedir();
  const unitPath = [
    ...new Set([
      path.join(home, '.local', 'bin'),
      path.dirname(process.execPath),
      path.join(home, '.bun', 'bin'),
      '/usr/local/bin',
      '/usr/bin',
      '/bin',
      ...(process.env.PATH ?? '').split(path.delimiter).filter(Boolean),
    ]),
  ].join(path.delimiter);

  const unitContent = `[Unit]
Description=Aether Linux Host Bridge
After=network-online.target
Wants=network-online.target

[Service]
Type=simple
ExecStart=${execStart}
Restart=on-failure
RestartSec=3
Environment=NODE_ENV=production
Environment=PATH=${unitPath}

[Install]
WantedBy=default.target
`;

  fs.writeFileSync(servicePath, unitContent, 'utf8');
  return {
    servicePath,
    execStart,
  };
}
