import crypto from 'node:crypto';
import os from 'node:os';
import path from 'node:path';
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

interface CodexSessionState {
  threadId: string;
  sessionId: string;
  title: string;
  cwd: string;
  status: SessionStatus;
  accessMode: AccessMode;
  updatedAt: string;
  messages: ChatMessage[];
  pendingApproval: ApprovalRequest | null;
  activeTurnId?: string;
  activeItemTexts: Map<string, string>;
}

interface PendingCodexApproval {
  sessionId: string;
  resolve: (decision: ApprovalDecision) => void;
}

export class CodexAdapter implements AgentAdapter {
  readonly kind = 'codex' as const;

  private readonly sessions = new Map<string, CodexSessionState>();
  private readonly pendingApprovals = new Map<string, PendingCodexApproval>();
  private readonly listeners = new Set<BridgeEventListener>();
  private client: StdioJsonRpcClient | null = null;
  private initialized = false;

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
    if (process.env.AETHER_DISABLE_CLI_DISCOVERY === '1') {
      return;
    }

    try {
      const client = await this.ensureClient();
      const res = await client.request<{ data?: Array<Record<string, unknown>> }>(
        'thread/list',
        { limit: 25 },
        3000,
      );
      if (Array.isArray(res?.data)) {
        for (const thread of res.data) {
          this.ingestThreadSummary(thread);
        }
      }
    } catch {
      // Graceful fallback if codex binary is missing or fails to initialize
      this.client?.stop();
      this.client = null;
      this.initialized = false;
    }
  }

  async stop(): Promise<void> {
    for (const [id, entry] of this.pendingApprovals.entries()) {
      entry.resolve('deny');
      this.pendingApprovals.delete(id);
    }
    this.client?.stop();
    this.client = null;
    this.initialized = false;
  }

  private ingestThreadSummary(thread: Record<string, unknown>): void {
    const threadId = typeof thread.id === 'string' ? thread.id : '';
    if (!threadId) return;
    const sessionId = `codex:${threadId}`;
    if (this.sessions.has(sessionId)) return;

    const cwd = typeof thread.cwd === 'string' && thread.cwd ? thread.cwd : os.homedir();
    const preview = typeof thread.preview === 'string' ? thread.preview.trim() : '';
    const title = preview ? preview.slice(0, 60) : path.basename(cwd) || 'Codex Session';
    const updatedSec = typeof thread.updatedAt === 'number' ? thread.updatedAt : Date.now() / 1000;

    this.sessions.set(sessionId, {
      threadId,
      sessionId,
      title,
      cwd,
      status: 'idle',
      accessMode: 'ask',
      updatedAt: new Date(updatedSec * 1000).toISOString(),
      messages: [],
      pendingApproval: null,
      activeItemTexts: new Map(),
    });
  }

  private async ensureClient(): Promise<StdioJsonRpcClient> {
    if (this.client && this.initialized) return this.client;

    const bin = process.env.AETHER_CODEX_BIN?.trim() || 'codex';
    const client = new StdioJsonRpcClient(bin, ['app-server'], os.homedir());

    client.onNotification((method, params) => {
      this.handleNotification(method, params);
    });

    client.onRequest((rpcId, method, params) => {
      if (
        method === 'item/commandExecution/requestApproval' ||
        method === 'item/fileChange/requestApproval' ||
        method === 'execCommandApproval' ||
        method === 'applyPatchApproval'
      ) {
        void this.handleApprovalRequest(client, rpcId, method, params);
      } else {
        client.respond(rpcId, {});
      }
    });

    client.onClose(() => {
      this.client = null;
      this.initialized = false;
      for (const state of this.sessions.values()) {
        if (state.status === 'running') {
          state.status = 'idle';
          this.emit({ type: 'session.updated', session: this.buildSummary(state) });
        }
      }
    });

    await client.start();
    await client.request(
      'initialize',
      {
        clientInfo: {
          name: 'aether-bridge',
          title: 'Aether Bridge',
          version: '1.0.0',
        },
        capabilities: {
          experimentalApi: true,
        },
      },
      4000,
    );
    client.notify('initialized', {});

    this.client = client;
    this.initialized = true;
    return client;
  }

  private handleNotification(method: string, params: Record<string, unknown>): void {
    const threadId = typeof params.threadId === 'string' ? params.threadId : '';
    const state = threadId ? this.sessions.get(`codex:${threadId}`) : undefined;
    if (!state) return;

    if (method === 'item/agentMessage/delta') {
      const itemId = typeof params.itemId === 'string' ? params.itemId : `codex-delta:${threadId}`;
      const delta = typeof params.delta === 'string' ? params.delta : '';
      if (!delta) return;

      const prev = state.activeItemTexts.get(itemId) ?? '';
      state.activeItemTexts.set(itemId, prev + delta);
      state.updatedAt = new Date().toISOString();

      this.emit({
        type: 'message.delta',
        sessionId: state.sessionId,
        messageId: itemId,
        delta,
      });
    } else if (method === 'item/completed') {
      const item =
        params.item && typeof params.item === 'object'
          ? (params.item as Record<string, unknown>)
          : null;
      if (!item) return;
      const itemId = typeof item.id === 'string' ? item.id : crypto.randomUUID();
      const itemType = typeof item.type === 'string' ? item.type : '';

      if (itemType === 'agentMessage') {
        const text =
          typeof item.text === 'string' ? item.text : state.activeItemTexts.get(itemId) ?? '';
        state.activeItemTexts.delete(itemId);
        if (text.trim()) {
          const msg: ChatMessage = {
            id: itemId,
            sessionId: state.sessionId,
            role: 'assistant',
            text,
            timestamp: new Date().toISOString(),
          };
          state.messages.push(msg);
          state.updatedAt = msg.timestamp;
          this.emit({ type: 'message.append', sessionId: state.sessionId, message: msg });
        }
      } else if (itemType === 'commandExecution' || itemType === 'fileChange') {
        const command = typeof item.command === 'string' ? item.command : undefined;
        const msg: ChatMessage = {
          id: itemId,
          sessionId: state.sessionId,
          role: 'tool',
          toolName: itemType === 'commandExecution' ? 'Bash' : 'Edit',
          toolInput: item,
          text: command ?? itemType,
          timestamp: new Date().toISOString(),
        };
        state.messages.push(msg);
        state.updatedAt = msg.timestamp;
        this.emit({ type: 'message.append', sessionId: state.sessionId, message: msg });
      }
    } else if (method === 'turn/completed') {
      state.activeTurnId = undefined;
      state.status = 'idle';
      state.updatedAt = new Date().toISOString();
      this.emit({ type: 'session.updated', session: this.buildSummary(state) });
    }
  }

  private async handleApprovalRequest(
    client: StdioJsonRpcClient,
    rpcId: number | string,
    method: string,
    params: Record<string, unknown>,
  ): Promise<void> {
    const threadId = typeof params.threadId === 'string' ? params.threadId : '';
    const state = this.sessions.get(`codex:${threadId}`);
    if (!state) {
      client.respond(rpcId, { decision: 'decline' });
      return;
    }

    const isCmd = method === 'item/commandExecution/requestApproval' || method === 'execCommandApproval';
    if (state.accessMode === 'full_auto' || (state.accessMode === 'auto_edit' && !isCmd)) {
      client.respond(rpcId, { decision: 'accept' });
      return;
    }

    const command =
      typeof params.command === 'string'
        ? params.command
        : Array.isArray(params.command)
          ? params.command.join(' ')
          : JSON.stringify(params, null, 2);

    const approval: ApprovalRequest = {
      id: crypto.randomUUID(),
      sessionId: state.sessionId,
      agent: 'codex',
      toolName: isCmd ? 'Bash' : 'Edit',
      summary: isCmd ? `Run command in ${path.basename(state.cwd)}` : 'Apply file changes',
      commandOrDetail: command,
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

    client.respond(rpcId, {
      decision: resolvedDecision === 'allow' ? 'accept' : 'decline',
    });
  }

  resolveApproval(approvalId: string, decision: ApprovalDecision): boolean {
    const pending = this.pendingApprovals.get(approvalId);
    if (!pending) return false;
    this.pendingApprovals.delete(approvalId);
    pending.resolve(decision);
    return true;
  }

  private buildSummary(state: CodexSessionState): SessionSummary {
    const lastMsg = state.messages[state.messages.length - 1];
    const lastPreview = lastMsg ? lastMsg.text.replace(/\s+/g, ' ').trim().slice(0, 120) : undefined;
    return {
      id: state.sessionId,
      agent: 'codex',
      origin: 'app-server',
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

  async sendPrompt(sessionId: string, prompt: string): Promise<ChatMessage | void> {
    const state = this.sessions.get(sessionId);
    if (!state) {
      throw new Error(`Codex session not found: ${sessionId}`);
    }

    const trimmed = prompt.trim();
    if (!trimmed) throw new Error('Prompt cannot be empty');

    const userMsg: ChatMessage = {
      id: `codex-user:${crypto.randomUUID()}`,
      sessionId: state.sessionId,
      role: 'user',
      text: trimmed,
      timestamp: new Date().toISOString(),
    };
    state.messages.push(userMsg);
    state.status = 'running';
    state.updatedAt = userMsg.timestamp;
    this.emit({ type: 'message.append', sessionId: state.sessionId, message: userMsg });
    this.emit({ type: 'session.updated', session: this.buildSummary(state) });

    try {
      const client = await this.ensureClient();
      await client.request('thread/resume', { threadId: state.threadId }).catch(() => undefined);
      const turnRes = await client.request<{ turn?: { id?: string } }>('turn/start', {
        threadId: state.threadId,
        input: [{ type: 'text', text: trimmed }],
        approvalPolicy: state.accessMode === 'full_auto' ? 'never' : 'on-request',
      });
      state.activeTurnId = turnRes?.turn?.id;
    } catch (err) {
      state.status = 'error';
      const errMsg: ChatMessage = {
        id: `codex-err:${crypto.randomUUID()}`,
        sessionId: state.sessionId,
        role: 'system',
        text: `Codex error: ${err instanceof Error ? err.message : String(err)}`,
        timestamp: new Date().toISOString(),
      };
      state.messages.push(errMsg);
      state.updatedAt = errMsg.timestamp;
      this.emit({ type: 'message.append', sessionId: state.sessionId, message: errMsg });
      this.emit({ type: 'session.updated', session: this.buildSummary(state) });
    }

    return userMsg;
  }

  async launchSession(opts: LaunchSessionOptions): Promise<SessionSummary> {
    const accessMode: AccessMode = opts.accessMode ?? 'auto_edit';
    let threadId: string = crypto.randomUUID();
    try {
      const client = await this.ensureClient();
      const startRes = await client.request<{ thread?: { id?: string } }>('thread/start', {
        cwd: opts.cwd,
        approvalPolicy: accessMode === 'full_auto' ? 'never' : 'on-request',
        sandbox: accessMode === 'full_auto' ? 'danger-full-access' : 'workspace-write',
      });
      if (startRes?.thread?.id) {
        threadId = startRes.thread.id;
      }
    } catch {
      // Fallback placeholder if codex unavailable
    }

    const sessionId = `codex:${threadId}`;
    const state: CodexSessionState = {
      threadId,
      sessionId,
      title: opts.prompt ? opts.prompt.trim().slice(0, 60) : path.basename(opts.cwd) || 'Codex',
      cwd: opts.cwd,
      status: 'idle',
      accessMode,
      updatedAt: new Date().toISOString(),
      messages: [],
      pendingApproval: null,
      activeItemTexts: new Map(),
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
    if (this.client && state.activeTurnId) {
      await this.client
        .request('turn/interrupt', {
          threadId: state.threadId,
          turnId: state.activeTurnId,
        })
        .catch(() => undefined);
    }
    state.activeTurnId = undefined;
    state.status = 'idle';
    state.updatedAt = new Date().toISOString();
    this.emit({ type: 'session.updated', session: this.buildSummary(state) });
  }
}
