import { type ChildProcessWithoutNullStreams, spawn } from 'node:child_process';
import crypto from 'node:crypto';
import path from 'node:path';
import type {
  AccessMode,
  ApprovalDecision,
  BridgeEventListener,
  ChatMessage,
  SessionSummary,
} from '../types.js';
import type { AgentAdapter, LaunchSessionOptions } from './base.js';

interface NodePtyProcess {
  pid: number;
  write(data: string): void;
  resize(cols: number, rows: number): void;
  kill(signal?: string): void;
  onData(listener: (data: string) => void): { dispose(): void } | void;
  onExit(listener: (event: { exitCode: number; signal?: number }) => void): { dispose(): void } | void;
}

type NodePtyModule = {
  spawn(
    file: string,
    args: string[] | string,
    options: {
      name?: string;
      cols?: number;
      rows?: number;
      cwd?: string;
      env?: Record<string, string | undefined>;
    },
  ): NodePtyProcess;
};

interface PtySessionState {
  id: string;
  sessionId: string;
  title: string;
  cwd: string;
  status: 'running' | 'idle' | 'error';
  accessMode: AccessMode;
  updatedAt: string;
  scrollback: string;
  ptyProcess?: NodePtyProcess;
  fallbackChild?: ChildProcessWithoutNullStreams;
  tmuxSessionName?: string;
  cols: number;
  rows: number;
}

const MAX_SCROLLBACK_CHARS = 64 * 1024;

export class PtyAdapter implements AgentAdapter {
  readonly kind = 'pty' as const;

