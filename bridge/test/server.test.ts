import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { afterEach, beforeEach, describe, expect, it } from 'vitest';
import { loadOrCreateConfig } from '../src/config.js';
import { type BridgeServer, createBridgeServer } from '../src/server.js';
import type { ApprovalRequest, ServerWsEvent } from '../src/types.js';

const tempDirs: string[] = [];
let bridge: BridgeServer | null = null;

function makeTempDir(prefix: string): string {
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), prefix));
  tempDirs.push(dir);
  return dir;
}

function connectWs(url: string): Promise<{
  ws: WebSocket;
  events: ServerWsEvent[];
  waitForEvent: <T extends ServerWsEvent['type']>(
    type: T,
    predicate?: (evt: Extract<ServerWsEvent, { type: T }>) => boolean,
  ) => Promise<Extract<ServerWsEvent, { type: T }>>;
}> {
  return new Promise((resolve, reject) => {
    const ws = new WebSocket(url);
    const events: ServerWsEvent[] = [];
    const waiters: Array<{
      type: ServerWsEvent['type'];
      predicate?: (evt: ServerWsEvent) => boolean;
      resolve: (evt: ServerWsEvent) => void;
    }> = [];

    ws.addEventListener('message', (event) => {
      const parsed = JSON.parse(String(event.data)) as ServerWsEvent;
      events.push(parsed);
      for (let i = waiters.length - 1; i >= 0; i--) {
        const w = waiters[i];
        if (w.type === parsed.type && (!w.predicate || w.predicate(parsed))) {
          waiters.splice(i, 1);
          w.resolve(parsed);
        }
      }
    });

    ws.addEventListener('open', () => {
      resolve({
        ws,
        events,
        waitForEvent: <T extends ServerWsEvent['type']>(
          type: T,
          predicate?: (evt: Extract<ServerWsEvent, { type: T }>) => boolean,
        ) => {
          const existing = events.find(
            (e): e is Extract<ServerWsEvent, { type: T }> =>
              e.type === type && (!predicate || predicate(e as Extract<ServerWsEvent, { type: T }>)),
          );
          if (existing) return Promise.resolve(existing);

          return new Promise<Extract<ServerWsEvent, { type: T }>>((res, rej) => {
            const timer = setTimeout(() => {
              rej(new Error(`Timed out waiting for WS event: ${type}`));
            }, 5000);
            waiters.push({
              type,
              predicate: predicate as ((evt: ServerWsEvent) => boolean) | undefined,
              resolve: (evt) => {
                clearTimeout(timer);
                res(evt as Extract<ServerWsEvent, { type: T }>);
              },
            });
          });
        },
      });
    });

    ws.addEventListener('error', (err) => reject(err));
  });
}

beforeEach(() => {
  process.env.AETHER_DISABLE_MDNS = '1';
  process.env.AETHER_DISABLE_CLI_DISCOVERY = '1';
  process.env.AETHER_CONFIG_DIR = makeTempDir('aether-server-cfg-');
  process.env.CLAUDE_PROJECTS_DIR = makeTempDir('aether-server-claude-');
  process.env.AETHER_PORT = '0';
});

afterEach(async () => {
  if (bridge) {
    await bridge.stop();
    bridge = null;
  }
  while (tempDirs.length > 0) {
    fs.rmSync(tempDirs.pop()!, { recursive: true, force: true });
  }
  delete process.env.AETHER_DISABLE_MDNS;
  delete process.env.AETHER_DISABLE_CLI_DISCOVERY;
  delete process.env.AETHER_CONFIG_DIR;
  delete process.env.CLAUDE_PROJECTS_DIR;
  delete process.env.AETHER_PORT;
  delete process.env.AETHER_APPROVAL_TIMEOUT_MS;
});

