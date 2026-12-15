import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { afterEach, describe, expect, it } from 'vitest';
import { AgyAdapter } from '../src/adapters/agy.js';
import type { ServerWsEvent } from '../src/types.js';

const tempDirs: string[] = [];
const adapters: AgyAdapter[] = [];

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
    fs.rmSync(tempDirs.pop()!, { recursive: true, force: true });
  }
  delete process.env.AETHER_GEMINI_BRAIN_DIRS;
  delete process.env.AETHER_DISABLE_CLI_DISCOVERY;
  delete process.env.AETHER_AGY_BIN;
});

describe('AgyAdapter', () => {
  it('loads historical transcript.jsonl from AETHER_GEMINI_BRAIN_DIRS, sanitizes text, and infers project cwd', async () => {
    const brainRoot = makeTempDir('aether-agy-brain-');
    const projectDir = makeTempDir('aether-agy-proj-');
    fs.mkdirSync(path.join(projectDir, '.git'));
    const srcDir = path.join(projectDir, 'src');
    fs.mkdirSync(srcDir, { recursive: true });
    const targetFile = path.join(srcDir, 'server.ts');
    fs.writeFileSync(targetFile, 'export const ok = true;\n', 'utf8');

    const rawId = 'aaaaaaaa-bbbb-cccc-dddd-eeeeeeeeeeee';
    const logsDir = path.join(brainRoot, rawId, '.system_generated', 'logs');
    fs.mkdirSync(logsDir, { recursive: true });

    const transcriptPath = path.join(logsDir, 'transcript.jsonl');
    const lines = [
      JSON.stringify({
        step_index: 0,
        source: 'USER_EXPLICIT',
        type: 'USER_INPUT',
        created_at: '2026-12-13T10:00:00Z',
        content: [
          '<USER_REQUEST>',
          'Inspect server.ts for issues',
          '</USER_REQUEST>',
          '<ADDITIONAL_METADATA>',
          'Current time: 2026-12-13',
          '</ADDITIONAL_METADATA>',
        ].join('\n'),
      }),
      JSON.stringify({
        step_index: 1,
        source: 'MODEL',
        type: 'PLANNER_RESPONSE',
        created_at: '2026-12-13T10:00:02Z',
        tool_calls: [
          { name: 'update_focus', args: { focus: '"Reading server"' } },
          { name: 'update_steps', args: { steps: '[]' } },
          { name: 'read_file', args: { Path: JSON.stringify(targetFile) } },
        ],
      }),
      JSON.stringify({
        step_index: 2,
        source: 'MODEL',
        type: 'GENERIC',
        created_at: '2026-12-13T10:00:03Z',
        content: 'Raw tool dump that should be ignored',
      }),
      JSON.stringify({
        step_index: 3,
        source: 'SYSTEM',
        type: 'SYSTEM_MESSAGE',
        created_at: '2026-12-13T10:00:04Z',
        content: 'Internal system message that should be ignored',
      }),
      JSON.stringify({
        step_index: 4,
        source: 'MODEL',
        type: 'PLANNER_RESPONSE',
        created_at: '2026-12-13T10:00:05Z',
        content: '<system-reminder>hidden</system-reminder>\nLooks clean and ready!',
      }),
      '{"malformed_json": ',
    ];

    fs.writeFileSync(transcriptPath, `${lines.join('\n')}\n`, 'utf8');

    process.env.AETHER_DISABLE_CLI_DISCOVERY = '1';
    process.env.AETHER_GEMINI_BRAIN_DIRS = brainRoot;

    const adapter = new AgyAdapter();
    adapters.push(adapter);
    await adapter.start();

    const sessionId = `agy:${rawId}`;
    const summary = adapter.getSession(sessionId);
    expect(summary).toBeDefined();
    expect(summary?.title).toBe('Inspect server.ts for issues');
    expect(summary?.cwd).toBe(projectDir);

    const messages = await adapter.getMessages(sessionId);
    expect(messages).toHaveLength(3);
    expect(messages[0]).toMatchObject({
      id: 'agy-disk-user:0',
      role: 'user',
      text: 'Inspect server.ts for issues',
    });
    expect(messages[1]).toMatchObject({
      id: 'agy-disk-tool:1:2',
      role: 'tool',
      toolName: 'read_file',
      text: 'read_file server.ts',
    });
    expect(messages[2]).toMatchObject({
      id: 'agy-disk-asst:4',
      role: 'assistant',
      text: 'Looks clean and ready!',
    });

    // Append another turn and verify mtime refresh picks it up
    fs.appendFileSync(
      transcriptPath,
      `${JSON.stringify({
        step_index: 5,
        source: 'USER_EXPLICIT',
        type: 'USER_INPUT',
        created_at: '2026-12-13T10:01:00Z',
        content: '<USER_REQUEST>Thanks!</USER_REQUEST>',
      })}\n`,
      'utf8',
    );
    const future = new Date(Date.now() + 2000);
    fs.utimesSync(transcriptPath, future, future);

    const updatedMessages = await adapter.getMessages(sessionId);
    expect(updatedMessages).toHaveLength(4);
    expect(updatedMessages[3]).toMatchObject({
      id: 'agy-disk-user:5',
      role: 'user',
      text: 'Thanks!',
    });
  });

  it('streams live ACP deltas, falls back from session/load to session/new, and surfaces ACP errors', async () => {
    const brainRoot = makeTempDir('aether-agy-live-brain-');
    const rawId = 'bbbbbbbb-cccc-dddd-eeee-ffffffffffff';
    const logsDir = path.join(brainRoot, rawId, '.system_generated', 'logs');
    fs.mkdirSync(logsDir, { recursive: true });
    fs.writeFileSync(
      path.join(logsDir, 'transcript.jsonl'),
      `${JSON.stringify({
        step_index: 0,
        source: 'USER_EXPLICIT',
        type: 'USER_INPUT',
        created_at: '2026-12-13T10:00:00Z',
        content: '<USER_REQUEST>Initial question</USER_REQUEST>',
      })}\n`,
      'utf8',
    );

    const mockBinDir = makeTempDir('aether-agy-bin-');
    const mockBin = path.join(mockBinDir, 'mock-agy');
    fs.writeFileSync(
      mockBin,
      `#!${process.execPath}
const readline = require('readline');
const rl = readline.createInterface({ input: process.stdin });
rl.on('line', (line) => {
  if (!line.trim()) return;
  const req = JSON.parse(line);
  if (req.method === 'initialize') {
    process.stdout.write(JSON.stringify({ jsonrpc: '2.0', id: req.id, result: { protocolVersion: 1 } }) + '\\n');
  } else if (req.method === 'session/load') {
    process.stdout.write(JSON.stringify({ jsonrpc: '2.0', id: req.id, error: { code: -32000, message: 'not found' } }) + '\\n');
  } else if (req.method === 'session/new') {
    process.stdout.write(JSON.stringify({ jsonrpc: '2.0', id: req.id, result: { sessionId: 'new-acp-id' } }) + '\\n');
  } else if (req.method === 'session/prompt') {
    const text = req.params?.prompt?.[0]?.text || '';
    if (text === 'FAIL') {
      process.stdout.write(JSON.stringify({ jsonrpc: '2.0', id: req.id, error: { code: -32001, message: 'boom' } }) + '\\n');
      return;
    }
    process.stdout.write(JSON.stringify({
      jsonrpc: '2.0',
      method: 'session/update',
      params: { update: { sessionUpdate: 'agent_message_chunk', content: { text: 'Hello ' } } },
    }) + '\\n');
    process.stdout.write(JSON.stringify({
      jsonrpc: '2.0',
      method: 'session/update',
      params: { update: { sessionUpdate: 'agent_message_chunk', content: { text: 'world!' } } },
    }) + '\\n');
    process.stdout.write(JSON.stringify({ jsonrpc: '2.0', id: req.id, result: {} }) + '\\n');
  }
});
`,
      { mode: 0o755 },
    );

    process.env.AETHER_DISABLE_CLI_DISCOVERY = '1';
    process.env.AETHER_GEMINI_BRAIN_DIRS = brainRoot;
    process.env.AETHER_AGY_BIN = mockBin;

    const adapter = new AgyAdapter();
    adapters.push(adapter);
    await adapter.start();

    const events: ServerWsEvent[] = [];
    adapter.onEvent((e) => events.push(e));

    const sessionId = `agy:${rawId}`;
    await adapter.sendPrompt(sessionId, 'Say hi');

    await viWaitFor(() =>
      events.some((e) => e.type === 'session.updated' && e.session.id === sessionId && e.session.status === 'idle'),
    );

    const deltas = events.filter((e) => e.type === 'message.delta');
    expect(deltas.map((d) => (d as Extract<ServerWsEvent, { type: 'message.delta' }>).delta).join('')).toBe('Hello world!');

    const msgs = await adapter.getMessages(sessionId);
    expect(msgs.map((m) => `${m.role}:${m.text}`)).toEqual([
      'user:Initial question',
      'user:Say hi',
      'assistant:Hello world!',
    ]);

    await adapter.sendPrompt(sessionId, 'FAIL');
    await viWaitFor(() =>
      events.some((e) => e.type === 'session.updated' && e.session.id === sessionId && e.session.status === 'error'),
    );

    const afterErrMsgs = await adapter.getMessages(sessionId);
    const errMsg = afterErrMsgs[afterErrMsgs.length - 1];
    expect(errMsg.role).toBe('system');
    expect(errMsg.text).toContain('Gemini ACP error: boom');
  });
});

async function viWaitFor(predicate: () => boolean, timeoutMs = 3000): Promise<void> {
  const start = Date.now();
  while (Date.now() - start < timeoutMs) {
    if (predicate()) return;
    await new Promise((r) => setTimeout(r, 20));
  }
  throw new Error('Timed out waiting for condition');
}