  private readonly sessions = new Map<string, PtySessionState>();
  private readonly listeners = new Set<BridgeEventListener>();
  private nodePtyPromise: Promise<NodePtyModule | null> | null = null;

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
    // PTY sessions are spawned explicitly via POST /api/sessions
  }

  async stop(): Promise<void> {
    for (const state of this.sessions.values()) {
      this.killProcess(state);
    }
    this.sessions.clear();
  }

  private killProcess(state: PtySessionState): void {
    if (state.ptyProcess) {
      try {
        state.ptyProcess.kill();
      } catch {
        // ignore
      }
      state.ptyProcess = undefined;
    }
    if (state.fallbackChild) {
      try {
        state.fallbackChild.kill('SIGTERM');
      } catch {
        // ignore
      }
      state.fallbackChild = undefined;
    }
  }

  private async loadNodePty(): Promise<NodePtyModule | null> {
    if (!this.nodePtyPromise) {
      this.nodePtyPromise = import('@lydell/node-pty')
        .then((mod) => mod as unknown as NodePtyModule)
        .catch(() => null);
    }
    return this.nodePtyPromise;
  }

  private buildSummary(state: PtySessionState): SessionSummary {
    const cleanLines = state.scrollback
      .replace(/\x1b\[[0-9;]*[A-Za-z]/g, '')
      .trim()
      .split(/\r?\n/);
    const lastLine = cleanLines[cleanLines.length - 1]?.trim();

    return {
      id: state.sessionId,
      agent: 'pty',
      origin: 'pty',
      title: state.title,
      cwd: state.cwd,
      status: state.status,
      accessMode: state.accessMode,
      updatedAt: state.updatedAt,
      lastPreview: lastLine ? lastLine.slice(0, 120) : undefined,
      pendingApproval: null,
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

  setAccessMode(sessionId: string, accessMode: AccessMode): SessionSummary | undefined {
    const state = this.sessions.get(sessionId);
    if (!state) return undefined;
    state.accessMode = accessMode;
    state.updatedAt = new Date().toISOString();
    const summary = this.buildSummary(state);
    this.emit({ type: 'session.updated', session: summary });
    return summary;
  }

  getMessages(sessionId: string): ChatMessage[] {
    const state = this.sessions.get(sessionId);
    if (!state || !state.scrollback) return [];
    return [
      {
        id: `${sessionId}:scrollback`,
        sessionId,
        role: 'system',
        text: state.scrollback,
        timestamp: state.updatedAt,
      },
    ];
  }

  async sendPrompt(sessionId: string, prompt: string): Promise<ChatMessage | void> {
    this.writeInput(sessionId, `${prompt}\n`);
  }

  writeInput(sessionId: string, data: string): void {
    const state = this.sessions.get(sessionId);
    if (!state) {
      throw new Error(`PTY session not found: ${sessionId}`);
    }
    if (state.ptyProcess) {
      state.ptyProcess.write(data);
    } else if (state.fallbackChild && state.fallbackChild.stdin.writable) {
      state.fallbackChild.stdin.write(data);
    }
    state.updatedAt = new Date().toISOString();
  }

  resize(sessionId: string, cols: number, rows: number): void {
    const state = this.sessions.get(sessionId);
    if (!state) return;
    const safeCols = Math.max(10, Math.min(500, Math.floor(cols)));
    const safeRows = Math.max(4, Math.min(200, Math.floor(rows)));
    state.cols = safeCols;
    state.rows = safeRows;
    if (state.ptyProcess) {
      try {
        state.ptyProcess.resize(safeCols, safeRows);
      } catch {
        // ignore
      }
    }
  }

  async cancelSession(sessionId: string): Promise<void> {
    const state = this.sessions.get(sessionId);
    if (!state) return;
    if (state.ptyProcess) {
      state.ptyProcess.write('\x03');
    } else if (state.fallbackChild && state.fallbackChild.stdin.writable) {
      state.fallbackChild.stdin.write('\x03');
    }
  }

  resolveApproval(_approvalId: string, _decision: ApprovalDecision): boolean {
    return false;
  }

  async launchSession(opts: LaunchSessionOptions): Promise<SessionSummary> {
    const id = crypto.randomUUID().slice(0, 8);
    const sessionId = `pty:${id}`;
    const shell = process.env.SHELL?.trim() || '/bin/bash';
    const command = opts.command?.trim();
    const title = command
      ? `${command.slice(0, 40)} (${path.basename(opts.cwd)})`
      : `Terminal · ${path.basename(opts.cwd) || opts.cwd}`;

    const state: PtySessionState = {
      id,
      sessionId,
      title,
      cwd: opts.cwd,
      status: 'running',
      accessMode: opts.accessMode ?? 'full_auto',
      updatedAt: new Date().toISOString(),
      scrollback: '',
      cols: 100,
      rows: 30,
    };
    this.sessions.set(sessionId, state);

    const handleOutput = (data: string) => {
      state.scrollback = (state.scrollback + data).slice(-MAX_SCROLLBACK_CHARS);
      state.updatedAt = new Date().toISOString();
      this.emit({
        type: 'pty.output',
        sessionId: state.sessionId,
        data,
      });
    };

    const handleExit = (exitCode: number) => {
      state.ptyProcess = undefined;
      state.fallbackChild = undefined;
      state.status = exitCode === 0 ? 'idle' : 'error';
      state.updatedAt = new Date().toISOString();
      this.emit({
        type: 'session.updated',
        session: this.buildSummary(state),
      });
    };

    const nodePty = await this.loadNodePty();
    let spawnedViaNodePty = false;

    if (nodePty) {
      try {
        const proc = command
          ? nodePty.spawn(shell, ['-lc', command], {
              name: 'xterm-256color',
              cols: state.cols,
              rows: state.rows,
              cwd: opts.cwd,
              env: { ...process.env, TERM: 'xterm-256color' },
            })
          : nodePty.spawn(shell, ['-l'], {
              name: 'xterm-256color',
              cols: state.cols,
              rows: state.rows,
              cwd: opts.cwd,
              env: { ...process.env, TERM: 'xterm-256color' },
            });

        state.ptyProcess = proc;
        proc.onData(handleOutput);
        proc.onExit(({ exitCode }) => handleExit(exitCode));
        spawnedViaNodePty = true;
      } catch {
        spawnedViaNodePty = false;
      }
    }

    if (!spawnedViaNodePty) {
      // Fallback via `script` PTY wrapper (standard on Linux util-linux)
      const targetCmd = command ? `${shell} -lc ${JSON.stringify(command)}` : `${shell} -l`;
      const child = spawn('script', ['-qefc', targetCmd, '/dev/null'], {
        cwd: opts.cwd,
        env: { ...process.env, TERM: 'xterm-256color' },
        stdio: ['pipe', 'pipe', 'pipe'],
      });
      state.fallbackChild = child;
      child.stdout.on('data', (chunk: Buffer) => handleOutput(chunk.toString('utf8')));
      child.stderr.on('data', (chunk: Buffer) => handleOutput(chunk.toString('utf8')));
      child.on('error', (err) => {
        handleOutput(`\r\n[pty error] ${err.message}\r\n`);
        handleExit(1);
      });
      child.on('close', (code) => handleExit(code ?? 0));
    }

    const summary = this.buildSummary(state);
    this.emit({ type: 'session.updated', session: summary });

    if (opts.prompt && opts.prompt.trim()) {
      setTimeout(() => {
        try {
          this.writeInput(sessionId, `${opts.prompt!.trim()}\n`);
        } catch {
          // ignore if session already exited
        }
      }, 150);
    }

    return summary;
  }
}
