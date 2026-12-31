import { execFile } from 'node:child_process';
import crypto from 'node:crypto';
import fs from 'node:fs';
import fsp from 'node:fs/promises';
import os from 'node:os';
import path from 'node:path';
import { promisify } from 'node:util';
import { sanitizeTranscriptText } from '../sanitize.js';
import type {
  AccessMode,
  ApprovalDecision,
  ApprovalRequest,
  BridgeEventListener,
  ChatMessage,
  SessionStatus,
  SessionSummary,
} from '../types.js';
import type { AgentAdapter, LaunchSessionOptions } from './base.js';
import { StdioJsonRpcClient } from './jsonrpc.js';

const execFileAsync = promisify(execFile);

const IGNORED_TOOL_NAMES = new Set(['update_focus', 'update_steps']);
const UUID_DIR_REGEX = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;
const HEADER_PEEK_BYTES = 16 * 1024;

interface AgySessionState {
  rawId: string;
  sessionId: string;
  acpSessionId?: string;
  title: string;
  cwd: string;
  status: SessionStatus;
  accessMode: AccessMode;
  updatedAt: string;
  diskMessages: ChatMessage[];
  liveMessages: ChatMessage[];
  transcriptPath?: string;
  transcriptMtimeMs?: number;
  transcriptSize?: number;
  hasDiscoveredTranscript: boolean;
  pendingApproval: ApprovalRequest | null;
  client?: StdioJsonRpcClient;
  suppressUpdates?: boolean;
  activeStreamMsgId?: string;
  activeStreamText: string;
}

interface PendingAgyApproval {
  sessionId: string;
  resolve: (decision: ApprovalDecision) => void;
}

function getBrainDirs(): string[] {
  const override = process.env.AETHER_GEMINI_BRAIN_DIRS?.trim();
  if (override) {
    return override
      .split(path.delimiter)
      .map((dir) => dir.trim())
      .filter(Boolean)
      .map((dir) => path.resolve(dir));
  }
  return [
    path.join(os.homedir(), '.gemini', 'antigravity-cli', 'brain'),
    path.join(os.homedir(), '.gemini', 'antigravity', 'brain'),
  ];
}

function unwrapJsonString(val: unknown): unknown {
  if (typeof val !== 'string') return val;
  const trimmed = val.trim();
  if (
    (trimmed.startsWith('"') && trimmed.endsWith('"')) ||
    (trimmed.startsWith('{') && trimmed.endsWith('}')) ||
    (trimmed.startsWith('[') && trimmed.endsWith(']'))
  ) {
    try {
      return JSON.parse(trimmed);
    } catch {
      return val;
    }
  }
  return val;
}

function normalizeToolInput(rawArgs: unknown): Record<string, unknown> | undefined {
  const unwrapped = unwrapJsonString(rawArgs);
  if (!unwrapped || typeof unwrapped !== 'object' || Array.isArray(unwrapped)) {
    return undefined;
  }
  const out: Record<string, unknown> = {};
  for (const [k, v] of Object.entries(unwrapped as Record<string, unknown>)) {
    out[k] = unwrapJsonString(v);
  }
  return out;
}

function summarizeAgyToolCall(name: string, input?: Record<string, unknown>): string {
  if (!input) return name;

  const cmd =
    typeof input.CommandLine === 'string'
      ? input.CommandLine
      : typeof input.command === 'string'
        ? input.command
        : undefined;
  if (cmd) {
    const clean = cmd.replace(/\s+/g, ' ').trim();
    const short = clean.length > 64 ? `${clean.slice(0, 61)}...` : clean;
    return `${name}: ${short}`;
  }

  const targetPath =
    typeof input.Path === 'string'
      ? input.Path
      : typeof input.TargetFile === 'string'
        ? input.TargetFile
        : typeof input.DirectoryPath === 'string'
          ? input.DirectoryPath
          : typeof input.SearchPath === 'string'
            ? input.SearchPath
            : typeof input.path === 'string'
              ? input.path
              : typeof input.file_path === 'string'
                ? input.file_path
                : undefined;
  if (targetPath) {
    return `${name} ${path.basename(targetPath)}`;
  }

  const query = typeof input.Query === 'string' ? input.Query : typeof input.query === 'string' ? input.query : undefined;
  if (query) {
    const short = query.length > 60 ? `${query.slice(0, 57)}...` : query;
    return `${name}: ${short}`;
  }

  return name;
}

