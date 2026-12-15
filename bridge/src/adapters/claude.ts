import { type ChildProcessWithoutNullStreams, spawn } from 'node:child_process';
import crypto from 'node:crypto';
import fs from 'node:fs';
import fsp from 'node:fs/promises';
import os from 'node:os';
import path from 'node:path';
import chokidar, { type FSWatcher } from 'chokidar';
import type {
  AccessMode,
  ApprovalDecision,
  ApprovalRequest,
  BridgeEventListener,
  ChatMessage,
  ClaudePermissionHookPayload,
  ClaudeStopHookPayload,
  SessionOrigin,
  SessionStatus,
  SessionSummary,
} from '../types.js';
import type { AgentAdapter, LaunchSessionOptions } from './base.js';
import { sanitizeTranscriptText } from '../sanitize.js';

const ACTIVE_WRITE_WINDOW_MS = 15_000;
const DEFAULT_APPROVAL_TIMEOUT_MS = 110_000;
const CLAUDE_AUTO_EDIT_TOOLS = new Set([
  'Edit',
  'Write',
  'MultiEdit',
  'NotebookEdit',
  'Read',
  'Glob',
  'Grep',
  'LS',
]);

interface QueuedPrompt {
  messageId: string;
  prompt: string;
}

interface PendingApprovalEntry {
  approval: ApprovalRequest;
  resolve: (result: Record<string, unknown>) => void;
  timer: NodeJS.Timeout;
}

interface ActiveRun {
  child: ChildProcessWithoutNullStreams;
  cancelled: boolean;
}

interface ClaudeSessionState {
  rawId: string;
  sessionId: string;
  filePath: string | null;
  lastParsedOffset: number;
  fileMtimeMs: number;
  cwd: string;
  origin: SessionOrigin;
  accessMode: AccessMode;
  customTitle?: string;
  aiTitle?: string;
  firstUserPrompt?: string;
  titleOverride?: string;
  lastStopReason?: string;
  updatedAt: string;
  messages: ChatMessage[];
  seenMessageIds: Set<string>;
  recentSentUserPrompts: Array<{ text: string; ts: number }>;
  pendingApproval: ApprovalRequest | null;
  promptQueue: QueuedPrompt[];
  statusOverride?: SessionStatus;
  hasPersistedSession: boolean;
}

function getProjectsDir(): string {
  const override = process.env.CLAUDE_PROJECTS_DIR?.trim();
  if (override) {
    return path.resolve(override);
  }
  return path.join(os.homedir(), '.claude', 'projects');
}

function getApprovalTimeoutMs(): number {
  const raw = process.env.AETHER_APPROVAL_TIMEOUT_MS;
  if (raw) {
    const parsed = Number.parseInt(raw, 10);
    if (Number.isFinite(parsed) && parsed > 0) return parsed;
  }
  return DEFAULT_APPROVAL_TIMEOUT_MS;
}

function makePreview(text: string): string {
  const sanitized = sanitizeTranscriptText(text);
  const singleLine = sanitized.replace(/\s+/g, ' ').trim();
  if (singleLine.length <= 120) return singleLine;
  return `${singleLine.slice(0, 117)}...`;
}

function sanitizeTitlePrompt(text: string): string {
  const stripped = sanitizeTranscriptText(text);
  const firstLine = stripped.split(/\r?\n/)[0]?.trim() ?? '';
  if (!firstLine) return '';
  if (firstLine.length <= 60) return firstLine;
  return `${firstLine.slice(0, 57)}...`;
}

function decodeFolderFallback(folderName: string): string {
  if (folderName.startsWith('-')) {
    return folderName.replace(/^-/, '/').replace(/-/g, '/');
  }
  return folderName;
}

export function summarizeToolCall(
  toolName: string,
  input?: Record<string, unknown>,
  cwd?: string,
): string {
  const folder = cwd ? path.basename(cwd) : '';
  if (!input) {
    return folder ? `${toolName} in ${folder}` : `Approve ${toolName}`;
  }

  if (toolName === 'Bash' && typeof input.command === 'string') {
    const cmd = input.command.replace(/\s+/g, ' ').trim();
    const shortCmd = cmd.length > 64 ? `${cmd.slice(0, 61)}...` : cmd;
    return folder ? `Run ${shortCmd} in ${folder}` : `Run ${shortCmd}`;
  }

  const filePath =
    typeof input.file_path === 'string'
      ? input.file_path
      : typeof input.path === 'string'
        ? input.path
        : undefined;
  if (filePath) {
    return `${toolName} ${path.basename(filePath)}`;
  }

  return folder ? `${toolName} in ${folder}` : `Approve ${toolName}`;
}