describe('BridgeServer REST & WebSocket protocol', () => {
  it('enforces Bearer auth on /api/*, allows unauthenticated /health, and blocks non-loopback /internal/*', async () => {
    const config = loadOrCreateConfig();
    bridge = createBridgeServer({ config: { ...config, port: 0 } });
    await bridge.start();

    const healthRes = await bridge.app.inject({ method: 'GET', url: '/health' });
    expect(healthRes.statusCode).toBe(200);
    const health = healthRes.json();
    expect(health).toMatchObject({
      ok: true,
      machineId: config.machineId,
      version: 1,
    });
    expect('tailscaleIp' in health).toBe(true);

    // Unauthenticated /api/sessions -> 401
    const unauthSessions = await bridge.app.inject({ method: 'GET', url: '/api/sessions' });
    expect(unauthSessions.statusCode).toBe(401);

    // Wrong token -> 401
    const wrongAuth = await bridge.app.inject({
      method: 'GET',
      url: '/api/sessions',
      headers: { authorization: 'Bearer wrong-token' },
    });
    expect(wrongAuth.statusCode).toBe(401);

    // Valid Bearer token -> 200
    const okSessions = await bridge.app.inject({
      method: 'GET',
      url: '/api/sessions',
      headers: { authorization: `Bearer ${config.authToken}` },
    });
    expect(okSessions.statusCode).toBe(200);
    expect(okSessions.json()).toEqual({
      sessions: [],
      total: 0,
      hasMore: false,
      offset: 0,
      limit: 0,
    });

    // Non-loopback caller to /internal/* -> 403
    const remoteHook = await bridge.app.inject({
      method: 'POST',
      url: '/internal/claude-hook/stop',
      remoteAddress: '192.168.1.99',
      payload: { session_id: 'abc' },
    });
    expect(remoteHook.statusCode).toBe(403);
  });

  it('completes PermissionRequest live allow, deny, and timeout round-trips over HTTP + WebSocket', async () => {
    const config = loadOrCreateConfig();
    bridge = createBridgeServer({
      config: { ...config, port: 0 },
      host: '127.0.0.1',
    });
    const address = await bridge.start();
    const baseUrl = address.replace('[::1]', '127.0.0.1');
    const wsUrl = `${baseUrl.replace('http://', 'ws://')}/ws?token=${config.authToken}`;

    const client = await connectWs(wsUrl);
    const hello = await client.waitForEvent('hello');
    expect(hello).toMatchObject({
      type: 'hello',
      machineId: config.machineId,
      version: 1,
    });
    const snapshot = await client.waitForEvent('sessions.snapshot');
    expect(snapshot.sessions).toEqual([]);

    // Ping/pong check
    client.ws.send(JSON.stringify({ type: 'ping', ts: 123456 }));
    const pong = await client.waitForEvent('pong');
    expect(pong.ts).toBe(123456);

    // 1. Live ALLOW round-trip
    const allowHookPromise = fetch(`${baseUrl}/internal/claude-hook/permission`, {
      method: 'POST',
      headers: { 'content-type': 'application/json' },
      body: JSON.stringify({
        session_id: 'live-sess-1',
        cwd: '/tmp',
        tool_name: 'Bash',
        tool_input: { command: 'pnpm test --filter api' },
      }),
    });

    const allowReqEvt = await client.waitForEvent('approval.requested');
    const allowApproval: ApprovalRequest = allowReqEvt.approval;
    expect(allowApproval.toolName).toBe('Bash');
    expect(allowApproval.commandOrDetail).toBe('pnpm test --filter api');

    client.ws.send(
      JSON.stringify({
        type: 'approval.decide',
        approvalId: allowApproval.id,
        decision: 'allow',
      }),
    );

    const allowHookRes = await allowHookPromise;
    expect(allowHookRes.status).toBe(200);
    expect(await allowHookRes.json()).toEqual({
      hookSpecificOutput: {
        hookEventName: 'PermissionRequest',
        decision: { behavior: 'allow' },
      },
    });
    const allowResolved = await client.waitForEvent(
      'approval.resolved',
      (e) => e.approvalId === allowApproval.id,
    );
    expect(allowResolved.decision).toBe('allow');

    // 2. Live DENY round-trip
    const denyHookPromise = fetch(`${baseUrl}/internal/claude-hook/permission`, {
      method: 'POST',
      headers: { 'content-type': 'application/json' },
      body: JSON.stringify({
        session_id: 'live-sess-1',
        cwd: '/tmp',
        tool_name: 'Bash',
        tool_input: { command: 'rm -rf /' },
      }),
    });

    const denyReqEvt = await client.waitForEvent(
      'approval.requested',
      (e) => e.approval.id !== allowApproval.id,
    );
    client.ws.send(
      JSON.stringify({
        type: 'approval.decide',
        approvalId: denyReqEvt.approval.id,
        decision: 'deny',
      }),
    );

    const denyHookRes = await denyHookPromise;
    expect(await denyHookRes.json()).toEqual({
      hookSpecificOutput: {
        hookEventName: 'PermissionRequest',
        decision: { behavior: 'deny' },
      },
    });
    const denyResolved = await client.waitForEvent(
      'approval.resolved',
      (e) => e.approvalId === denyReqEvt.approval.id,
    );
    expect(denyResolved.decision).toBe('deny');

    // 3. Timeout round-trip
    process.env.AETHER_APPROVAL_TIMEOUT_MS = '120';
    const timeoutHookRes = await fetch(`${baseUrl}/internal/claude-hook/permission`, {
      method: 'POST',
      headers: { 'content-type': 'application/json' },
      body: JSON.stringify({
        session_id: 'live-sess-1',
        cwd: '/tmp',
        tool_name: 'Edit',
        tool_input: { file_path: '/tmp/foo.ts' },
      }),
    });
    expect(await timeoutHookRes.json()).toEqual({});
    const timeoutResolved = await client.waitForEvent(
      'approval.resolved',
      (e) => e.decision === 'timeout',
    );
    expect(timeoutResolved.sessionId).toBe('claude:live-sess-1');

    client.ws.close();
  });

  it('launches a PTY session via POST /api/sessions and streams pty.output over WebSocket', async () => {
    const config = loadOrCreateConfig();
    bridge = createBridgeServer({
      config: { ...config, port: 0 },
      host: '127.0.0.1',
    });
    const address = await bridge.start();
    const baseUrl = address.replace('[::1]', '127.0.0.1');
    const wsUrl = `${baseUrl.replace('http://', 'ws://')}/ws?token=${config.authToken}`;

    const client = await connectWs(wsUrl);
    await client.waitForEvent('hello');

    const createRes = await fetch(`${baseUrl}/api/sessions`, {
      method: 'POST',
      headers: {
        'content-type': 'application/json',
        authorization: `Bearer ${config.authToken}`,
      },
      body: JSON.stringify({
        agent: 'pty',
        cwd: os.tmpdir(),
        command: 'echo aether-pty-ok && sleep 0.2',
      }),
    });

    expect(createRes.status).toBe(201);
    const { session } = (await createRes.json()) as { session: { id: string; agent: string } };
    expect(session.agent).toBe('pty');
    expect(session.id.startsWith('pty:')).toBe(true);

    const outEvt = await client.waitForEvent(
      'pty.output',
      (e) => e.sessionId === session.id && e.data.includes('aether-pty-ok'),
    );
    expect(outEvt.data).toContain('aether-pty-ok');

    client.ws.close();
  });

  it('supports pagination and agent/cwd filtering on GET /api/sessions', async () => {
    const claudeDir = process.env.CLAUDE_PROJECTS_DIR!;
    const projAlpha = path.join(makeTempDir('aether-alpha-'), 'alpha');
    const projBeta = path.join(makeTempDir('aether-beta-'), 'beta');
    fs.mkdirSync(projAlpha, { recursive: true });
    fs.mkdirSync(projBeta, { recursive: true });

    const sessions = [
      { id: '11111111-1111-1111-1111-111111111111', cwd: projAlpha, ts: '2026-12-13T10:00:00.000Z', title: 'Alpha 1' },
      { id: '22222222-2222-2222-2222-222222222222', cwd: projAlpha, ts: '2026-12-13T10:01:00.000Z', title: 'Alpha 2' },
      { id: '33333333-3333-3333-3333-333333333333', cwd: projAlpha, ts: '2026-12-13T10:02:00.000Z', title: 'Alpha 3' },
      { id: '44444444-4444-4444-4444-444444444444', cwd: projBeta, ts: '2026-12-13T10:03:00.000Z', title: 'Beta 1' },
    ];

    for (const s of sessions) {
      const folder = path.join(claudeDir, s.cwd.replace(/\//g, '-'));
      fs.mkdirSync(folder, { recursive: true });
      const file = path.join(folder, `${s.id}.jsonl`);
      fs.writeFileSync(
        file,
        `${JSON.stringify({
          type: 'user',
          uuid: `u-${s.id}`,
          cwd: s.cwd,
          timestamp: s.ts,
          message: { role: 'user', content: s.title },
        })}\n`,
        'utf8',
      );
      const past = new Date(Date.now() - 60_000);
      fs.utimesSync(file, past, past);
    }

    const config = loadOrCreateConfig();
    bridge = createBridgeServer({ config: { ...config, port: 0 } });
    await bridge.start();

    // Launch one PTY session in projAlpha too
    const ptyRes = await bridge.app.inject({
      method: 'POST',
      url: '/api/sessions',
      headers: { authorization: `Bearer ${config.authToken}` },
      payload: { agent: 'pty', cwd: projAlpha, command: 'echo hi && sleep 0.2' },
    });
    expect(ptyRes.statusCode).toBe(201);

    // Filter by agent=claude and cwd=alpha, paginate limit=2&offset=1
    const pageRes = await bridge.app.inject({
      method: 'GET',
      url: `/api/sessions?limit=2&offset=1&agent=claude&cwd=alpha`,
      headers: { authorization: `Bearer ${config.authToken}` },
    });
    expect(pageRes.statusCode).toBe(200);
    const pageBody = pageRes.json() as {
      sessions: Array<{ id: string; title: string; agent: string; cwd: string }>;
      total: number;
      hasMore: boolean;
      offset: number;
      limit: number;
    };
    expect(pageBody.total).toBe(3);
    expect(pageBody.hasMore).toBe(false);
    expect(pageBody.offset).toBe(1);
    expect(pageBody.limit).toBe(2);
    expect(pageBody.sessions).toHaveLength(2);
    expect(pageBody.sessions.map((s) => s.title)).toEqual(['Alpha 2', 'Alpha 1']);

    // Page 1 with limit=2&offset=0 should have hasMore=true
    const firstPageRes = await bridge.app.inject({
      method: 'GET',
      url: `/api/sessions?limit=2&offset=0&agent=claude&cwd=${encodeURIComponent(projAlpha)}`,
      headers: { authorization: `Bearer ${config.authToken}` },
    });
    const firstPage = firstPageRes.json() as {
      sessions: Array<{ title: string }>;
      total: number;
      hasMore: boolean;
    };
    expect(firstPage.total).toBe(3);
    expect(firstPage.hasMore).toBe(true);
    expect(firstPage.sessions.map((s) => s.title)).toEqual(['Alpha 3', 'Alpha 2']);
  });

  it('supports accessMode on POST /api/sessions, PATCH /api/sessions/:id/mode, and WS session.set_mode', async () => {
    const config = loadOrCreateConfig();
    bridge = createBridgeServer({
      config: { ...config, port: 0 },
      host: '127.0.0.1',
    });
    const address = await bridge.start();
    const baseUrl = address.replace('[::1]', '127.0.0.1');
    const wsUrl = `${baseUrl.replace('http://', 'ws://')}/ws?token=${config.authToken}`;

    const client = await connectWs(wsUrl);
    await client.waitForEvent('hello');

    // Invalid accessMode on POST /api/sessions -> 400
    const badCreateRes = await bridge.app.inject({
      method: 'POST',
      url: '/api/sessions',
      headers: { authorization: `Bearer ${config.authToken}` },
      payload: { agent: 'claude', cwd: os.tmpdir(), accessMode: 'invalid_mode' },
    });
    expect(badCreateRes.statusCode).toBe(400);

    // Valid accessMode on POST /api/sessions -> 201
    const createRes = await bridge.app.inject({
      method: 'POST',
      url: '/api/sessions',
      headers: { authorization: `Bearer ${config.authToken}` },
      payload: { agent: 'claude', cwd: os.tmpdir(), accessMode: 'ask' },
    });
    expect(createRes.statusCode).toBe(201);
    const created = (createRes.json() as { session: { id: string; accessMode: string } }).session;
    expect(created.accessMode).toBe('ask');

    // PATCH /api/sessions/:id/mode -> 200 & broadcasts session.updated
    const patchRes = await bridge.app.inject({
      method: 'PATCH',
      url: `/api/sessions/${encodeURIComponent(created.id)}/mode`,
      headers: { authorization: `Bearer ${config.authToken}` },
      payload: { accessMode: 'auto_edit' },
    });
    expect(patchRes.statusCode).toBe(200);
    const patched = (patchRes.json() as { session: { id: string; accessMode: string } }).session;
    expect(patched.accessMode).toBe('auto_edit');

    const patchEvt = await client.waitForEvent(
      'session.updated',
      (e) => e.session.id === created.id && e.session.accessMode === 'auto_edit',
    );
    expect(patchEvt.session.accessMode).toBe('auto_edit');

    // Invalid mode on PATCH -> 400
    const badPatchRes = await bridge.app.inject({
      method: 'PATCH',
      url: `/api/sessions/${encodeURIComponent(created.id)}/mode`,
      headers: { authorization: `Bearer ${config.authToken}` },
      payload: { accessMode: 'nope' },
    });
    expect(badPatchRes.statusCode).toBe(400);

    // Unknown session on PATCH -> 404
    const missingPatchRes = await bridge.app.inject({
      method: 'PATCH',
      url: '/api/sessions/claude:does-not-exist/mode',
      headers: { authorization: `Bearer ${config.authToken}` },
      payload: { accessMode: 'full_auto' },
    });
    expect(missingPatchRes.statusCode).toBe(404);

    // Trigger pending Bash approval in auto_edit, then switch to full_auto via WS session.set_mode
    const rawId = created.id.replace('claude:', '');
    const bashHookPromise = fetch(`${baseUrl}/internal/claude-hook/permission`, {
      method: 'POST',
      headers: { 'content-type': 'application/json' },
      body: JSON.stringify({
        session_id: rawId,
        cwd: os.tmpdir(),
        tool_name: 'Bash',
        tool_input: { command: 'echo test' },
      }),
    });

    await client.waitForEvent(
      'approval.requested',
      (e) => e.approval.sessionId === created.id,
    );

    client.ws.send(
      JSON.stringify({
        type: 'session.set_mode',
        sessionId: created.id,
        accessMode: 'full_auto',
      }),
    );

    const fullAutoEvt = await client.waitForEvent(
      'session.updated',
      (e) =>
        e.session.id === created.id &&
        e.session.accessMode === 'full_auto' &&
        e.session.pendingApproval === null,
    );
    expect(fullAutoEvt.session.accessMode).toBe('full_auto');

    const bashHookRes = await bashHookPromise;
    expect(await bashHookRes.json()).toEqual({
      hookSpecificOutput: {
        hookEventName: 'PermissionRequest',
        decision: { behavior: 'allow' },
      },
    });

    client.ws.close();
  });

  it('requires Bearer auth on POST /api/debug/test-notification, broadcasts approval.requested, and resolves dummy approvals cleanly', async () => {
    const config = loadOrCreateConfig();
    bridge = createBridgeServer({
      config: { ...config, port: 0 },
      host: '127.0.0.1',
    });
    const address = await bridge.start();
    const baseUrl = address.replace('[::1]', '127.0.0.1');
    const wsUrl = `${baseUrl.replace('http://', 'ws://')}/ws?token=${config.authToken}`;

    // Unauthenticated -> 401
    const unauthRes = await bridge.app.inject({
      method: 'POST',
      url: '/api/debug/test-notification',
      payload: { agent: 'codex' },
    });
    expect(unauthRes.statusCode).toBe(401);

    // Invalid agent -> 400
    const badAgentRes = await bridge.app.inject({
      method: 'POST',
      url: '/api/debug/test-notification',
      headers: { authorization: `Bearer ${config.authToken}` },
      payload: { agent: 'unknown' },
    });
    expect(badAgentRes.statusCode).toBe(400);

    const client = await connectWs(wsUrl);
    await client.waitForEvent('hello');

    // Valid POST with agent=codex
    const res = await fetch(`${baseUrl}/api/debug/test-notification`, {
      method: 'POST',
      headers: {
        'content-type': 'application/json',
        authorization: `Bearer ${config.authToken}`,
      },
      body: JSON.stringify({ agent: 'codex' }),
    });
    expect(res.status).toBe(200);
    const body = (await res.json()) as {
      ok: boolean;
      clientsNotified: number;
      approval: ApprovalRequest;
    };
    expect(body.ok).toBe(true);
    expect(body.clientsNotified).toBe(1);
    expect(body.approval.id.startsWith('test-notif-')).toBe(true);
    expect(body.approval.sessionId).toBe('debug:codex:test');
    expect(body.approval.agent).toBe('codex');
    expect(body.approval.toolName).toBe('Bash');

    const requested = await client.waitForEvent(
      'approval.requested',
      (e) => e.approval.id === body.approval.id,
    );
    expect(requested.approval).toEqual(body.approval);

    // Deciding dummy approval broadcasts approval.resolved cleanly
    client.ws.send(
      JSON.stringify({
        type: 'approval.decide',
        approvalId: body.approval.id,
        decision: 'allow',
      }),
    );
    const resolved = await client.waitForEvent(
      'approval.resolved',
      (e) => e.approvalId === body.approval.id,
    );
    expect(resolved).toEqual({
      type: 'approval.resolved',
      approvalId: body.approval.id,
      sessionId: 'debug:test',
      decision: 'allow',
    });

    client.ws.close();
  });

  it('passes through PermissionRequest hooks immediately when 0 WS clients are connected and unblocks when the last WS client disconnects', async () => {
    const config = loadOrCreateConfig();
    bridge = createBridgeServer({
      config: { ...config, port: 0 },
      host: '127.0.0.1',
    });
    const address = await bridge.start();
    const baseUrl = address.replace('[::1]', '127.0.0.1');
    const wsUrl = `${baseUrl.replace('http://', 'ws://')}/ws?token=${config.authToken}`;

    // 1. With 0 WS clients connected, hook returns {} immediately
    const t0 = Date.now();
    const zeroClientRes = await fetch(`${baseUrl}/internal/claude-hook/permission`, {
      method: 'POST',
      headers: { 'content-type': 'application/json' },
      body: JSON.stringify({
        session_id: 'zero-client-sess',
        cwd: '/tmp',
        tool_name: 'Bash',
        tool_input: { command: 'echo fast' },
      }),
    });
    expect(zeroClientRes.status).toBe(200);
    expect(await zeroClientRes.json()).toEqual({});
    expect(Date.now() - t0).toBeLessThan(200);

    // 2. With 1 WS client connected, hook blocks for approval, then unblocks immediately on disconnect
    const client = await connectWs(wsUrl);
    await client.waitForEvent('hello');

    const hookPromise = fetch(`${baseUrl}/internal/claude-hook/permission`, {
      method: 'POST',
      headers: { 'content-type': 'application/json' },
      body: JSON.stringify({
        session_id: 'disconnect-unblock-sess',
        cwd: '/tmp',
        tool_name: 'Bash',
        tool_input: { command: 'echo wait-then-release' },
      }),
    });

    await client.waitForEvent(
      'approval.requested',
      (e) => e.approval.sessionId === 'claude:disconnect-unblock-sess',
    );

    const disconnectStart = Date.now();
    client.ws.close();

    const unblockRes = await hookPromise;
    expect(unblockRes.status).toBe(200);
    expect(await unblockRes.json()).toEqual({});
    expect(Date.now() - disconnectStart).toBeLessThan(500);
  });
});