function extractPathsFromText(text: string): string[] {
  const results: string[] = [];
  const regex = /(?:^|[\s"'=:])(\/[^\s"'`;|&<>]+)/g;
  let match: RegExpExecArray | null;
  while ((match = regex.exec(text)) !== null) {
    const p = match[1].replace(/[),.:]+$/, '');
    if (p.length > 1) {
      results.push(p);
    }
  }
  return results;
}

function extractActiveWorkspacePaths(content: string): string[] {
  const results: string[] = [];
  const blockMatch = /Active Workspaces?:\s*\n((?:\s*-\s+[^\n]+\n?)+)/i.exec(content);
  if (!blockMatch) return results;
  for (const line of blockMatch[1].split(/\r?\n/)) {
    const m = /^\s*-\s+(.+)$/.exec(line);
    if (m) {
      const candidate = m[1].trim();
      if (candidate.startsWith('/')) {
        results.push(candidate);
      }
    }
  }
  return results;
}

function collectToolPathCandidates(input: Record<string, unknown> | undefined, out: string[]): void {
  if (!input) return;
  for (const key of ['Cwd', 'cwd', 'DirectoryPath', 'SearchPath', 'Path', 'TargetFile', 'file_path', 'path']) {
    const val = input[key];
    if (typeof val === 'string' && val.startsWith('/')) {
      out.push(val);
    }
  }
  for (const key of ['CommandLine', 'command']) {
    const val = input[key];
    if (typeof val === 'string') {
      out.push(...extractPathsFromText(val));
    }
  }
}

function isIgnoredSystemPath(target: string): boolean {
  return (
    target.includes(`${path.sep}.gemini${path.sep}`) ||
    target.endsWith(`${path.sep}.gemini`) ||
    target.startsWith('/dev/') ||
    target.startsWith('/proc/') ||
    target.startsWith('/sys/') ||
    target.startsWith('/usr/') ||
    target.startsWith('/bin/') ||
    target.startsWith('/sbin/')
  );
}

function findGitRoot(startDir: string): string | null {
  const home = os.homedir();
  let cur = startDir;
  while (cur && cur !== path.dirname(cur)) {
    if (cur === '/' || cur === home) break;
    if (fs.existsSync(path.join(cur, '.git'))) {
      return cur;
    }
    cur = path.dirname(cur);
  }
  return null;
}

function inferCwdFromCandidates(workspaceCandidates: string[], toolPaths: string[]): string | null {
  for (const raw of workspaceCandidates) {
    if (!raw || isIgnoredSystemPath(raw)) continue;
    try {
      if (fs.existsSync(raw) && fs.statSync(raw).isDirectory()) {
        return raw;
      }
    } catch {
      // ignore
    }
  }

  let fallbackDir: string | null = null;
  const home = os.homedir();

  for (const raw of toolPaths) {
    if (!raw || isIgnoredSystemPath(raw)) continue;
    try {
      if (!fs.existsSync(raw)) continue;
      const stat = fs.statSync(raw);
      const dir = stat.isDirectory() ? raw : path.dirname(raw);
      if (dir === '/' || dir === home || isIgnoredSystemPath(dir)) continue;

      const gitRoot = findGitRoot(dir);
      if (gitRoot) {
        return gitRoot;
      }

      if (!fallbackDir || (dir.startsWith(home) && !fallbackDir.startsWith(home))) {
        fallbackDir = dir;
      }
    } catch {
      // ignore
    }
  }

  return fallbackDir;
}

function deriveTitleFromPrompt(text: string): string {
  const firstLine = text.split(/\r?\n/)[0]?.trim() ?? '';
  if (!firstLine) return 'Gemini Session';
  return firstLine.length <= 60 ? firstLine : `${firstLine.slice(0, 57)}...`;
}

function isAgyAutoEditTool(toolCall: Record<string, unknown>, toolName: string): boolean {
  const kind = typeof toolCall.kind === 'string' ? toolCall.kind.toLowerCase() : '';
  const name = toolName.toLowerCase();
  if (
    kind === 'execute' ||
    kind === 'command' ||
    /\b(exec|execute|shell|bash|command|run_command|terminal)\b/.test(`${kind} ${name}`)
  ) {
    return false;
  }
  if (['edit', 'read', 'write', 'search', 'fetch', 'think'].includes(kind)) {
    return true;
  }
  return /\b(edit|write|read|view|replace|search|grep|glob|find|list|ls|notebook)\b/.test(name);
}

function pickAgyAllowOptionId(
  options: Array<Record<string, unknown>>,
  preferAlways: boolean,
): string {
  if (preferAlways) {
    const alwaysOpt = options.find(
      (opt) => opt.kind === 'allow_always' || opt.optionId === 'allow_always',
    );
    if (typeof alwaysOpt?.optionId === 'string') return alwaysOpt.optionId;
  }
  const allowOpt = options.find((opt) => String(opt.kind ?? '').includes('allow')) ?? options[0];
  return typeof allowOpt?.optionId === 'string' ? allowOpt.optionId : 'allow_once';
}

export class AgyAdapter implements AgentAdapter {
  readonly kind = 'agy' as const;

  private readonly sessions = new Map<string, AgySessionState>();
  private readonly pendingApprovals = new Map<string, PendingAgyApproval>();
  private readonly listeners = new Set<BridgeEventListener>();
  private brainRescanTimer: ReturnType<typeof setInterval> | null = null;

  onEvent(listener: BridgeEventListener): () => void {
    this.listeners.add(listener);
    return () => {
      this.listeners.delete(listener);
    };
  }

  private emit(event: Parameters<BridgeEventListener>[0]): void {
    for (const listener of this.listeners) {
      try {
        listener(event);
      } catch {
        // ignore
      }
    }
  }

  async start(): Promise<void> {
    const hasCustomBrainDirs = Boolean(process.env.AETHER_GEMINI_BRAIN_DIRS?.trim());
    if (process.env.AETHER_DISABLE_CLI_DISCOVERY === '1' && !hasCustomBrainDirs) {
      return;
    }
    await this.discoverConversations();
    this.brainRescanTimer = setInterval(
      () => { void this.scanBrainDirs().then(() => this.peekAllTranscriptMetadata()); },
      15_000,
    );
  }

  async stop(): Promise<void> {
    if (this.brainRescanTimer !== null) {
      clearInterval(this.brainRescanTimer);
      this.brainRescanTimer = null;
    }
    for (const [id, entry] of this.pendingApprovals.entries()) {
      entry.resolve('deny');
      this.pendingApprovals.delete(id);
    }
    for (const state of this.sessions.values()) {
      state.client?.stop();
      state.client = undefined;
    }
  }

  private findTranscriptPath(rawId: string): string | null {
    for (const dir of getBrainDirs()) {
      const candidate = path.join(dir, rawId, '.system_generated', 'logs', 'transcript.jsonl');
      if (fs.existsSync(candidate)) {
        return candidate;
      }
    }
    return null;
  }

  private async discoverConversations(): Promise<void> {
    if (process.env.AETHER_DISABLE_CLI_DISCOVERY !== '1') {
      const bin = process.env.AETHER_AGY_BIN?.trim() || 'agy';
      try {
        const { stdout } = await execFileAsync(
          bin,
          ['conversations', 'list', '--limit', '0', '--sort', 'age'],
          { timeout: 3000 },
        );
        this.parseConversationsList(stdout);
      } catch {
        try {
          const { stdout } = await execFileAsync(bin, ['conversations', 'list'], {
            timeout: 3000,
          });
          this.parseConversationsList(stdout);
        } catch {
          // Graceful no-op if agy is unavailable or times out
        }
      }
    }

    await this.scanBrainDirs();

    // Fast header-only peek (<=16KB) for cwd and untitled fallback
    await Promise.all(
      Array.from(this.sessions.values()).map((state) => this.peekTranscriptMetadata(state)),
    );
  }

  private async scanBrainDirs(): Promise<void> {
    for (const dir of getBrainDirs()) {
      let entries: fs.Dirent[];
      try {
        entries = await fsp.readdir(dir, { withFileTypes: true });
      } catch {
        continue;
      }

      await Promise.all(
        entries.map(async (entry) => {
          if (!entry.isDirectory() || !UUID_DIR_REGEX.test(entry.name)) return;
          const rawId = entry.name;
          const sessionId = `agy:${rawId}`;
          if (this.sessions.has(sessionId)) return;

          const transcriptPath = path.join(dir, rawId, '.system_generated', 'logs', 'transcript.jsonl');
          let stat: fs.Stats;
          try {
            stat = await fsp.stat(transcriptPath);
          } catch {
            return;
          }
          if (!stat.isFile()) return;

          const state: AgySessionState = {
            rawId,
            sessionId,
            title: 'Gemini Session',
            cwd: os.homedir(),
            status: 'idle',
            accessMode: 'ask',
            updatedAt: new Date(stat.mtimeMs).toISOString(),
            diskMessages: [],
            liveMessages: [],
            transcriptPath,
            hasDiscoveredTranscript: true,
            pendingApproval: null,
            activeStreamText: '',
          };
          this.sessions.set(sessionId, state);
          this.emit({ type: 'session.updated', session: this.buildSummary(state) });
        }),
      );
    }
  }

  private async peekAllTranscriptMetadata(): Promise<void> {
    await Promise.all(
      Array.from(this.sessions.values()).map((state) => this.peekTranscriptMetadata(state)),
    );
  }

  private async peekTranscriptMetadata(state: AgySessionState): Promise<void> {
    const transcriptPath = state.transcriptPath ?? this.findTranscriptPath(state.rawId);
    if (!transcriptPath) return;
    state.transcriptPath = transcriptPath;
    state.hasDiscoveredTranscript = true;

    let chunk = '';
    try {
      const handle = await fsp.open(transcriptPath, 'r');
      try {
        const buf = Buffer.alloc(HEADER_PEEK_BYTES);
        const { bytesRead } = await handle.read(buf, 0, HEADER_PEEK_BYTES, 0);
        chunk = buf.subarray(0, bytesRead).toString('utf8');
      } finally {
        await handle.close();
      }
    } catch {
      return;
    }

    const workspaceCandidates: string[] = [];
    const toolPaths: string[] = [];
    let firstTitle: string | null = null;

    for (const rawLine of chunk.split(/\r?\n/)) {
      const line = rawLine.trim();
      if (!line) continue;
      let obj: Record<string, unknown>;
      try {
        obj = JSON.parse(line) as Record<string, unknown>;
      } catch {
        continue;
      }

      if (typeof obj.content === 'string') {
        workspaceCandidates.push(...extractActiveWorkspacePaths(obj.content));
      }

      if (
        !firstTitle &&
        obj.type === 'USER_INPUT' &&
        (obj.source === 'USER_EXPLICIT' || !obj.source) &&
        typeof obj.content === 'string'
      ) {
        const cleaned = sanitizeTranscriptText(obj.content);
        if (cleaned) {
          firstTitle = deriveTitleFromPrompt(cleaned);
        }
      }

      if (obj.type === 'PLANNER_RESPONSE' && Array.isArray(obj.tool_calls)) {
        for (const tc of obj.tool_calls) {
          if (!tc || typeof tc !== 'object') continue;
          const record = tc as Record<string, unknown>;
          const input = normalizeToolInput(record.arguments ?? record.args);
          collectToolPathCandidates(input, toolPaths);
        }
      }
    }

    if (firstTitle && (state.title === 'Gemini Session' || state.title === '(untitled)')) {
      state.title = firstTitle;
    }

    const inferredCwd = inferCwdFromCandidates(workspaceCandidates, toolPaths);
    if (inferredCwd) {
      state.cwd = inferredCwd;
    }
  }

  private parseConversationsList(output: string): void {
    const lineRegex =
      /^([0-9a-f-]{36})\s+\S+\s+\S+\s+(\d{4}-\d{2}-\d{2}\s+\d{2}:\d{2})\s+(idle|active|running)\s+(.*)$/i;

    for (const rawLine of output.split(/\r?\n/)) {
      const match = lineRegex.exec(rawLine.trim());
      if (!match) continue;

      const rawId = match[1];
      const datePart = match[2];
      const statusStr = match[3].toLowerCase();
      const rawTitle = match[4].trim();
      const title = !rawTitle || rawTitle === '(untitled)' ? 'Gemini Session' : rawTitle;

      const sessionId = `agy:${rawId}`;
      if (this.sessions.has(sessionId)) continue;

      let updatedAt = new Date().toISOString();
      const parsedDate = new Date(`${datePart.replace(' ', 'T')}:00`);
      if (!Number.isNaN(parsedDate.getTime())) {
        updatedAt = parsedDate.toISOString();
      }

      const status: SessionStatus =
        statusStr === 'active' || statusStr === 'running' ? 'running' : 'idle';

      const transcriptPath = this.findTranscriptPath(rawId) ?? undefined;

      this.sessions.set(sessionId, {
        rawId,
        sessionId,
        title,
        cwd: os.homedir(),
        status,
        accessMode: 'ask',
        updatedAt,
        diskMessages: [],
        liveMessages: [],
        transcriptPath,
        hasDiscoveredTranscript: Boolean(transcriptPath),
        pendingApproval: null,
        activeStreamText: '',
      });
    }
  }

  private async loadTranscriptFromDisk(state: AgySessionState): Promise<void> {
    const transcriptPath = state.transcriptPath ?? this.findTranscriptPath(state.rawId);
    if (!transcriptPath) return;

    let stat: fs.Stats;
    try {
      stat = await fsp.stat(transcriptPath);
    } catch {
      return;
    }
    if (!stat.isFile()) return;

    if (
      state.transcriptPath === transcriptPath &&
      state.transcriptMtimeMs === stat.mtimeMs &&
      state.transcriptSize === stat.size
    ) {
      return;
    }

    let raw: string;
    try {
      raw = await fsp.readFile(transcriptPath, 'utf8');
    } catch {
      return;
    }

    const parsed: ChatMessage[] = [];
    const workspaceCandidates: string[] = [];
    const toolPaths: string[] = [];

    const lines = raw.split(/\r?\n/);
    for (let lineIdx = 0; lineIdx < lines.length; lineIdx++) {
      const line = lines[lineIdx].trim();
      if (!line) continue;

      let obj: Record<string, unknown>;
      try {
        obj = JSON.parse(line) as Record<string, unknown>;
      } catch {
        continue;
      }

      const type = typeof obj.type === 'string' ? obj.type : '';
      const stepId =
        typeof obj.step_index === 'number' || typeof obj.step_index === 'string'
          ? String(obj.step_index)
          : String(lineIdx);
      const timestamp =
        typeof obj.created_at === 'string' && obj.created_at ? obj.created_at : state.updatedAt;

      if (typeof obj.content === 'string') {
        workspaceCandidates.push(...extractActiveWorkspacePaths(obj.content));
      }

      if (type === 'USER_INPUT') {
        const source = typeof obj.source === 'string' ? obj.source : '';
        if (source && source !== 'USER_EXPLICIT') continue;
        if (typeof obj.content !== 'string') continue;

        const text = sanitizeTranscriptText(obj.content);
        if (!text) continue;

        if (state.title === 'Gemini Session' || state.title === '(untitled)') {
          state.title = deriveTitleFromPrompt(text);
        }

        parsed.push({
          id: `agy-disk-user:${stepId}`,
          sessionId: state.sessionId,
          role: 'user',
          text,
          timestamp,
        });
        continue;
      }

      if (type === 'PLANNER_RESPONSE') {
        if (Array.isArray(obj.tool_calls)) {
          for (let i = 0; i < obj.tool_calls.length; i++) {
            const tc = obj.tool_calls[i];
            if (!tc || typeof tc !== 'object') continue;
            const record = tc as Record<string, unknown>;
            const toolName = typeof record.name === 'string' ? record.name : '';
            if (!toolName || IGNORED_TOOL_NAMES.has(toolName)) continue;

            const toolInput = normalizeToolInput(record.arguments ?? record.args);
            collectToolPathCandidates(toolInput, toolPaths);

            parsed.push({
              id: `agy-disk-tool:${stepId}:${i}`,
              sessionId: state.sessionId,
              role: 'tool',
              toolName,
              toolInput,
              text: summarizeAgyToolCall(toolName, toolInput),
              timestamp,
            });
          }
        }

        if (typeof obj.content === 'string') {
          const text = sanitizeTranscriptText(obj.content);
          if (text) {
            parsed.push({
              id: `agy-disk-asst:${stepId}`,
              sessionId: state.sessionId,
              role: 'assistant',
              text,
              timestamp,
            });
          }
        }
      }
      // Ignore GENERIC raw tool dumps, SYSTEM_MESSAGE, and internal thinking fields.
    }

    state.diskMessages = parsed;
    state.transcriptPath = transcriptPath;
    state.transcriptMtimeMs = stat.mtimeMs;
    state.transcriptSize = stat.size;
    state.hasDiscoveredTranscript = true;

    const inferredCwd = inferCwdFromCandidates(workspaceCandidates, toolPaths);
    if (inferredCwd) {
      state.cwd = inferredCwd;
    }
  }

  private getMergedMessages(state: AgySessionState): ChatMessage[] {
    if (state.diskMessages.length === 0) {
      return [...state.liveMessages];
    }
    if (state.liveMessages.length === 0) {
      return [...state.diskMessages];
    }

    const merged = [...state.diskMessages];
    let diskCursor = 0;

    for (const liveMsg of state.liveMessages) {
      const liveNorm = liveMsg.text.trim();
      let matchedIdx = -1;

      if (liveMsg.role === 'user' || liveMsg.role === 'assistant') {
        const liveTs = new Date(liveMsg.timestamp).getTime();
        for (let i = diskCursor; i < state.diskMessages.length; i++) {
          const diskMsg = state.diskMessages[i];
          if (diskMsg.role !== liveMsg.role) continue;
          const diskTs = new Date(diskMsg.timestamp).getTime();
          if (
            diskMsg.text.trim() === liveNorm &&
            (Number.isNaN(liveTs) || Number.isNaN(diskTs) || diskTs >= liveTs - 15_000)
          ) {
            matchedIdx = i;
            break;
          }
        }
      }

      if (matchedIdx !== -1) {
        diskCursor = matchedIdx + 1;
      } else {
        merged.push(liveMsg);
      }
    }

    return merged;
  }

  private buildSummary(state: AgySessionState): SessionSummary {
    const messages = this.getMergedMessages(state);
    const lastMsg = messages[messages.length - 1];
    const lastPreview = lastMsg ? lastMsg.text.replace(/\s+/g, ' ').trim().slice(0, 120) : undefined;
    return {
      id: state.sessionId,
      agent: 'agy',
      origin: 'acp',
      title: state.title,
      cwd: state.cwd,
      status: state.pendingApproval ? 'needs_approval' : state.status,
      accessMode: state.accessMode,
      updatedAt: state.updatedAt,
      lastPreview,
      pendingApproval: state.pendingApproval,
      diffStats: null,
    };
  }

  getSessions(): SessionSummary[] {
    return Array.from(this.sessions.values()).map((s) => this.buildSummary(s));
  }

  getSession(sessionId: string): SessionSummary | undefined {
    const state = this.sessions.get(sessionId);
    return state ? this.buildSummary(state) : undefined;
  }

  async getMessages(sessionId: string): Promise<ChatMessage[]> {
    const state = this.sessions.get(sessionId);
    if (!state) return [];
    await this.loadTranscriptFromDisk(state);
    return this.getMergedMessages(state);
  }

  setAccessMode(sessionId: string, accessMode: AccessMode): SessionSummary | undefined {
    const state = this.sessions.get(sessionId);
    if (!state) return undefined;

    state.accessMode = accessMode;
    state.updatedAt = new Date().toISOString();

    if (accessMode === 'full_auto' && state.pendingApproval) {
      this.resolveApproval(state.pendingApproval.id, 'allow');
      return this.buildSummary(state);
    }

    const summary = this.buildSummary(state);
    this.emit({ type: 'session.updated', session: summary });
    return summary;
  }

  private async ensureClient(state: AgySessionState): Promise<StdioJsonRpcClient> {
    if (state.client) return state.client;

    const bin = process.env.AETHER_AGY_BIN?.trim() || 'agy';
    const safeCwd = state.cwd && fs.existsSync(state.cwd) ? state.cwd : os.homedir();
    const acpArgs = ['acp', '--stdio', '--add-dir', safeCwd];
    if (state.accessMode === 'full_auto') {
      acpArgs.push('--dangerously-skip-permissions');
    }
    const client = new StdioJsonRpcClient(bin, acpArgs, safeCwd);

    client.onNotification((method, params) => {
      if (method === 'session/update') {
        this.handleSessionUpdate(state, params);
      }
    });

    client.onRequest((rpcId, method, params) => {
      if (method === 'session/request_permission') {
        void this.handlePermissionRequest(state, client, rpcId, params);
      } else {
        client.respond(rpcId, {});
      }
    });

    client.onClose(() => {
      state.client = undefined;
      if (state.status === 'running') {
        state.status = 'idle';
        state.updatedAt = new Date().toISOString();
        this.emit({ type: 'session.updated', session: this.buildSummary(state) });
      }
    });

    await client.start();
    await client.request('initialize', {
      protocolVersion: 1,
      clientCapabilities: {},
    });

    const hasTranscript = Boolean(
      state.hasDiscoveredTranscript || this.findTranscriptPath(state.rawId),
    );

    if (hasTranscript) {
      state.suppressUpdates = true;
      try {
        const loadRes = await client.request<{ sessionId?: string }>(
          'session/load',
          {
            sessionId: state.rawId,
            cwd: safeCwd,
            mcpServers: [],
          },
          15_000,
        );
        state.acpSessionId = loadRes?.sessionId || state.rawId;
      } catch {
        const newRes = await client.request<{ sessionId?: string }>('session/new', {
          cwd: safeCwd,
          mcpServers: [],
        });
        state.acpSessionId = newRes?.sessionId || state.rawId;
      } finally {
        state.suppressUpdates = false;
        state.activeStreamMsgId = undefined;
        state.activeStreamText = '';
      }
    } else {
      const newRes = await client.request<{ sessionId?: string }>('session/new', {
        cwd: safeCwd,
        mcpServers: [],
      });
      state.acpSessionId = newRes?.sessionId || state.rawId;
    }

    state.client = client;
    return client;
  }

  private handleSessionUpdate(state: AgySessionState, params: Record<string, unknown>): void {
    if (state.suppressUpdates) return;

    const update =
      params.update && typeof params.update === 'object'
        ? (params.update as Record<string, unknown>)
        : params;
    const kind = typeof update.sessionUpdate === 'string' ? update.sessionUpdate : '';

    if (kind === 'agent_message_chunk') {
      const content =
        update.content && typeof update.content === 'object'
          ? (update.content as Record<string, unknown>)
          : null;
      const text = content && typeof content.text === 'string' ? content.text : '';
      if (!text) return;

      if (!state.activeStreamMsgId) {
        state.activeStreamMsgId = `agy-msg:${crypto.randomUUID()}`;
        state.activeStreamText = '';
      }
      state.activeStreamText += text;
      state.updatedAt = new Date().toISOString();

      this.emit({
        type: 'message.delta',
        sessionId: state.sessionId,
        messageId: state.activeStreamMsgId,
        delta: text,
      });
    } else if (kind === 'tool_call') {
      this.flushActiveStream(state);
      const toolName =
        typeof update.title === 'string'
          ? update.title
          : typeof update.kind === 'string'
            ? update.kind
            : 'Tool';
      if (IGNORED_TOOL_NAMES.has(toolName)) return;

      const msg: ChatMessage = {
        id: `agy-tool:${crypto.randomUUID()}`,
        sessionId: state.sessionId,
        role: 'tool',
        toolName,
        toolInput: update,
        text: toolName,
        timestamp: new Date().toISOString(),
      };
      state.liveMessages.push(msg);
      state.updatedAt = msg.timestamp;
      this.emit({ type: 'message.append', sessionId: state.sessionId, message: msg });
      this.emit({ type: 'session.updated', session: this.buildSummary(state) });
    }
  }

  private flushActiveStream(state: AgySessionState): void {
    if (!state.activeStreamMsgId || !state.activeStreamText) return;
    const sanitized = sanitizeTranscriptText(state.activeStreamText);
    const msgId = state.activeStreamMsgId;
    state.activeStreamMsgId = undefined;
    state.activeStreamText = '';
    if (!sanitized) return;

    const msg: ChatMessage = {
      id: msgId,
      sessionId: state.sessionId,
      role: 'assistant',
      text: sanitized,
      timestamp: new Date().toISOString(),
    };
    state.liveMessages.push(msg);
    this.emit({ type: 'message.append', sessionId: state.sessionId, message: msg });
  }

  private async handlePermissionRequest(
    state: AgySessionState,
    client: StdioJsonRpcClient,
    rpcId: number | string,
    params: Record<string, unknown>,
  ): Promise<void> {
    const toolCall =
      params.toolCall && typeof params.toolCall === 'object'
        ? (params.toolCall as Record<string, unknown>)
        : {};
    const options = Array.isArray(params.options)
      ? (params.options as Array<Record<string, unknown>>)
      : [];

    const toolName =
      typeof toolCall.title === 'string'
        ? toolCall.title
        : typeof toolCall.kind === 'string'
          ? toolCall.kind
          : 'ACP Tool';

    if (
      state.accessMode === 'full_auto' ||
      (state.accessMode === 'auto_edit' && isAgyAutoEditTool(toolCall, toolName))
    ) {
      const optionId = pickAgyAllowOptionId(options, state.accessMode === 'full_auto');
      client.respond(rpcId, {
        outcome: {
          outcome: 'selected',
          optionId,
        },
      });
      return;
    }

    const commandOrDetail =
      typeof toolCall.rawInput === 'string'
        ? toolCall.rawInput
        : JSON.stringify(toolCall.rawInput ?? toolCall, null, 2);

    const approval: ApprovalRequest = {
      id: crypto.randomUUID(),
      sessionId: state.sessionId,
      agent: 'agy',
      toolName,
      summary: `Approve ${toolName}`,
      commandOrDetail,
      cwd: state.cwd,
      createdAt: new Date().toISOString(),
    };

    state.pendingApproval = approval;
    state.status = 'needs_approval';
    state.updatedAt = approval.createdAt;
    this.emit({ type: 'approval.requested', approval });
    this.emit({ type: 'session.updated', session: this.buildSummary(state) });

    const decision = await new Promise<ApprovalDecision>((resolve) => {
      this.pendingApprovals.set(approval.id, {
        sessionId: state.sessionId,
        resolve,
      });
    });

    const resolvedDecision: 'allow' | 'deny' = decision === 'deny' ? 'deny' : 'allow';
    if (decision === 'allow_session') {
      state.accessMode = 'full_auto';
    }
    state.pendingApproval = null;
    state.status = 'running';
    state.updatedAt = new Date().toISOString();
    this.emit({
      type: 'approval.resolved',
      approvalId: approval.id,
      sessionId: state.sessionId,
      decision: resolvedDecision,
    });
    this.emit({ type: 'session.updated', session: this.buildSummary(state) });

    if (resolvedDecision === 'allow') {
      const optionId = pickAgyAllowOptionId(options, decision === 'allow_session');
      client.respond(rpcId, {
        outcome: {
          outcome: 'selected',
          optionId,
        },
      });
    } else {
      client.respond(rpcId, {
        outcome: {
          outcome: 'cancelled',
        },
      });
    }
  }

  resolveApproval(approvalId: string, decision: ApprovalDecision): boolean {
    const pending = this.pendingApprovals.get(approvalId);
    if (!pending) return false;
    this.pendingApprovals.delete(approvalId);
    pending.resolve(decision);
    return true;
  }

  async sendPrompt(sessionId: string, prompt: string): Promise<ChatMessage | void> {
    const state = this.sessions.get(sessionId);
    if (!state) {
      throw new Error(`Gemini session not found: ${sessionId}`);
    }

    const trimmed = prompt.trim();
    if (!trimmed) throw new Error('Prompt cannot be empty');

    const userMsg: ChatMessage = {
      id: `agy-user:${crypto.randomUUID()}`,
      sessionId: state.sessionId,
      role: 'user',
      text: trimmed,
      timestamp: new Date().toISOString(),
    };
    state.liveMessages.push(userMsg);
    state.status = 'running';
    state.updatedAt = userMsg.timestamp;

    this.emit({ type: 'message.append', sessionId: state.sessionId, message: userMsg });
    this.emit({ type: 'session.updated', session: this.buildSummary(state) });

    void this.runPromptTurn(state, trimmed);
    return userMsg;
  }

  private async runPromptTurn(state: AgySessionState, prompt: string): Promise<void> {
    try {
      const client = await this.ensureClient(state);
      await client.request(
        'session/prompt',
        {
          sessionId: state.acpSessionId ?? state.rawId,
          prompt: [{ type: 'text', text: prompt }],
        },
        120_000,
      );
      this.flushActiveStream(state);
      state.status = 'idle';
      state.updatedAt = new Date().toISOString();
      this.emit({ type: 'session.updated', session: this.buildSummary(state) });
    } catch (err) {
      this.flushActiveStream(state);
      state.status = 'error';
      const errMsg: ChatMessage = {
        id: `agy-err:${crypto.randomUUID()}`,
        sessionId: state.sessionId,
        role: 'system',
        text: `Gemini ACP error: ${err instanceof Error ? err.message : String(err)}`,
        timestamp: new Date().toISOString(),
      };
      state.liveMessages.push(errMsg);
      state.updatedAt = errMsg.timestamp;
      this.emit({ type: 'message.append', sessionId: state.sessionId, message: errMsg });
      this.emit({ type: 'session.updated', session: this.buildSummary(state) });
    }
  }

  async launchSession(opts: LaunchSessionOptions): Promise<SessionSummary> {
    const rawId = crypto.randomUUID();
    const sessionId = `agy:${rawId}`;
    const state: AgySessionState = {
      rawId,
      sessionId,
      title: opts.prompt ? deriveTitleFromPrompt(opts.prompt.trim()) : path.basename(opts.cwd) || 'Gemini',
      cwd: opts.cwd,
      status: opts.prompt?.trim() ? 'running' : 'idle',
      accessMode: opts.accessMode ?? 'auto_edit',
      updatedAt: new Date().toISOString(),
      diskMessages: [],
      liveMessages: [],
      hasDiscoveredTranscript: false,
      pendingApproval: null,
      activeStreamText: '',
    };
    this.sessions.set(sessionId, state);

    const summary = this.buildSummary(state);
    this.emit({ type: 'session.updated', session: summary });

    if (opts.prompt && opts.prompt.trim()) {
      await this.sendPrompt(sessionId, opts.prompt);
    }

    return this.buildSummary(state);
  }

  async cancelSession(sessionId: string): Promise<void> {
    const state = this.sessions.get(sessionId);
    if (!state) return;
    if (state.client && state.acpSessionId) {
      state.client.notify('session/cancel', { sessionId: state.acpSessionId });
    }
    state.status = 'idle';
    state.updatedAt = new Date().toISOString();
    this.emit({ type: 'session.updated', session: this.buildSummary(state) });
  }
}
