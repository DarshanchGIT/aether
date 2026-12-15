import crypto from 'node:crypto';
import fsp from 'node:fs/promises';
import os from 'node:os';
import path from 'node:path';
import fastifyWebsocket, { type WebsocketHandler } from '@fastify/websocket';
import Fastify, { type FastifyInstance, type FastifyReply, type FastifyRequest } from 'fastify';
import { AgyAdapter } from './adapters/agy.js';
import type { AgentAdapter } from './adapters/base.js';
import { ClaudeAdapter } from './adapters/claude.js';
import { CodexAdapter } from './adapters/codex.js';
import { PtyAdapter } from './adapters/pty.js';
import { getTailscaleIp, loadOrCreateConfig } from './config.js';
import { listDirectories } from './directories.js';
import { getGitDiff, getGitDiffStats } from './gitDiff.js';
import { type MdnsBroadcaster, startMdnsBroadcaster } from './mdns.js';
import {
  ACCESS_MODES,
  type AccessMode,
  type AgentKind,
  type ApprovalRequest,
  type BridgeConfig,
  type ClientWsEvent,
  type CreateSessionBody,
  type DiffStats,
  type ServerWsEvent,
  type SessionStatus,
  type SessionSummary,
} from './types.js';

const VALID_AGENTS: readonly AgentKind[] = ['claude', 'agy', 'codex', 'pty'] as const;

function isValidAgentKind(value: unknown): value is AgentKind {
  return typeof value === 'string' && (VALID_AGENTS as readonly string[]).includes(value);
}

function isValidAccessMode(value: unknown): value is AccessMode {
  return typeof value === 'string' && (ACCESS_MODES as readonly string[]).includes(value);
}

type WsSocket = Parameters<WebsocketHandler>[0];

const STATUS_PRIORITY: Record<SessionStatus, number> = {
  needs_approval: 0,
  running: 1,
  idle: 2,
  error: 3,
};

const LOOPBACK_IPS = new Set(['127.0.0.1', '::1', '::ffff:127.0.0.1']);

function isLoopbackIp(ip: string | undefined): boolean {
  if (!ip) return false;
  return LOOPBACK_IPS.has(ip);
}

function safeEqualToken(provided: string, expected: string): boolean {
  const a = Buffer.from(provided, 'utf8');
  const b = Buffer.from(expected, 'utf8');
  if (a.length !== b.length) return false;
  return crypto.timingSafeEqual(a, b);
}

function extractBearerToken(authHeader: string | undefined): string | null {
  if (!authHeader) return null;
  const match = /^Bearer\s+(.+)$/i.exec(authHeader.trim());
  return match ? match[1].trim() : null;
}

export interface BridgeServerOptions {
  config?: BridgeConfig;
  host?: string;
}

export interface BridgeServer {
  app: FastifyInstance;
  config: BridgeConfig;
  claude: ClaudeAdapter;
  agy: AgyAdapter;
  codex: CodexAdapter;
  pty: PtyAdapter;
  start: () => Promise<string>;
  stop: () => Promise<void>;
  getAllSessions: () => SessionSummary[];
}