export function formatToolCommandOrDetail(
  toolName: string,
  input?: Record<string, unknown>,
): string {
  if (!input) return toolName;
  if (toolName === 'Bash' && typeof input.command === 'string') {
    return input.command;
  }
  if (typeof input.file_path === 'string') {
    if (typeof input.old_string === 'string' || typeof input.new_string === 'string') {
      return `${input.file_path}\n${JSON.stringify(input, null, 2)}`;
    }
    return input.file_path;
  }
  if (typeof input.path === 'string') {
    return input.path;
  }
  return JSON.stringify(input, null, 2);
}

export interface ClaudeAdapterOptions {
  hasConnectedClients?: () => boolean;
}

export class ClaudeAdapter implements AgentAdapter {
  readonly kind = 'claude' as const;

  private readonly sessions = new Map<string, ClaudeSessionState>();
  private readonly fileToSessionId = new Map<string, string>();
  private readonly pendingApprovals = new Map<string, PendingApprovalEntry>();
  private readonly activeRuns = new Map<string, ActiveRun>();
  private readonly listeners = new Set<BridgeEventListener>();
  private watcher: FSWatcher | null = null;
  private projectsDir: string = getProjectsDir();
  private hasConnectedClients: () => boolean;

  constructor(options?: ClaudeAdapterOptions) {
    this.hasConnectedClients = options?.hasConnectedClients ?? (() => true);
  }

