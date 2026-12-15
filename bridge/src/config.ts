import { execFile } from 'node:child_process';
import crypto from 'node:crypto';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { promisify } from 'node:util';
import type { BridgeConfig, PairingPayload } from './types.js';

const execFileAsync = promisify(execFile);

export const DEFAULT_PORT = 7777;

export function getConfigDir(): string {
  const override = process.env.AETHER_CONFIG_DIR?.trim();
  if (override) {
    return path.resolve(override);
  }
  return path.join(os.homedir(), '.config', 'aether');
}

export function getConfigPath(): string {
  return path.join(getConfigDir(), 'config.json');
}

function parsePort(raw: string | undefined, fallback: number): number {
  if (!raw) return fallback;
  const parsed = Number.parseInt(raw, 10);
  if (Number.isFinite(parsed) && parsed >= 1 && parsed <= 65535) {
    return parsed;
  }
  return fallback;
}

/**
 * Loads persisted bridge configuration from `~/.config/aether/config.json`,
 * creating it with a fresh UUID v4 machineId and 64-hex-char authToken if absent.
 */
export function loadOrCreateConfig(): BridgeConfig {
  const configDir = getConfigDir();
  const configPath = getConfigPath();

  fs.mkdirSync(configDir, { recursive: true, mode: 0o700 });

  let loaded: Partial<BridgeConfig> = {};
  let needsWrite = false;

  if (fs.existsSync(configPath)) {
    try {
      const raw = fs.readFileSync(configPath, 'utf8');
      loaded = JSON.parse(raw) as Partial<BridgeConfig>;
    } catch {
      loaded = {};
      needsWrite = true;
    }
  } else {
    needsWrite = true;
  }

  const machineId =
    typeof loaded.machineId === 'string' && loaded.machineId.length > 0
      ? loaded.machineId
      : crypto.randomUUID();
  const authToken =
    typeof loaded.authToken === 'string' && loaded.authToken.length >= 32
      ? loaded.authToken
      : crypto.randomBytes(32).toString('hex');
  const persistedPort =
    typeof loaded.port === 'number' && loaded.port >= 1 && loaded.port <= 65535
      ? loaded.port
      : DEFAULT_PORT;

  if (
    machineId !== loaded.machineId ||
    authToken !== loaded.authToken ||
    persistedPort !== loaded.port
  ) {
    needsWrite = true;
  }

  const persisted: BridgeConfig = {
    machineId,
    authToken,
    port: persistedPort,
  };

  if (needsWrite) {
    fs.writeFileSync(configPath, `${JSON.stringify(persisted, null, 2)}\n`, {
      mode: 0o600,
    });
  }

  const effectivePort = parsePort(process.env.AETHER_PORT, persisted.port);
  return {
    machineId: persisted.machineId,
    authToken: persisted.authToken,
    port: effectivePort,
  };
}

function isTailscaleCgnat(ip: string): boolean {
  const parts = ip.split('.').map(Number);
  if (parts.length !== 4) return false;
  // 100.64.0.0/10 -> 100.64.0.0 - 100.127.255.255
  return parts[0] === 100 && parts[1] >= 64 && parts[1] <= 127;
}

function isVirtualInterface(name: string): boolean {
  return /^(docker|br-|veth|virbr|tailscale|wg|tun|tap|lo)/i.test(name);
}

/**
 * Auto-detects the primary non-loopback LAN IPv4 address for this Linux host.
 */
export function getLanIp(): string | null {
  const interfaces = os.networkInterfaces();
  const candidates: Array<{ name: string; address: string; score: number }> = [];

  for (const [name, addrs] of Object.entries(interfaces)) {
    if (!addrs) continue;
    for (const addr of addrs) {
      if (addr.family !== 'IPv4' || addr.internal) continue;
      if (addr.address.startsWith('169.254.')) continue;
      if (isTailscaleCgnat(addr.address)) continue;

      let score = 0;
      if (!isVirtualInterface(name)) score += 100;
      if (/^(wlan|wlp|eth|enp|eno|ens)/i.test(name)) score += 50;
      if (addr.address.startsWith('192.168.')) score += 20;
      else if (addr.address.startsWith('10.')) score += 15;
      else if (/^172\.(1[6-9]|2\d|3[01])\./.test(addr.address)) score += 10;

      candidates.push({ name, address: addr.address, score });
    }
  }

  if (candidates.length === 0) return null;
  candidates.sort((a, b) => b.score - a.score);
  return candidates[0].address;
}

/**
 * Detects this host's Tailscale IPv4 address via `tailscale ip -4` with a short timeout.
 * Returns null if Tailscale is not installed, stopped, or times out.
 */
export async function getTailscaleIp(timeoutMs = 1500): Promise<string | null> {
  try {
    const { stdout } = await execFileAsync('tailscale', ['ip', '-4'], {
      timeout: timeoutMs,
    });
    const firstLine = stdout
      .split(/\r?\n/)
      .map((line) => line.trim())
      .find((line) => /^\d{1,3}(\.\d{1,3}){3}$/.test(line));
    return firstLine ?? null;
  } catch {
    return null;
  }
}

export function buildPairingPayload(
  config: BridgeConfig,
  lanIp: string | null,
  tailscaleIp: string | null,
): PairingPayload {
  const hostIp = lanIp ?? '127.0.0.1';
  return {
    v: 1,
    machineId: config.machineId,
    hostname: os.hostname(),
    lanUrl: `http://${hostIp}:${config.port}`,
    tailscaleUrl: tailscaleIp ? `http://${tailscaleIp}:${config.port}` : null,
    token: config.authToken,
  };
}

function stripHttpScheme(url: string): string {
  return url.startsWith('http://') ? url.slice('http://'.length) : url;
}

/**
 * Encodes a pairing payload into a compact `aether://p?...` deep-link URI
 * so terminal QR codes render smaller and scan more reliably.
 */
export function encodeCompactPairingUri(payload: PairingPayload): string {
  const params = new URLSearchParams();
  params.set('i', payload.machineId);
  params.set('h', payload.hostname);
  params.set('l', stripHttpScheme(payload.lanUrl));
  if (payload.tailscaleUrl) {
    params.set('s', stripHttpScheme(payload.tailscaleUrl));
  }
  params.set('t', payload.token);
  return `aether://p?${params.toString()}`;
}
