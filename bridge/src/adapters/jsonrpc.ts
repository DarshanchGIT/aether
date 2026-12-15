import { type ChildProcessWithoutNullStreams, spawn } from 'node:child_process';

export interface JsonRpcRequestMessage {
  jsonrpc?: '2.0';
  id: number | string;
  method: string;
  params?: Record<string, unknown>;
}

export interface JsonRpcNotificationMessage {
  jsonrpc?: '2.0';
  method: string;
  params?: Record<string, unknown>;
}

interface PendingRpc {
  resolve: (result: unknown) => void;
  reject: (err: Error) => void;
  timer: NodeJS.Timeout;
}

/**
 * Minimal newline-delimited JSON-RPC 2.0 client over child process stdio.
 */
export class StdioJsonRpcClient {
  private child: ChildProcessWithoutNullStreams | null = null;
  private nextId = 1;
  private buffer = '';
  private readonly pending = new Map<string, PendingRpc>();
  private notificationHandler?: (method: string, params: Record<string, unknown>) => void;
  private requestHandler?: (
    id: number | string,
    method: string,
    params: Record<string, unknown>,
  ) => void;
  private closeHandler?: (code: number | null, err?: Error) => void;

  constructor(
    private readonly bin: string,
    private readonly args: string[],
    private readonly cwd: string,
  ) {}

  onNotification(handler: (method: string, params: Record<string, unknown>) => void): void {
    this.notificationHandler = handler;
  }

  onRequest(
    handler: (id: number | string, method: string, params: Record<string, unknown>) => void,
  ): void {
    this.requestHandler = handler;
  }

  onClose(handler: (code: number | null, err?: Error) => void): void {
    this.closeHandler = handler;
  }

  start(): Promise<void> {
    return new Promise((resolve, reject) => {
      let settled = false;
      try {
        this.child = spawn(this.bin, this.args, {
          cwd: this.cwd,
          env: process.env,
          stdio: ['pipe', 'pipe', 'pipe'],
        });
      } catch (err) {
        reject(err instanceof Error ? err : new Error(String(err)));
        return;
      }

      this.child.once('spawn', () => {
        if (!settled) {
          settled = true;
          resolve();
        }
      });

      this.child.on('error', (err) => {
        this.rejectAllPending(err);
        if (!settled) {
          settled = true;
          reject(err);
        } else {
          this.closeHandler?.(null, err);
        }
      });

      this.child.stdout.on('data', (chunk: Buffer) => {
        this.buffer += chunk.toString('utf8');
        const lines = this.buffer.split(/\r?\n/);
        this.buffer = lines.pop() ?? '';

        for (const raw of lines) {
          const line = raw.trim();
          if (!line) continue;
          let msg: Record<string, unknown>;
          try {
            msg = JSON.parse(line) as Record<string, unknown>;
          } catch {
            continue;
          }
          this.handleIncoming(msg);
        }
      });

      this.child.on('close', (code) => {
        this.rejectAllPending(new Error(`JSON-RPC process exited with code ${code}`));
        this.closeHandler?.(code);
      });
    });
  }

  private handleIncoming(msg: Record<string, unknown>): void {
    const hasId = msg.id !== undefined && msg.id !== null;
    const hasMethod = typeof msg.method === 'string';

    if (hasId && !hasMethod) {
      const key = String(msg.id);
      const pending = this.pending.get(key);
      if (!pending) return;
      clearTimeout(pending.timer);
      this.pending.delete(key);

      if (msg.error && typeof msg.error === 'object') {
        const errObj = msg.error as { message?: string };
        pending.reject(new Error(errObj.message || 'JSON-RPC error'));
      } else {
        pending.resolve(msg.result);
      }
      return;
    }

    const params =
      msg.params && typeof msg.params === 'object'
        ? (msg.params as Record<string, unknown>)
        : {};

    if (hasId && hasMethod) {
      this.requestHandler?.(msg.id as number | string, msg.method as string, params);
      return;
    }

    if (hasMethod) {
      this.notificationHandler?.(msg.method as string, params);
    }
  }

  request<T = unknown>(
    method: string,
    params?: Record<string, unknown>,
    timeoutMs = 30_000,
  ): Promise<T> {
    if (!this.child || !this.child.stdin.writable) {
      return Promise.reject(new Error('JSON-RPC transport is not open'));
    }

    const id = this.nextId++;
    const key = String(id);
    const payload = JSON.stringify({
      jsonrpc: '2.0',
      id,
      method,
      ...(params !== undefined ? { params } : {}),
    });

    return new Promise<T>((resolve, reject) => {
      const timer = setTimeout(() => {
        this.pending.delete(key);
        reject(new Error(`JSON-RPC request timed out: ${method}`));
      }, timeoutMs);

      this.pending.set(key, {
        resolve: resolve as (val: unknown) => void,
        reject,
        timer,
      });

      this.child!.stdin.write(`${payload}\n`);
    });
  }

  notify(method: string, params?: Record<string, unknown>): void {
    if (!this.child || !this.child.stdin.writable) return;
    const payload = JSON.stringify({
      jsonrpc: '2.0',
      method,
      ...(params !== undefined ? { params } : {}),
    });
    this.child.stdin.write(`${payload}\n`);
  }

  respond(id: number | string, result: unknown): void {
    if (!this.child || !this.child.stdin.writable) return;
    const payload = JSON.stringify({
      jsonrpc: '2.0',
      id,
      result,
    });
    this.child.stdin.write(`${payload}\n`);
  }

  stop(): void {
    this.rejectAllPending(new Error('JSON-RPC client stopped'));
    if (this.child) {
      try {
        this.child.kill('SIGTERM');
      } catch {
        // ignore
      }
      this.child = null;
    }
  }

  private rejectAllPending(err: Error): void {
    for (const [key, entry] of this.pending.entries()) {
      clearTimeout(entry.timer);
      entry.reject(err);
      this.pending.delete(key);
    }
  }
}
