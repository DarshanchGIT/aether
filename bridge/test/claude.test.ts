import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { afterEach, describe, expect, it } from 'vitest';
import { ClaudeAdapter } from '../src/adapters/claude.js';
import { installClaudeHooks, installSystemdService } from '../src/hooks.js';
import type { ServerWsEvent } from '../src/types.js';

const tempDirs: string[] = [];
const adapters: ClaudeAdapter[] = [];

function makeTempDir(prefix: string): string {
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), prefix));
  tempDirs.push(dir);
  return dir;
}

afterEach(async () => {
  while (adapters.length > 0) {
    await adapters.pop()!.stop();
  }
  while (tempDirs.length > 0) {
    const dir = tempDirs.pop()!;
    fs.rmSync(dir, { recursive: true, force: true });
  }
  delete process.env.CLAUDE_PROJECTS_DIR;
});

describe('ClaudeAdapter & hooks', () => {
  it('parses Claude JSONL sessions, messages, tool_use blocks, and streams appended lines', async () => {
    const projectsDir = makeTempDir('aether-claude-proj-');
    const sessionDir = path.join(projectsDir, '-home-user-payments-api');
    fs.mkdirSync(sessionDir, { recursive: true });

    const rawId = '11111111-2222-3333-4444-555555555555';
    const jsonlPath = path.join(sessionDir, `${rawId}.jsonl`);

    const initialLines = [
      JSON.stringify({
        type: 'ai-title',
        aiTitle: 'Fix payment webhook tests',
        sessionId: rawId,
      }),
      JSON.stringify({
        type: 'user',
        uuid: 'u-1',
        cwd: '/home/user/payments-api',
        entrypoint: 'claude-vscode',
        timestamp: '2026-12-13T10:00:00.000Z',
        message: {
          role: 'user',
          content: [{ type: 'text', text: 'Run vitest and inspect failures' }],
        },
      }),
      JSON.stringify({
        type: 'assistant',
        uuid: 'a-1',
        cwd: '/home/user/payments-api',
        timestamp: '2026-12-13T10:00:05.000Z',
        message: {
          id: 'msg-1',
          role: 'assistant',
          stop_reason: 'tool_use',
          content: [
            { type: 'text', text: 'Running the test suite now.' },
            {
              type: 'tool_use',
              id: 'tool-1',
              name: 'Bash',
              input: { command: 'pnpm test' },
            },
          ],
        },
      }),
    ];

    fs.writeFileSync(jsonlPath, `${initialLines.join('\n')}\n`, 'utf8');
    // Backdate mtime by 30s so initial state is idle
    const past = new Date(Date.now() - 30_000);
    fs.utimesSync(jsonlPath, past, past);

    process.env.CLAUDE_PROJECTS_DIR = projectsDir;
    const adapter = new ClaudeAdapter();
    adapters.push(adapter);

    const events: ServerWsEvent[] = [];
    adapter.onEvent((evt) => events.push(evt));

    await adapter.start();

    const sessions = adapter.getSessions();
    expect(sessions).toHaveLength(1);
    expect(sessions[0]).toMatchObject({
      id: `claude:${rawId}`,
      agent: 'claude',
      origin: 'vscode',
      title: 'Fix payment webhook tests',
      cwd: '/home/user/payments-api',
      status: 'idle',
    });

    const messages = adapter.getMessages(`claude:${rawId}`);
    expect(messages).toHaveLength(3);
    expect(messages[0]).toMatchObject({
      role: 'user',
      text: 'Run vitest and inspect failures',
    });
    expect(messages[1]).toMatchObject({
      role: 'assistant',
      text: 'Running the test suite now.',
    });
    expect(messages[2]).toMatchObject({
      role: 'tool',
      toolName: 'Bash',
      toolInput: { command: 'pnpm test' },
    });

    // Append an end_turn assistant message and verify chokidar streams message.append
    const nextLine = JSON.stringify({
      type: 'assistant',
      uuid: 'a-2',
      timestamp: '2026-12-13T10:00:10.000Z',
      message: {
        id: 'msg-2',
        role: 'assistant',
        stop_reason: 'end_turn',
        content: [{ type: 'text', text: 'All 12 tests passed.' }],
      },
    });
    fs.appendFileSync(jsonlPath, `${nextLine}\n`, 'utf8');

    await new Promise<void>((resolve, reject) => {
      const deadline = Date.now() + 4000;
      const check = () => {
        if (events.some((e) => e.type === 'message.append' && e.message.text === 'All 12 tests passed.')) {
          resolve();
          return;
        }
        if (Date.now() > deadline) {
          reject(new Error('Timed out waiting for message.append from chokidar'));
          return;
        }
        setTimeout(check, 50);
      };
      check();
    });
  });

  it('queues prompts when active and drains them via Stop hook', async () => {
    const projectsDir = makeTempDir('aether-claude-queue-');
    const sessionDir = path.join(projectsDir, '-tmp-proj');
    fs.mkdirSync(sessionDir, { recursive: true });

    const rawId = 'aaaaaaaa-bbbb-cccc-dddd-eeeeeeeeeeee';
    const jsonlPath = path.join(sessionDir, `${rawId}.jsonl`);
    // Recent write without end_turn -> considered active
    fs.writeFileSync(
      jsonlPath,
      `${JSON.stringify({
        type: 'user',
        uuid: 'u-1',
        cwd: '/tmp/proj',
        timestamp: new Date().toISOString(),
        message: { role: 'user', content: 'Refactor auth middleware' },
      })}\n`,
      'utf8',
    );

    process.env.CLAUDE_PROJECTS_DIR = projectsDir;
    const adapter = new ClaudeAdapter();
    adapters.push(adapter);
    await adapter.start();

    const sessionId = `claude:${rawId}`;
    const queued = await adapter.sendPrompt(sessionId, 'Also update unit tests');
    expect(queued).toBeDefined();
    expect(queued?.queued).toBe(true);
    expect(queued?.text).toBe('Also update unit tests');

    // When stop_hook_active is true, Stop hook must return {} without popping
    const activeRes = adapter.handleStopHook({
      session_id: rawId,
      stop_hook_active: true,
    });
    expect(activeRes).toEqual({});

    // When stop_hook_active is false, Stop hook pops the queued prompt and returns block decision
    const popRes = adapter.handleStopHook({
      session_id: rawId,
      stop_hook_active: false,
    });
    expect(popRes).toEqual({
      decision: 'block',
      reason: 'Also update unit tests',
    });

    // Subsequent Stop hook sees empty queue and returns {}
    const emptyRes = adapter.handleStopHook({
      session_id: rawId,
      stop_hook_active: false,
    });
    expect(emptyRes).toEqual({});
  });

  it('installs hooks idempotently with .bak backup while preserving user hooks, and writes systemd service', () => {
    const configDir = makeTempDir('aether-cfg-');
    const claudeDir = makeTempDir('aether-claude-cfg-');
    const systemdDir = makeTempDir('aether-systemd-');
    const settingsPath = path.join(claudeDir, 'settings.json');

    const existingSettings = {
      model: 'opus',
      hooks: {
        Stop: [
          {
            hooks: [{ type: 'command', command: 'echo user-hook', timeout: 5 }],
          },
        ],
      },
    };
    fs.writeFileSync(settingsPath, JSON.stringify(existingSettings, null, 2), 'utf8');

    const first = installClaudeHooks({ configDir, settingsPath });
    expect(fs.existsSync(first.permissionScript)).toBe(true);
    expect(fs.existsSync(first.stopScript)).toBe(true);
    expect(first.backupPath).toBe(`${settingsPath}.bak`);
    expect(fs.existsSync(first.backupPath!)).toBe(true);

    // Run second time to verify idempotency
    installClaudeHooks({ configDir, settingsPath });

    const merged = JSON.parse(fs.readFileSync(settingsPath, 'utf8')) as {
      model: string;
      hooks: {
        Stop: Array<{ hooks: Array<{ command: string }> }>;
        PermissionRequest: Array<{ hooks: Array<{ command: string }> }>;
      };
    };

    expect(merged.model).toBe('opus');
    expect(merged.hooks.Stop).toHaveLength(2);
    expect(merged.hooks.Stop[0].hooks[0].command).toBe('echo user-hook');
    expect(merged.hooks.Stop[1].hooks[0].command).toBe(`"${process.execPath}" "${first.stopScript}"`);
    expect(merged.hooks.PermissionRequest).toHaveLength(1);
    expect(merged.hooks.PermissionRequest[0].hooks[0].command).toBe(
      `"${process.execPath}" "${first.permissionScript}"`,
    );

    const serviceRes = installSystemdService({ systemdUserDir: systemdDir });
    const unit = fs.readFileSync(serviceRes.servicePath, 'utf8');
    expect(unit).toContain('[Unit]');
    expect(unit).toContain('ExecStart=');
    expect(unit).toContain('WantedBy=default.target');
  });

  it('sanitizes IDE/system wrappers in JSONL messages and skips empty system-reminder user records', async () => {
    const projectsDir = makeTempDir('aether-claude-sanitize-');
    const sessionDir = path.join(projectsDir, '-home-user-app');
    fs.mkdirSync(sessionDir, { recursive: true });

    const rawId = '22222222-3333-4444-5555-666666666666';
    const jsonlPath = path.join(sessionDir, `${rawId}.jsonl`);
    const lines = [
      JSON.stringify({
        type: 'user',
        uuid: 'u-empty',
        cwd: '/home/user/app',
        timestamp: '2026-12-13T10:00:00.000Z',
        message: {
          role: 'user',
          content: '<system-reminder>Only system reminder</system-reminder>\n<ide_opened_file>foo.ts</ide_opened_file>',
        },
      }),
      JSON.stringify({
        type: 'user',
        uuid: 'u-real',
        cwd: '/home/user/app',
        timestamp: '2026-12-13T10:00:01.000Z',
        message: {
          role: 'user',
          content: '<ide_opened_file>Opened foo.ts</ide_opened_file>\n<system-reminder>Ignore</system-reminder>\nFix `foo.ts`',
        },
      }),
      JSON.stringify({
        type: 'assistant',
        uuid: 'a-real',
        cwd: '/home/user/app',
        timestamp: '2026-12-13T10:00:02.000Z',
        message: {
          id: 'msg-real',
          role: 'assistant',
          stop_reason: 'end_turn',
          content: [{ type: 'text', text: '<system-reminder>internal</system-reminder>\nFixed it!' }],
        },
      }),
    ];
    fs.writeFileSync(jsonlPath, `${lines.join('\n')}\n`, 'utf8');

    process.env.CLAUDE_PROJECTS_DIR = projectsDir;
    const adapter = new ClaudeAdapter();
    adapters.push(adapter);
    await adapter.start();

    const messages = adapter.getMessages(`claude:${rawId}`);
    expect(messages).toHaveLength(2);
    expect(messages[0]).toMatchObject({ role: 'user', text: 'Fix `foo.ts`' });
    expect(messages[1]).toMatchObject({ role: 'assistant', text: 'Fixed it!' });
    const summary = adapter.getSession(`claude:${rawId}`);
    expect(summary?.title).toBe('Fix `foo.ts`');
    expect(summary?.lastPreview).toBe('Fixed it!');
    expect(summary?.accessMode).toBe('ask');
  });

  it('auto-approves hooks according to accessMode and upgrades to full_auto on allow_session', async () => {
    const projectsDir = makeTempDir('aether-claude-modes-');
    process.env.CLAUDE_PROJECTS_DIR = projectsDir;

    const adapter = new ClaudeAdapter();
    adapters.push(adapter);
    await adapter.start();

    const events: ServerWsEvent[] = [];
    adapter.onEvent((evt) => events.push(evt));

    // launchSession defaults to auto_edit
    const cwd = makeTempDir('aether-claude-cwd-');
    const session = await adapter.launchSession({ cwd });
    expect(session.accessMode).toBe('auto_edit');
    const rawId = session.id.replace('claude:', '');

    // In auto_edit, Edit tool auto-approves immediately without emitting approval.requested
    const editRes = await adapter.handlePermissionHook({
      session_id: rawId,
      cwd,
      tool_name: 'Edit',
      tool_input: { file_path: path.join(cwd, 'a.ts') },
    });
    expect(editRes).toEqual({
      hookSpecificOutput: {
        hookEventName: 'PermissionRequest',
        decision: { behavior: 'allow' },
      },
    });
    expect(events.some((e) => e.type === 'approval.requested')).toBe(false);

    // In auto_edit, Bash still requests approval; resolving with allow_session upgrades to full_auto
    const bashHookPromise = adapter.handlePermissionHook({
      session_id: rawId,
      cwd,
      tool_name: 'Bash',
      tool_input: { command: 'pnpm test' },
    });

    await new Promise<void>((resolve) => {
      const check = () => {
        if (events.some((e) => e.type === 'approval.requested')) resolve();
        else setTimeout(check, 10);
      };
      check();
    });

    const reqEvt = events.find(
      (e): e is Extract<ServerWsEvent, { type: 'approval.requested' }> =>
        e.type === 'approval.requested',
    )!;
    expect(adapter.resolveApproval(reqEvt.approval.id, 'allow_session')).toBe(true);

    expect(await bashHookPromise).toEqual({
      hookSpecificOutput: {
        hookEventName: 'PermissionRequest',
        decision: { behavior: 'allow' },
      },
    });

    expect(adapter.getSession(session.id)?.accessMode).toBe('full_auto');
    expect(
      events.some(
        (e) =>
          e.type === 'session.updated' &&
          e.session.id === session.id &&
          e.session.accessMode === 'full_auto',
      ),
    ).toBe(true);

    // Subsequent Bash hook in full_auto auto-approves immediately
    const bashAutoRes = await adapter.handlePermissionHook({
      session_id: rawId,
      cwd,
      tool_name: 'Bash',
      tool_input: { command: 'ls -la' },
    });
    expect(bashAutoRes).toEqual({
      hookSpecificOutput: {
        hookEventName: 'PermissionRequest',
        decision: { behavior: 'allow' },
      },
    });
    expect(events.filter((e) => e.type === 'approval.requested')).toHaveLength(1);
  });

  it('passes through PermissionRequest hooks in 0ms when no clients are connected and unblocks on releasePendingApprovals()', async () => {
    const projectsDir = makeTempDir('aether-claude-passthrough-');
    process.env.CLAUDE_PROJECTS_DIR = projectsDir;

    let clientsConnected = false;
    const adapter = new ClaudeAdapter({
      hasConnectedClients: () => clientsConnected,
    });
    adapters.push(adapter);
    await adapter.start();

    const events: ServerWsEvent[] = [];
    adapter.onEvent((evt) => events.push(evt));

    // 1. With 0 connected clients, hook returns {} immediately and leaves pendingApproval null
    const startMs = Date.now();
    const passthroughRes = await adapter.handlePermissionHook({
      session_id: 'no-clients-sess',
      cwd: '/tmp',
      tool_name: 'Bash',
      tool_input: { command: 'echo local' },
    });
    const elapsedMs = Date.now() - startMs;

    expect(passthroughRes).toEqual({});
    expect(elapsedMs).toBeLessThan(50);
    expect(adapter.getSession('claude:no-clients-sess')?.pendingApproval).toBeNull();
    expect(events.some((e) => e.type === 'approval.requested')).toBe(false);

    // 2. When a client connects, hook blocks until releasePendingApprovals() is called
    clientsConnected = true;
    const blockedPromise = adapter.handlePermissionHook({
      session_id: 'disconnect-sess',
      cwd: '/tmp',
      tool_name: 'Bash',
      tool_input: { command: 'npm run build' },
    });

    await new Promise<void>((resolve) => {
      const check = () => {
        if (events.some((e) => e.type === 'approval.requested')) resolve();
        else setTimeout(check, 5);
      };
      check();
    });

    expect(adapter.getSession('claude:disconnect-sess')?.pendingApproval).not.toBeNull();

    const releaseStartMs = Date.now();
    const releasedCount = adapter.releasePendingApprovals();
    expect(releasedCount).toBe(1);
    expect(await blockedPromise).toEqual({});
    expect(Date.now() - releaseStartMs).toBeLessThan(50);

    expect(adapter.getSession('claude:disconnect-sess')?.pendingApproval).toBeNull();
    expect(
      events.some(
        (e) =>
          e.type === 'approval.resolved' &&
          e.sessionId === 'claude:disconnect-sess' &&
          e.decision === 'timeout',
      ),
    ).toBe(true);
  });
});