export function createBridgeServer(options: BridgeServerOptions = {}): BridgeServer {
  const config = options.config ?? loadOrCreateConfig();
  const host = options.host ?? '0.0.0.0';

  const app = Fastify({ logger: false });
  app.register(fastifyWebsocket);

  const wsClients = new Set<WsSocket>();
  const claude = new ClaudeAdapter({
    hasConnectedClients: () => wsClients.size > 0,
  });
  const agy = new AgyAdapter();
  const codex = new CodexAdapter();
  const pty = new PtyAdapter();

  const adapters: Record<AgentKind, AgentAdapter> = {
    claude,
    agy,
    codex,
    pty,
  };

  const diffStatsCache = new Map<string, { stats: DiffStats | null; expiresAt: number }>();
  let mdns: MdnsBroadcaster | null = null;
  let adaptersStarted = false;

  const broadcast = (event: ServerWsEvent): number => {
    const payload = JSON.stringify(event);
    let sent = 0;
    for (const socket of wsClients) {
      if (socket.readyState === 1) {
        try {
          socket.send(payload);
          sent += 1;
        } catch {
          // ignore send errors
        }
      }
    }
    return sent;
  };

  for (const adapter of Object.values(adapters)) {
    adapter.onEvent((event) => {
      broadcast(event);
    });
  }

  const findAdapterForSession = (sessionId: string): AgentAdapter | undefined => {
    for (const adapter of Object.values(adapters)) {
      if (adapter.getSession(sessionId)) {
        return adapter;
      }
    }
    const prefix = sessionId.split(':')[0] as AgentKind;
    return adapters[prefix];
  };

  const sortSessions = (sessions: SessionSummary[]): SessionSummary[] => {
    return [...sessions].sort((a, b) => {
      const prioDiff = STATUS_PRIORITY[a.status] - STATUS_PRIORITY[b.status];
      if (prioDiff !== 0) return prioDiff;
      return new Date(b.updatedAt).getTime() - new Date(a.updatedAt).getTime();
    });
  };

  const getAllSessions = (): SessionSummary[] => {
    const merged: SessionSummary[] = [
      ...claude.getSessions(),
      ...agy.getSessions(),
      ...codex.getSessions(),
      ...pty.getSessions(),
    ];
    return sortSessions(merged);
  };

  const enrichWithDiffStats = async (sessions: SessionSummary[]): Promise<SessionSummary[]> => {
    const now = Date.now();
    const topSlice = sessions.slice(0, 12);
    await Promise.all(
      topSlice.map(async (session) => {
        if (!session.cwd) return;
        const cached = diffStatsCache.get(session.cwd);
        if (cached && cached.expiresAt > now) {
          session.diffStats = cached.stats;
          return;
        }
        const stats = await getGitDiffStats(session.cwd).catch(() => null);
        diffStatsCache.set(session.cwd, {
          stats,
          expiresAt: Date.now() + 5000,
        });
        session.diffStats = stats;
      }),
    );
    return sessions;
  };

  const requireBearerAuth = async (request: FastifyRequest, reply: FastifyReply) => {
    const token = extractBearerToken(request.headers.authorization);
    if (!token || !safeEqualToken(token, config.authToken)) {
      return reply.code(401).send({ error: 'Unauthorized' });
    }
  };

  const requireLoopback = async (request: FastifyRequest, reply: FastifyReply) => {
    const ip = request.ip || request.socket.remoteAddress;
    if (!isLoopbackIp(ip)) {
      return reply.code(403).send({ error: 'Forbidden: loopback access only' });
    }
  };

  // Unauthenticated health endpoint
  app.get('/health', async () => {
    const tailscaleIp = await getTailscaleIp();
    return {
      ok: true,
      machineId: config.machineId,
      hostname: os.hostname(),
      version: 1,
      tailscaleIp,
    };
  });

  // Protected /api/* endpoints
  app.get<{
    Querystring: {
      limit?: string;
      offset?: string;
      agent?: string;
      cwd?: string;
    };
  }>('/api/sessions', { preHandler: requireBearerAuth }, async (request) => {
    const query = request.query ?? {};
    let filtered = getAllSessions();

    const agentFilter = typeof query.agent === 'string' ? query.agent.trim() : '';
    if (agentFilter) {
      filtered = filtered.filter((s) => s.agent === agentFilter);
    }

    const cwdFilter = typeof query.cwd === 'string' ? query.cwd.trim() : '';
    if (cwdFilter) {
      filtered = filtered.filter((s) => s.cwd === cwdFilter || path.basename(s.cwd) === cwdFilter);
    }

    const parsedOffset =
      typeof query.offset === 'string' && query.offset.trim() !== ''
        ? Number.parseInt(query.offset, 10)
        : 0;
    const offset = Number.isFinite(parsedOffset) && parsedOffset >= 0 ? parsedOffset : 0;

    let limit: number | undefined;
    if (typeof query.limit === 'string' && query.limit.trim() !== '') {
      const parsedLimit = Number.parseInt(query.limit, 10);
      if (Number.isFinite(parsedLimit)) {
        limit = Math.min(200, Math.max(1, parsedLimit));
      }
    }

    const total = filtered.length;
    const page = limit !== undefined ? filtered.slice(offset, offset + limit) : filtered.slice(offset);
    const hasMore = limit !== undefined ? offset + page.length < total : false;

    const enrichedPage = await enrichWithDiffStats(page);
    return {
      sessions: enrichedPage,
      total,
      hasMore,
      offset,
      limit: limit ?? enrichedPage.length,
    };
  });

  app.get<{ Params: { id: string } }>(
    '/api/sessions/:id/messages',
    { preHandler: requireBearerAuth },
    async (request, reply) => {
      const sessionId = request.params.id;
      const adapter = findAdapterForSession(sessionId);
      if (!adapter || !adapter.getSession(sessionId)) {
        return reply.code(404).send({ error: `Session not found: ${sessionId}` });
      }
      const messages = await adapter.getMessages(sessionId);
      return { messages };
    },
  );

  app.get<{ Params: { id: string } }>(
    '/api/sessions/:id/diff',
    { preHandler: requireBearerAuth },
    async (request, reply) => {
      const sessionId = request.params.id;
      const adapter = findAdapterForSession(sessionId);
      const session = adapter?.getSession(sessionId);
      if (!session) {
        return reply.code(404).send({ error: `Session not found: ${sessionId}` });
      }
      return getGitDiff(session.cwd);
    },
  );

  app.get<{ Querystring: { path?: string } }>(
    '/api/directories',
    { preHandler: requireBearerAuth },
    async (request, reply) => {
      try {
        return await listDirectories(request.query.path);
      } catch (err) {
        const status =
          err && typeof err === 'object' && 'statusCode' in err
            ? Number((err as { statusCode: number }).statusCode)
            : 400;
        return reply.code(status).send({
          error: err instanceof Error ? err.message : 'Failed to list directory',
        });
      }
    },
  );

  app.post<{ Body: CreateSessionBody }>(
    '/api/sessions',
    { preHandler: requireBearerAuth },
    async (request, reply) => {
      const body = request.body;
      if (!body || !body.agent || !adapters[body.agent]) {
        return reply.code(400).send({ error: 'Invalid or missing agent' });
      }
      if (!body.cwd || typeof body.cwd !== 'string') {
        return reply.code(400).send({ error: 'Invalid or missing cwd' });
      }
      if (body.accessMode !== undefined && !isValidAccessMode(body.accessMode)) {
        return reply.code(400).send({
          error: `Invalid accessMode. Expected one of: ${ACCESS_MODES.join(', ')}`,
        });
      }

      try {
        const stat = await fsp.stat(body.cwd);
        if (!stat.isDirectory()) {
          return reply.code(400).send({ error: `cwd is not a directory: ${body.cwd}` });
        }
      } catch {
        return reply.code(400).send({ error: `cwd does not exist: ${body.cwd}` });
      }

      const session = await adapters[body.agent].launchSession({
        cwd: body.cwd,
        prompt: body.prompt,
        command: body.command,
        accessMode: body.accessMode,
      });
      return reply.code(201).send({ session });
    },
  );

  app.patch<{ Params: { id: string }; Body: { accessMode?: unknown } }>(
    '/api/sessions/:id/mode',
    { preHandler: requireBearerAuth },
    async (request, reply) => {
      const sessionId = request.params.id;
      const body = request.body;
      if (!body || !isValidAccessMode(body.accessMode)) {
        return reply.code(400).send({
          error: `Invalid accessMode. Expected one of: ${ACCESS_MODES.join(', ')}`,
        });
      }

      const adapter = findAdapterForSession(sessionId);
      if (!adapter || !adapter.getSession(sessionId) || !adapter.setAccessMode) {
        return reply.code(404).send({ error: `Session not found: ${sessionId}` });
      }

      const session = adapter.setAccessMode(sessionId, body.accessMode);
      if (!session) {
        return reply.code(404).send({ error: `Session not found: ${sessionId}` });
      }
      return reply.code(200).send({ session });
    },
  );

  app.post<{
    Body: {
      agent?: unknown;
      summary?: unknown;
      commandOrDetail?: unknown;
      cwd?: unknown;
    };
  }>(
    '/api/debug/test-notification',
    { preHandler: requireBearerAuth },
    async (request, reply) => {
      const body = request.body ?? {};
      let agent: AgentKind = 'claude';
      if (body.agent !== undefined) {
        if (!isValidAgentKind(body.agent)) {
          return reply.code(400).send({
            error: `Invalid agent. Expected one of: ${VALID_AGENTS.join(', ')}`,
          });
        }
        agent = body.agent;
      }

      const summary =
        typeof body.summary === 'string' && body.summary.trim()
          ? body.summary.trim()
          : 'Test notification from Aether Bridge';
      const commandOrDetail =
        typeof body.commandOrDetail === 'string' && body.commandOrDetail.trim()
          ? body.commandOrDetail.trim()
          : 'echo "Testing Aether notification icon"';
      const cwd =
        typeof body.cwd === 'string' && body.cwd.trim() ? body.cwd.trim() : os.homedir();

      const approval: ApprovalRequest = {
        id: `test-notif-${crypto.randomUUID()}`,
        sessionId: `debug:${agent}:test`,
        agent,
        toolName: agent === 'pty' ? 'Shell' : 'Bash',
        summary,
        commandOrDetail,
        cwd,
        createdAt: new Date().toISOString(),
      };

      const clientsNotified = broadcast({ type: 'approval.requested', approval });
      return reply.code(200).send({ ok: true, clientsNotified, approval });
    },
  );

  // Loopback-only Claude Code hooks
  app.post('/internal/claude-hook/permission', { preHandler: requireLoopback }, async (request) => {
    const payload = (request.body ?? {}) as Record<string, unknown>;
    return claude.handlePermissionHook({
      session_id: typeof payload.session_id === 'string' ? payload.session_id : '',
      transcript_path:
        typeof payload.transcript_path === 'string' ? payload.transcript_path : undefined,
      cwd: typeof payload.cwd === 'string' ? payload.cwd : undefined,
      hook_event_name:
        typeof payload.hook_event_name === 'string' ? payload.hook_event_name : undefined,
      tool_name: typeof payload.tool_name === 'string' ? payload.tool_name : undefined,
      tool_input:
        payload.tool_input && typeof payload.tool_input === 'object'
          ? (payload.tool_input as Record<string, unknown>)
          : undefined,
    });
  });

  app.post('/internal/claude-hook/stop', { preHandler: requireLoopback }, async (request) => {
    const payload = (request.body ?? {}) as Record<string, unknown>;
    return claude.handleStopHook({
      session_id: typeof payload.session_id === 'string' ? payload.session_id : '',
      transcript_path:
        typeof payload.transcript_path === 'string' ? payload.transcript_path : undefined,
      cwd: typeof payload.cwd === 'string' ? payload.cwd : undefined,
      hook_event_name:
        typeof payload.hook_event_name === 'string' ? payload.hook_event_name : undefined,
      stop_hook_active: Boolean(payload.stop_hook_active),
    });
  });

  // WebSocket endpoint
  app.register(async (wsApp) => {
    wsApp.get<{ Querystring: { token?: string } }>(
      '/ws',
      {
        websocket: true,
        preHandler: async (request, reply) => {
          const queryToken = request.query?.token?.trim();
          const headerToken = extractBearerToken(request.headers.authorization);
          const provided = queryToken || headerToken;
          if (!provided || !safeEqualToken(provided, config.authToken)) {
            return reply.code(401).send({ error: 'Unauthorized' });
          }
        },
      },
      (socket) => {
        wsClients.add(socket);
        const subscribedSessions = new Set<string>();

        const send = (evt: ServerWsEvent) => {
          if (socket.readyState === 1) {
            socket.send(JSON.stringify(evt));
          }
        };

        send({
          type: 'hello',
          machineId: config.machineId,
          hostname: os.hostname(),
          version: 1,
        });

        const allSessions = getAllSessions();
        send({
          type: 'sessions.snapshot',
          sessions: allSessions.slice(0, 30),
          total: allSessions.length,
        });

        socket.on('message', async (rawData: Buffer | ArrayBuffer | Buffer[]) => {
          let msg: ClientWsEvent;
          try {
            msg = JSON.parse(rawData.toString()) as ClientWsEvent;
          } catch {
            send({ type: 'error', message: 'Invalid JSON message' });
            return;
          }

          try {
            switch (msg.type) {
              case 'ping': {
                send({ type: 'pong', ts: typeof msg.ts === 'number' ? msg.ts : Date.now() });
                break;
              }
              case 'session.subscribe': {
                subscribedSessions.add(msg.sessionId);
                const adapter = findAdapterForSession(msg.sessionId);
                const session = adapter?.getSession(msg.sessionId);
                if (session) {
                  send({ type: 'session.updated', session });
                }
                break;
              }
              case 'session.send': {
                const adapter = findAdapterForSession(msg.sessionId);
                if (!adapter || !adapter.getSession(msg.sessionId)) {
                  send({ type: 'error', message: `Session not found: ${msg.sessionId}` });
                  break;
                }
                await adapter.sendPrompt(msg.sessionId, msg.prompt);
                break;
              }
              case 'session.set_mode': {
                if (typeof msg.sessionId !== 'string' || !msg.sessionId) {
                  send({ type: 'error', message: 'Invalid or missing sessionId' });
                  break;
                }
                if (!isValidAccessMode(msg.accessMode)) {
                  send({
                    type: 'error',
                    message: `Invalid accessMode. Expected one of: ${ACCESS_MODES.join(', ')}`,
                  });
                  break;
                }
                const adapter = findAdapterForSession(msg.sessionId);
                if (!adapter || !adapter.getSession(msg.sessionId) || !adapter.setAccessMode) {
                  send({ type: 'error', message: `Session not found: ${msg.sessionId}` });
                  break;
                }
                const updated = adapter.setAccessMode(msg.sessionId, msg.accessMode);
                if (!updated) {
                  send({ type: 'error', message: `Session not found: ${msg.sessionId}` });
                }
                break;
              }
              case 'approval.decide': {
                if (
                  msg.decision !== 'allow' &&
                  msg.decision !== 'allow_session' &&
                  msg.decision !== 'deny'
                ) {
                  send({ type: 'error', message: `Invalid approval decision: ${String(msg.decision)}` });
                  break;
                }
                let resolved = false;
                for (const adapter of Object.values(adapters)) {
                  if (adapter.resolveApproval(msg.approvalId, msg.decision)) {
                    resolved = true;
                    break;
                  }
                }
                if (!resolved) {
                  if (typeof msg.approvalId === 'string' && msg.approvalId.startsWith('test-notif-')) {
                    broadcast({
                      type: 'approval.resolved',
                      approvalId: msg.approvalId,
                      sessionId: 'debug:test',
                      decision: msg.decision === 'deny' ? 'deny' : 'allow',
                    });
                  } else {
                    send({
                      type: 'error',
                      message: `Pending approval not found: ${msg.approvalId}`,
                    });
                  }
                }
                break;
              }
              case 'session.cancel': {
                const adapter = findAdapterForSession(msg.sessionId);
                if (adapter) {
                  await adapter.cancelSession(msg.sessionId);
                }
                break;
              }
              case 'pty.input': {
                pty.writeInput(msg.sessionId, msg.data);
                break;
              }
              case 'pty.resize': {
                pty.resize(msg.sessionId, msg.cols, msg.rows);
                break;
              }
              default: {
                send({ type: 'error', message: 'Unsupported message type' });
              }
            }
          } catch (err) {
            send({
              type: 'error',
              message: err instanceof Error ? err.message : 'Failed to handle event',
            });
          }
        });

        socket.on('close', () => {
          wsClients.delete(socket);
          subscribedSessions.clear();
          if (wsClients.size === 0) {
            claude.releasePendingApprovals();
          }
        });
      },
    );
  });

  const startAdapters = async () => {
    if (adaptersStarted) return;
    adaptersStarted = true;
    await Promise.all([claude.start(), agy.start(), codex.start(), pty.start()]);
  };

  const start = async (): Promise<string> => {
    await startAdapters();
    const address = await app.listen({ port: config.port, host });
    const parsed = app.server.address();
    const actualPort =
      parsed && typeof parsed === 'object' ? parsed.port : config.port;
    mdns = startMdnsBroadcaster({ ...config, port: actualPort });
    return address;
  };

  const stop = async (): Promise<void> => {
    if (mdns) {
      await mdns.stop();
      mdns = null;
    }
    for (const socket of wsClients) {
      try {
        socket.close();
      } catch {
        // ignore
      }
    }
    wsClients.clear();
    await Promise.all([claude.stop(), agy.stop(), codex.stop(), pty.stop()]);
    await app.close();
    adaptersStarted = false;
  };

  return {
    app,
    config,
    claude,
    agy,
    codex,
    pty,
    start,
    stop,
    getAllSessions,
  };
}