  setHasConnectedClients(fn: () => boolean): void {
    this.hasConnectedClients = fn;
  }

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
        // Ignore listener errors
      }
    }
  }

  async start(): Promise<void> {
    this.projectsDir = getProjectsDir();

    if (fs.existsSync(this.projectsDir)) {
      const files = await this.collectJsonlFiles(this.projectsDir);
      await Promise.all(files.map((filePath) => this.ingestFile(filePath, false)));
    }

    this.watcher = chokidar.watch(this.projectsDir, {
      ignoreInitial: true,
      persistent: true,
      ignored: (targetPath: string) => {
        if (targetPath.includes(`${path.sep}subagents${path.sep}`)) return true;
        return false;
      },
    });

    this.watcher.on('add', (filePath) => {
      if (filePath.endsWith('.jsonl')) {
        void this.ingestFile(filePath, true);
      }
    });
    this.watcher.on('change', (filePath) => {
      if (filePath.endsWith('.jsonl')) {
        void this.ingestFile(filePath, true);
      }
    });
    this.watcher.on('error', (err) => {
      console.warn('[aether] Claude watcher warning:', err instanceof Error ? err.message : err);
    });

    await new Promise<void>((resolve) => {
      let done = false;
      const finish = () => {
        if (!done) {
          done = true;
          resolve();
        }
      };
      this.watcher!.once('ready', finish);
      setTimeout(finish, 500);
    });
  }

  async stop(): Promise<void> {
    if (this.watcher) {
      await this.watcher.close();
      this.watcher = null;
    }

    for (const [approvalId, entry] of this.pendingApprovals.entries()) {
      clearTimeout(entry.timer);
      entry.resolve({});
      this.pendingApprovals.delete(approvalId);
    }

    for (const [sessionId, run] of this.activeRuns.entries()) {
      run.cancelled = true;
      try {
        run.child.kill('SIGTERM');
      } catch {
        // ignore
      }
      this.activeRuns.delete(sessionId);
    }
  }

  private async collectJsonlFiles(dir: string): Promise<string[]> {
    const results: string[] = [];
    const walk = async (current: string): Promise<void> => {
      let dirents: fs.Dirent[];
      try {
        dirents = await fsp.readdir(current, { withFileTypes: true });
      } catch {
        return;
      }

      for (const entry of dirents) {
        if (entry.name === 'subagents') continue;
        const full = path.join(current, entry.name);
        if (entry.isDirectory()) {
          await walk(full);
        } else if (entry.isFile() && entry.name.endsWith('.jsonl')) {
          results.push(full);
        }
      }
    };

    await walk(dir);
    return results;
  }

  private getOrCreateState(rawId: string, filePath: string | null): ClaudeSessionState {
    const sessionId = `claude:${rawId}`;
    let state = this.sessions.get(sessionId);
    if (!state) {
      const parentFolder = filePath ? path.basename(path.dirname(filePath)) : '';
      const fallbackCwd = parentFolder ? decodeFolderFallback(parentFolder) : '';
      state = {
        rawId,
        sessionId,
        filePath,
        lastParsedOffset: 0,
        fileMtimeMs: 0,
        cwd: fallbackCwd,
        origin: 'cli',
        accessMode: 'ask',
        updatedAt: new Date().toISOString(),
        messages: [],
        seenMessageIds: new Set<string>(),
        recentSentUserPrompts: [],
        pendingApproval: null,
        promptQueue: [],
        hasPersistedSession: Boolean(filePath),
      };
      this.sessions.set(sessionId, state);
    } else if (filePath && !state.filePath) {
      state.filePath = filePath;
      state.hasPersistedSession = true;
    }
    if (filePath) {
      this.fileToSessionId.set(filePath, sessionId);
    }
    return state;
  }

  async ingestFile(filePath: string, emitUpdates: boolean): Promise<void> {
    let stat: fs.Stats;
    try {
      stat = await fsp.stat(filePath);
    } catch {
      return;
    }
    if (!stat.isFile()) return;

    const fallbackRawId = path.basename(filePath, '.jsonl');
    const existingId = this.fileToSessionId.get(filePath);
    const state = existingId
      ? this.sessions.get(existingId) ?? this.getOrCreateState(fallbackRawId, filePath)
      : this.getOrCreateState(fallbackRawId, filePath);

    state.fileMtimeMs = stat.mtimeMs;
    if (stat.mtimeMs > new Date(state.updatedAt).getTime() || state.messages.length === 0) {
      state.updatedAt = new Date(stat.mtimeMs).toISOString();
    }

    if (stat.size < state.lastParsedOffset) {
      state.lastParsedOffset = 0;
      state.messages = [];
      state.seenMessageIds.clear();
    }

    if (stat.size === state.lastParsedOffset) {
      return;
    }

    const bytesToRead = stat.size - state.lastParsedOffset;
    let chunk: string;
    try {
      const handle = await fsp.open(filePath, 'r');
      try {
        const buf = Buffer.alloc(bytesToRead);
        await handle.read(buf, 0, bytesToRead, state.lastParsedOffset);
        chunk = buf.toString('utf8');
      } finally {
        await handle.close();
      }
    } catch {
      return;
    }

    const lastNewline = chunk.lastIndexOf('\n');
    let processable = chunk;
    if (lastNewline === -1) {
      // Wait for complete line if partially flushed, unless EOF looks like complete JSON
      try {
        JSON.parse(chunk);
        state.lastParsedOffset = stat.size;
      } catch {
        return;
      }
    } else {
      const afterNewline = chunk.slice(lastNewline + 1);
      if (afterNewline.trim().length > 0) {
        try {
          JSON.parse(afterNewline);
          state.lastParsedOffset = stat.size;
        } catch {
          processable = chunk.slice(0, lastNewline + 1);
          state.lastParsedOffset += Buffer.byteLength(processable, 'utf8');
        }
      } else {
        state.lastParsedOffset = stat.size;
      }
    }

    const appendedMessages: ChatMessage[] = [];
    for (const rawLine of processable.split(/\r?\n/)) {
      const line = rawLine.trim();
      if (!line) continue;
      let record: Record<string, unknown>;
      try {
        record = JSON.parse(line) as Record<string, unknown>;
      } catch {
        continue;
      }

      const added = this.applyJsonlRecord(state, record);
      if (added.length > 0) {
        appendedMessages.push(...added);
      }
    }

    if (emitUpdates) {
      for (const msg of appendedMessages) {
        this.emit({
          type: 'message.append',
          sessionId: state.sessionId,
          message: msg,
        });
      }
      this.emit({
        type: 'session.updated',
        session: this.buildSummary(state),
      });
    }
  }

  private applyJsonlRecord(
    state: ClaudeSessionState,
    record: Record<string, unknown>,
  ): ChatMessage[] {
    const added: ChatMessage[] = [];
    const type = typeof record.type === 'string' ? record.type : '';

    if (typeof record.cwd === 'string' && record.cwd.trim()) {
      state.cwd = record.cwd;
    }

    if (typeof record.entrypoint === 'string') {
      state.origin = record.entrypoint.toLowerCase().includes('vscode') ? 'vscode' : 'cli';
    }

    if (typeof record.timestamp === 'string' && record.timestamp) {
      state.updatedAt = record.timestamp;
    }

    if (type === 'ai-title' && typeof record.aiTitle === 'string' && record.aiTitle.trim()) {
      state.aiTitle = record.aiTitle.trim();
      return added;
    }

    if (
      type === 'custom-title' &&
      typeof record.customTitle === 'string' &&
      record.customTitle.trim()
    ) {
      state.customTitle = record.customTitle.trim();
      return added;
    }

    const timestamp =
      typeof record.timestamp === 'string' && record.timestamp
        ? record.timestamp
        : new Date().toISOString();
    const recordId =
      typeof record.uuid === 'string' && record.uuid ? record.uuid : crypto.randomUUID();
    const messageObj =
      record.message && typeof record.message === 'object'
        ? (record.message as Record<string, unknown>)
        : null;

    if (type === 'user' && messageObj) {
      const text = this.extractUserText(messageObj.content);
      if (!text) return added;

      state.lastStopReason = undefined;
      if (!state.firstUserPrompt) {
        const cleaned = sanitizeTitlePrompt(text);
        if (cleaned) state.firstUserPrompt = cleaned;
      }

      // Avoid duplicating a user prompt we just appended via sendPrompt()
      const now = Date.now();
      state.recentSentUserPrompts = state.recentSentUserPrompts.filter(
        (item) => now - item.ts < 15_000,
      );
      const dupIdx = state.recentSentUserPrompts.findIndex((item) => item.text === text);
      if (dupIdx !== -1) {
        state.recentSentUserPrompts.splice(dupIdx, 1);
        return added;
      }

      const msgId = `user:${recordId}`;
      if (!state.seenMessageIds.has(msgId)) {
        state.seenMessageIds.add(msgId);
        const chatMsg: ChatMessage = {
          id: msgId,
          sessionId: state.sessionId,
          role: 'user',
          text,
          timestamp,
        };
        state.messages.push(chatMsg);
        added.push(chatMsg);
      }
      return added;
    }

    if (type === 'assistant' && messageObj) {
      if (typeof messageObj.stop_reason === 'string') {
        state.lastStopReason = messageObj.stop_reason;
      } else if (messageObj.stop_reason === null) {
        state.lastStopReason = undefined;
      }

      const msgBaseId =
        typeof messageObj.id === 'string' && messageObj.id ? messageObj.id : recordId;
      const content = messageObj.content;

      if (typeof content === 'string' && content.trim()) {
        const text = sanitizeTranscriptText(content);
        if (text) {
          const msgId = `assistant:${msgBaseId}:text:0`;
          if (!state.seenMessageIds.has(msgId)) {
            state.seenMessageIds.add(msgId);
            const chatMsg: ChatMessage = {
              id: msgId,
              sessionId: state.sessionId,
              role: 'assistant',
              text,
              timestamp,
            };
            state.messages.push(chatMsg);
            added.push(chatMsg);
          }
        }
        return added;
      }

      if (Array.isArray(content)) {
        for (let idx = 0; idx < content.length; idx++) {
          const block = content[idx];
          if (!block || typeof block !== 'object') continue;
          const b = block as Record<string, unknown>;

          if (b.type === 'text' && typeof b.text === 'string' && b.text.trim()) {
            const text = sanitizeTranscriptText(b.text);
            if (!text) continue;
            const msgId = `assistant:${msgBaseId}:text:${idx}`;
            if (!state.seenMessageIds.has(msgId)) {
              state.seenMessageIds.add(msgId);
              const chatMsg: ChatMessage = {
                id: msgId,
                sessionId: state.sessionId,
                role: 'assistant',
                text,
                timestamp,
              };
              state.messages.push(chatMsg);
              added.push(chatMsg);
            }
          } else if (b.type === 'tool_use' && typeof b.name === 'string') {
            const toolUseId = typeof b.id === 'string' && b.id ? b.id : `${msgBaseId}:tool:${idx}`;
            const msgId = `tool:${toolUseId}`;
            const toolInput =
              b.input && typeof b.input === 'object'
                ? (b.input as Record<string, unknown>)
                : undefined;
            if (!state.seenMessageIds.has(msgId)) {
              state.seenMessageIds.add(msgId);
              const chatMsg: ChatMessage = {
                id: msgId,
                sessionId: state.sessionId,
                role: 'tool',
                toolName: b.name,
                toolInput,
                text: summarizeToolCall(b.name, toolInput, state.cwd),
                timestamp,
              };
              state.messages.push(chatMsg);
              added.push(chatMsg);
            }
          }
        }
      }
    }

    return added;
  }

  private extractUserText(content: unknown): string {
    if (typeof content === 'string') {
      return sanitizeTranscriptText(content);
    }
    if (!Array.isArray(content)) return '';

    const parts: string[] = [];
    for (const block of content) {
      if (!block || typeof block !== 'object') continue;
      const b = block as Record<string, unknown>;
      if (b.type === 'text' && typeof b.text === 'string') {
        const cleaned = sanitizeTranscriptText(b.text);
        if (cleaned) {
          parts.push(cleaned);
        }
      }
    }
    return sanitizeTranscriptText(parts.join('\n'));
  }

  private computeStatus(state: ClaudeSessionState): SessionStatus {
    if (state.pendingApproval) return 'needs_approval';
    if (this.activeRuns.has(state.sessionId)) return 'running';
    if (state.statusOverride) return state.statusOverride;
    if (
      state.fileMtimeMs > 0 &&
      Date.now() - state.fileMtimeMs < ACTIVE_WRITE_WINDOW_MS &&
      state.lastStopReason !== 'end_turn'
    ) {
      return 'running';
    }
    return 'idle';
  }

  private buildSummary(state: ClaudeSessionState): SessionSummary {
    const title =
      state.titleOverride ||
      state.customTitle ||
      state.aiTitle ||
      state.firstUserPrompt ||
      (state.cwd ? path.basename(state.cwd) : state.rawId);

    const lastMsg = state.messages[state.messages.length - 1];
    const lastPreview = lastMsg ? makePreview(lastMsg.text) : undefined;

    return {
      id: state.sessionId,
      agent: 'claude',
      origin: state.origin,
      title: title || 'Claude Session',
      cwd: state.cwd || os.homedir(),
      status: this.computeStatus(state),
      accessMode: state.accessMode,
      updatedAt: state.updatedAt,
      lastPreview,
      pendingApproval: state.pendingApproval,
      diffStats: null,
    };
  }

  getSessions(): SessionSummary[] {
    return Array.from(this.sessions.values()).map((state) => this.buildSummary(state));
  }

  getSession(sessionId: string): SessionSummary | undefined {
    const state = this.sessions.get(sessionId);
    return state ? this.buildSummary(state) : undefined;
  }

  getMessages(sessionId: string): ChatMessage[] {
    const state = this.sessions.get(sessionId);
    return state ? [...state.messages] : [];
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

  /**
   * Handles Claude Code `PermissionRequest` hook POST payload.
   * Blocks until the phone approves/denies or timeout expires.
   */
  async handlePermissionHook(
    payload: ClaudePermissionHookPayload,
  ): Promise<Record<string, unknown>> {
    const rawId = payload.session_id || crypto.randomUUID();
    const state = this.getOrCreateState(rawId, payload.transcript_path ?? null);

    if (payload.cwd) {
      state.cwd = payload.cwd;
    }

    const toolName = payload.tool_name || 'Tool';
    if (
      state.accessMode === 'full_auto' ||
      (state.accessMode === 'auto_edit' && CLAUDE_AUTO_EDIT_TOOLS.has(toolName))
    ) {
      return {
        hookSpecificOutput: {
          hookEventName: 'PermissionRequest',
          decision: {
            behavior: 'allow',
          },
        },
      };
    }

    if (!this.hasConnectedClients()) {
      return {};
    }

    const approval: ApprovalRequest = {
      id: crypto.randomUUID(),
      sessionId: state.sessionId,
      agent: 'claude',
      toolName,
      summary: summarizeToolCall(toolName, payload.tool_input, state.cwd),
      commandOrDetail: formatToolCommandOrDetail(toolName, payload.tool_input),
      cwd: state.cwd || os.homedir(),
      createdAt: new Date().toISOString(),
    };

    state.pendingApproval = approval;
    state.statusOverride = undefined;
    state.updatedAt = approval.createdAt;

    this.emit({ type: 'approval.requested', approval });
    this.emit({ type: 'session.updated', session: this.buildSummary(state) });

    const timeoutMs = getApprovalTimeoutMs();
    return new Promise<Record<string, unknown>>((resolve) => {
      const timer = setTimeout(() => {
        this.expirePendingApproval(approval.id);
      }, timeoutMs);

      this.pendingApprovals.set(approval.id, {
        approval,
        resolve,
        timer,
      });
    });
  }

  private expirePendingApproval(approvalId: string): boolean {
    const entry = this.pendingApprovals.get(approvalId);
    if (!entry) return false;

    clearTimeout(entry.timer);
    this.pendingApprovals.delete(approvalId);

    const state = this.sessions.get(entry.approval.sessionId);
    if (state) {
      if (state.pendingApproval?.id === approvalId) {
        state.pendingApproval = null;
      }
      state.updatedAt = new Date().toISOString();
    }

    this.emit({
      type: 'approval.resolved',
      approvalId,
      sessionId: entry.approval.sessionId,
      decision: 'timeout',
    });
    if (state) {
      this.emit({ type: 'session.updated', session: this.buildSummary(state) });
    }
    entry.resolve({});
    return true;
  }

  /**
   * Immediately releases all waiting permission hooks with `{}` (e.g. when the
   * last phone disconnects) so Claude falls back to its local terminal prompt.
   */
  releasePendingApprovals(): number {
    let released = 0;
    for (const approvalId of Array.from(this.pendingApprovals.keys())) {
      if (this.expirePendingApproval(approvalId)) {
        released += 1;
      }
    }
    return released;
  }

  resolveApproval(approvalId: string, decision: ApprovalDecision): boolean {
    const entry = this.pendingApprovals.get(approvalId);
    if (!entry) return false;

    clearTimeout(entry.timer);
    this.pendingApprovals.delete(approvalId);

    const resolvedDecision: 'allow' | 'deny' = decision === 'deny' ? 'deny' : 'allow';
    const state = this.sessions.get(entry.approval.sessionId);
    if (state) {
      if (decision === 'allow_session') {
        state.accessMode = 'full_auto';
      }
      state.pendingApproval = null;
      state.statusOverride = 'running';
      state.updatedAt = new Date().toISOString();
    }

    this.emit({
      type: 'approval.resolved',
      approvalId,
      sessionId: entry.approval.sessionId,
      decision: resolvedDecision,
    });
    if (state) {
      this.emit({ type: 'session.updated', session: this.buildSummary(state) });
    }

    entry.resolve({
      hookSpecificOutput: {
        hookEventName: 'PermissionRequest',
        decision: {
          behavior: resolvedDecision,
        },
      },
    });
    return true;
  }

  /**
   * Handles Claude Code `Stop` hook POST payload.
   * Pops the next queued prompt if `!stop_hook_active` and returns `{ decision: 'block', reason }`.
   */
  handleStopHook(payload: ClaudeStopHookPayload): Record<string, unknown> {
    if (payload.stop_hook_active) {
      return {};
    }

    const sessionId = `claude:${payload.session_id}`;
    const state = this.sessions.get(sessionId);
    if (!state || state.promptQueue.length === 0) {
      return {};
    }

    const next = state.promptQueue.shift()!;
    const msg = state.messages.find((m) => m.id === next.messageId);
    if (msg) {
      msg.queued = false;
    }
    state.statusOverride = 'running';
    state.updatedAt = new Date().toISOString();

    this.emit({
      type: 'session.updated',
      session: this.buildSummary(state),
    });

    return {
      decision: 'block',
      reason: next.prompt,
    };
  }

  private isSessionActive(state: ClaudeSessionState): boolean {
    if (state.pendingApproval) return true;
    if (this.activeRuns.has(state.sessionId)) return true;
    if (
      state.fileMtimeMs > 0 &&
      Date.now() - state.fileMtimeMs < ACTIVE_WRITE_WINDOW_MS &&
      state.lastStopReason !== 'end_turn'
    ) {
      return true;
    }
    return false;
  }

  async sendPrompt(sessionId: string, prompt: string): Promise<ChatMessage | void> {
    const state = this.sessions.get(sessionId);
    if (!state) {
      throw new Error(`Claude session not found: ${sessionId}`);
    }

    const trimmed = prompt.trim();
    if (!trimmed) {
      throw new Error('Prompt cannot be empty');
    }

    const nowIso = new Date().toISOString();

    if (this.isSessionActive(state)) {
      const msgId = `queued:${crypto.randomUUID()}`;
      const chatMsg: ChatMessage = {
        id: msgId,
        sessionId: state.sessionId,
        role: 'user',
        text: trimmed,
        timestamp: nowIso,
        queued: true,
      };
      state.messages.push(chatMsg);
      state.seenMessageIds.add(msgId);
      state.recentSentUserPrompts.push({ text: trimmed, ts: Date.now() });
      state.promptQueue.push({ messageId: msgId, prompt: trimmed });
      state.updatedAt = nowIso;

      this.emit({
        type: 'message.append',
        sessionId: state.sessionId,
        message: chatMsg,
      });
      this.emit({
        type: 'session.updated',
        session: this.buildSummary(state),
      });

      return chatMsg;
    }

    const msgId = `user:${crypto.randomUUID()}`;
    const chatMsg: ChatMessage = {
      id: msgId,
      sessionId: state.sessionId,
      role: 'user',
      text: trimmed,
      timestamp: nowIso,
      queued: false,
    };
    state.messages.push(chatMsg);
    state.seenMessageIds.add(msgId);
    state.recentSentUserPrompts.push({ text: trimmed, ts: Date.now() });
    if (!state.firstUserPrompt) {
      state.firstUserPrompt = sanitizeTitlePrompt(trimmed);
    }
    state.statusOverride = 'running';
    state.updatedAt = nowIso;

    this.emit({
      type: 'message.append',
      sessionId: state.sessionId,
      message: chatMsg,
    });
    this.emit({
      type: 'session.updated',
      session: this.buildSummary(state),
    });

    const hasTranscript = Boolean(
      state.hasPersistedSession || (state.filePath && fs.existsSync(state.filePath)),
    );
    this.spawnClaudeTurn(state, trimmed, hasTranscript ? 'resume' : 'new');
    return chatMsg;
  }

  async launchSession(opts: LaunchSessionOptions): Promise<SessionSummary> {
    const rawId = crypto.randomUUID();
    const state = this.getOrCreateState(rawId, null);
    state.cwd = opts.cwd;
    state.origin = 'cli';
    state.accessMode = opts.accessMode ?? 'auto_edit';
    state.updatedAt = new Date().toISOString();

    if (opts.prompt && opts.prompt.trim()) {
      const trimmed = opts.prompt.trim();
      state.firstUserPrompt = sanitizeTitlePrompt(trimmed);
      const msgId = `user:${crypto.randomUUID()}`;
      const userMsg: ChatMessage = {
        id: msgId,
        sessionId: state.sessionId,
        role: 'user',
        text: trimmed,
        timestamp: state.updatedAt,
        queued: false,
      };
      state.messages.push(userMsg);
      state.seenMessageIds.add(msgId);
      state.recentSentUserPrompts.push({ text: trimmed, ts: Date.now() });
      state.statusOverride = 'running';

      this.emit({
        type: 'session.updated',
        session: this.buildSummary(state),
      });
      this.emit({
        type: 'message.append',
        sessionId: state.sessionId,
        message: userMsg,
      });

      this.spawnClaudeTurn(state, trimmed, 'new');
    } else {
      state.statusOverride = 'idle';
      this.emit({
        type: 'session.updated',
        session: this.buildSummary(state),
      });
    }

    return this.buildSummary(state);
  }

  async cancelSession(sessionId: string): Promise<void> {
    const run = this.activeRuns.get(sessionId);
    if (run) {
      run.cancelled = true;
      try {
        run.child.kill('SIGTERM');
      } catch {
        // ignore
      }
      this.activeRuns.delete(sessionId);
    }
    const state = this.sessions.get(sessionId);
    if (state) {
      state.statusOverride = 'idle';
      state.updatedAt = new Date().toISOString();
      this.emit({ type: 'session.updated', session: this.buildSummary(state) });
    }
  }

  private spawnClaudeTurn(
    state: ClaudeSessionState,
    prompt: string,
    mode: 'resume' | 'new',
  ): void {
    const bin = process.env.AETHER_CLAUDE_BIN?.trim() || 'claude';
    const args =
      mode === 'resume'
        ? [
            '--resume',
            state.rawId,
            '--print',
            '--input-format',
            'stream-json',
            '--output-format',
            'stream-json',
            '--include-partial-messages',
            '--verbose',
          ]
        : [
            '--session-id',
            state.rawId,
            '--print',
            '--input-format',
            'stream-json',
            '--output-format',
            'stream-json',
            '--include-partial-messages',
            '--verbose',
          ];

    if (state.accessMode === 'full_auto') {
      args.push('--permission-mode', 'bypassPermissions');
    } else if (state.accessMode === 'auto_edit') {
      args.push('--permission-mode', 'acceptEdits');
    }

    let child: ChildProcessWithoutNullStreams;
    try {
      child = spawn(bin, args, {
        cwd: state.cwd || os.homedir(),
        env: process.env,
        stdio: ['pipe', 'pipe', 'pipe'],
      });
    } catch (err) {
      state.statusOverride = 'error';
      const errMsg: ChatMessage = {
        id: `sys:${crypto.randomUUID()}`,
        sessionId: state.sessionId,
        role: 'system',
        text: `Failed to spawn Claude CLI: ${err instanceof Error ? err.message : String(err)}`,
        timestamp: new Date().toISOString(),
      };
      state.messages.push(errMsg);
      this.emit({ type: 'message.append', sessionId: state.sessionId, message: errMsg });
      this.emit({ type: 'session.updated', session: this.buildSummary(state) });
      return;
    }

    const activeRun: ActiveRun = { child, cancelled: false };
    this.activeRuns.set(state.sessionId, activeRun);

    const streamMsgId = `stream:${crypto.randomUUID()}`;
    let streamStarted = false;
    let streamAccumulated = '';
    let stdoutBuffer = '';
    let stderrBuffer = '';

    child.stdout.on('data', (chunk: Buffer) => {
      stdoutBuffer += chunk.toString('utf8');
      const lines = stdoutBuffer.split(/\r?\n/);
      stdoutBuffer = lines.pop() ?? '';

      for (const raw of lines) {
        const trimmed = raw.trim();
        if (!trimmed) continue;
        let evt: Record<string, unknown>;
        try {
          evt = JSON.parse(trimmed) as Record<string, unknown>;
        } catch {
          continue;
        }

        if (evt.type === 'stream_event' && evt.event && typeof evt.event === 'object') {
          const inner = evt.event as Record<string, unknown>;
          if (inner.type === 'content_block_delta' && inner.delta && typeof inner.delta === 'object') {
            const delta = inner.delta as Record<string, unknown>;
            if (delta.type === 'text_delta' && typeof delta.text === 'string') {
              streamStarted = true;
              streamAccumulated += delta.text;
              this.emit({
                type: 'message.delta',
                sessionId: state.sessionId,
                messageId: streamMsgId,
                delta: delta.text,
              });
            }
          }
        } else if (evt.type === 'assistant' && evt.message && typeof evt.message === 'object') {
          const msgObj = evt.message as Record<string, unknown>;
          const msgId = typeof msgObj.id === 'string' ? msgObj.id : crypto.randomUUID();
          const added = this.applyJsonlRecord(state, {
            type: 'assistant',
            uuid: msgId,
            timestamp: new Date().toISOString(),
            message: msgObj,
          });
          for (const msg of added) {
            this.emit({
              type: 'message.append',
              sessionId: state.sessionId,
              message: msg,
            });
          }
          if (added.length > 0) {
            streamStarted = false;
            streamAccumulated = '';
          }
        }
      }
    });

    child.stderr.on('data', (chunk: Buffer) => {
      stderrBuffer += chunk.toString('utf8');
    });

    child.on('error', (err) => {
      this.activeRuns.delete(state.sessionId);
      state.statusOverride = 'error';
      const errMsg: ChatMessage = {
        id: `sys:${crypto.randomUUID()}`,
        sessionId: state.sessionId,
        role: 'system',
        text: `Claude CLI error: ${err.message}`,
        timestamp: new Date().toISOString(),
      };
      state.messages.push(errMsg);
      this.emit({ type: 'message.append', sessionId: state.sessionId, message: errMsg });
      this.emit({ type: 'session.updated', session: this.buildSummary(state) });
    });

    child.on('close', (code) => {
      this.activeRuns.delete(state.sessionId);

      const sanitizedStream = streamStarted ? sanitizeTranscriptText(streamAccumulated) : '';
      if (streamStarted && sanitizedStream) {
        if (!state.seenMessageIds.has(streamMsgId)) {
          state.seenMessageIds.add(streamMsgId);
          const finalized: ChatMessage = {
            id: streamMsgId,
            sessionId: state.sessionId,
            role: 'assistant',
            text: sanitizedStream,
            timestamp: new Date().toISOString(),
          };
          state.messages.push(finalized);
          this.emit({
            type: 'message.append',
            sessionId: state.sessionId,
            message: finalized,
          });
        }
      }

      if (code === 0) {
        state.hasPersistedSession = true;
      }

      if (code !== 0 && !activeRun.cancelled && stderrBuffer.trim()) {
        state.statusOverride = 'error';
        const cleanedStderr = stderrBuffer
          .split(/\r?\n/)
          .filter(
            (l) =>
              !l.includes('Sandbox disabled:') &&
              !l.includes('Commands will run WITHOUT sandboxing') &&
              !l.includes('SessionEnd hook'),
          )
          .join('\n')
          .trim();
        const sysMsg: ChatMessage = {
          id: `sys:${crypto.randomUUID()}`,
          sessionId: state.sessionId,
          role: 'system',
          text: cleanedStderr || stderrBuffer.trim(),
          timestamp: new Date().toISOString(),
        };
        state.messages.push(sysMsg);
        this.emit({ type: 'message.append', sessionId: state.sessionId, message: sysMsg });
      } else {
        state.statusOverride = 'idle';
      }

      state.updatedAt = new Date().toISOString();
      this.emit({ type: 'session.updated', session: this.buildSummary(state) });

      // Drain next queued prompt if any remained after turn ended
      if (!activeRun.cancelled && state.promptQueue.length > 0) {
        const next = state.promptQueue.shift()!;
        const queuedMsg = state.messages.find((m) => m.id === next.messageId);
        if (queuedMsg) queuedMsg.queued = false;
        state.statusOverride = 'running';
        this.emit({ type: 'session.updated', session: this.buildSummary(state) });
        const hasTranscript = Boolean(
          state.hasPersistedSession || (state.filePath && fs.existsSync(state.filePath)),
        );
        this.spawnClaudeTurn(state, next.prompt, hasTranscript ? 'resume' : 'new');
      }
    });

    // Send user turn via stream-json stdin and close stdin so --print completes the turn cleanly
    const payloadLine = JSON.stringify({
      type: 'user',
      message: {
        role: 'user',
        content: prompt,
      },
    });
    try {
      child.stdin.write(`${payloadLine}\n`);
      child.stdin.end();
    } catch {
      // ignore if process exited immediately
    }
  }
}
