import { describe, expect, it } from 'vitest';
import { encodeCompactPairingUri } from '../src/config.js';
import type { PairingPayload } from '../src/types.js';

describe('encodeCompactPairingUri', () => {
  it('encodes pairing payload with LAN and Tailscale into a compact aether://p URI', () => {
    const payload: PairingPayload = {
      v: 1,
      machineId: '11111111-2222-3333-4444-555555555555',
      hostname: 'dev-laptop',
      lanUrl: 'http://192.168.0.127:7777',
      tailscaleUrl: 'http://100.64.0.10:7777',
      token: 'a'.repeat(64),
    };

    const uri = encodeCompactPairingUri(payload);
    expect(uri.startsWith('aether://p?')).toBe(true);
    expect(uri.length).toBeLessThan(JSON.stringify(payload).length);

    const parsed = new URL(uri);
    expect(parsed.protocol).toBe('aether:');
    expect(parsed.hostname).toBe('p');
    expect(parsed.searchParams.get('i')).toBe(payload.machineId);
    expect(parsed.searchParams.get('h')).toBe(payload.hostname);
    expect(parsed.searchParams.get('l')).toBe('192.168.0.127:7777');
    expect(parsed.searchParams.get('s')).toBe('100.64.0.10:7777');
    expect(parsed.searchParams.get('t')).toBe(payload.token);
  });

  it('omits s param when tailscaleUrl is null and preserves https:// if present', () => {
    const payload: PairingPayload = {
      v: 1,
      machineId: '22222222-3333-4444-5555-666666666666',
      hostname: 'laptop-2',
      lanUrl: 'https://192.168.1.50:8443',
      tailscaleUrl: null,
      token: 'b'.repeat(64),
    };

    const uri = encodeCompactPairingUri(payload);
    const parsed = new URL(uri);
    expect(parsed.searchParams.get('l')).toBe('https://192.168.1.50:8443');
    expect(parsed.searchParams.has('s')).toBe(false);
    expect(parsed.searchParams.get('i')).toBe(payload.machineId);
    expect(parsed.searchParams.get('h')).toBe('laptop-2');
    expect(parsed.searchParams.get('t')).toBe(payload.token);
  });
});
