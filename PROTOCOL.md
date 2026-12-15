# PROTOCOL.md — Aether Wire Protocol (v1)

Both the Linux Host Bridge (`bridge/`) and the Flutter Android App (`app/`) MUST implement this exact contract.

## 1. Pairing & Discovery

### mDNS Service
- Service type: `_aether._tcp`
- Default port: `7777` (configurable via `AETHER_PORT`)
- TXT records: `machineId`, `hostname`, `version=1`

### QR Pairing Payload
The terminal QR encodes a compact deep-link URI for fast scanning:
```text
aether://p?i=<machineId>&h=<hostname>&l=<lanHostPort>[&s=<tsHostPort>]&t=<token>
```
where `l` and optional `s` strip the `http://` scheme (e.g. `192.168.1.10:7777`) using `URLSearchParams`.

Manual / JSON fallback payload:
```json
{
  "v": 1,
  "machineId": "uuid-v4",
  "hostname": "dev-laptop",
  "lanUrl": "http://192.168.1.10:7777",
  "tailscaleUrl": "http://100.64.0.10:7777",
  "token": "64-hex-char-secret"
}
```
*(When `tailscaleUrl` is unavailable on a host, it is `null` and `s` is omitted from the compact URI.)*

### Authentication
- All `/api/*` HTTP endpoints require header: `Authorization: Bearer <token>`.
- WebSocket `/ws` requires query param `?token=<token>` (or `Authorization: Bearer <token>` header).
- `/health` is unauthenticated and returns `{ "ok": true, "machineId": "...", "hostname": "...", "version": 1 }`.
- `/internal/*` endpoints ONLY accept connections from `127.0.0.1` / `::1` and require a local hook secret or loopback origin check.

## 2. Core Data Models

```ts
export type AgentKind = 'claude' | 'agy' | 'codex' | 'pty';
export type SessionOrigin = 'vscode' | 'cli' | 'acp' | 'app-server' | 'pty';
export type SessionStatus = 'needs_approval' | 'running' | 'idle' | 'error';
export type AccessMode = 'auto_edit' | 'full_auto' | 'ask';
export type ApprovalDecision = 'allow' | 'allow_session' | 'deny';

export interface SessionSummary {
  id: string;                 // Unique within host (e.g. claude:<uuid>, agy:<id>, codex:<id>, pty:<id>)
  agent: AgentKind;
  origin: SessionOrigin;
  title: string;              // Project/task label
  cwd: string;                // Absolute working directory on laptop
  status: SessionStatus;
  accessMode?: AccessMode;    // Permission mode for agent tool calls
  updatedAt: string;          // ISO-8601
  lastPreview?: string;       // Short 1-line summary of latest message/tool
  pendingApproval?: ApprovalRequest | null;
  diffStats?: { files: number; added: number; deleted: number } | null;
}

export interface ChatMessage {
  id: string;
  sessionId: string;
  role: 'user' | 'assistant' | 'tool' | 'system';
  text: string;
  toolName?: string;
  toolInput?: Record<string, unknown>;
  timestamp: string;
  queued?: boolean;           // True while waiting in Claude Stop-hook queue
}

export interface ApprovalRequest {
  id: string;                 // Unique approval request ID
  sessionId: string;
  agent: AgentKind;
  toolName: string;           // e.g. "Bash", "Edit", "Write"
  summary: string;            // Human-friendly 1-liner, e.g. "Run test suite in payments-api"
  commandOrDetail: string;    // Full unwrapped command or file edit target
  cwd: string;
  createdAt: string;
}

export interface FileDiff {
  path: string;
  status: 'modified' | 'added' | 'deleted' | 'renamed';
  added: number;
  deleted: number;
  hunks: Array<{
    header: string;           // e.g. "@@ -41,4 +41,7 @@"
    lines: Array<{
      kind: 'ctx' | 'add' | 'del';
      lineNumber: string;
      text: string;
    }>;
  }>;
}
```

## 3. REST Endpoints

| Method | Path | Auth | Response |
|---|---|---|---|
| `GET` | `/health` | None | `{ ok, machineId, hostname, version, tailscaleIp }` |
| `GET` | `/api/sessions` | Bearer | `{ sessions: SessionSummary[] }` |
| `GET` | `/api/sessions/:id/messages` | Bearer | `{ messages: ChatMessage[] }` |
| `GET` | `/api/sessions/:id/diff` | Bearer | `{ branch: string, files: FileDiff[], totalAdded: number, totalDeleted: number }` |
| `GET` | `/api/directories?path=<dir>` | Bearer | `{ current: string, parent: string | null, entries: Array<{ name: string, path: string, isGitRepo: boolean }> }` |
| `POST` | `/api/sessions` | Bearer | Body: `{ agent: AgentKind, cwd: string, prompt?: string, command?: string, accessMode?: AccessMode }` → `{ session: SessionSummary }` |
| `PATCH` | `/api/sessions/:id/mode` | Bearer | Body: `{ accessMode: AccessMode }` → `{ session: SessionSummary }` |
| `POST` | `/internal/claude-hook/permission` | Loopback | Body: Claude Code `PermissionRequest` stdin JSON → Blocks until phone decides (max 110s) → returns Claude hook decision JSON or `{}` on timeout |
| `POST` | `/internal/claude-hook/stop` | Loopback | Body: Claude Code `Stop` stdin JSON → If queued prompt exists and `!stop_hook_active`, pops it & returns `{ "decision": "block", "reason": "<prompt>" }`, else `{}` |

## 4. WebSocket Events (`/ws?token=<token>`)

### Server → Phone
```json
{ "type": "hello", "machineId": "...", "hostname": "...", "version": 1 }
{ "type": "sessions.snapshot", "sessions": [ ...SessionSummary ] }
{ "type": "session.updated", "session": { ...SessionSummary } }
{ "type": "message.append", "sessionId": "...", "message": { ...ChatMessage } }
{ "type": "message.delta", "sessionId": "...", "messageId": "...", "delta": "..." }
{ "type": "approval.requested", "approval": { ...ApprovalRequest } }
{ "type": "approval.resolved", "approvalId": "...", "sessionId": "...", "decision": "allow" | "deny" | "timeout" }
{ "type": "pty.output", "sessionId": "...", "data": "<ansi-chunk>" }
{ "type": "pong", "ts": 1700000000000 }
{ "type": "error", "message": "..." }
```

### Phone → Server
```json
{ "type": "session.subscribe", "sessionId": "..." }
{ "type": "session.send", "sessionId": "...", "prompt": "..." }
{ "type": "session.set_mode", "sessionId": "...", "accessMode": "auto_edit" | "full_auto" | "ask" }
{ "type": "approval.decide", "approvalId": "...", "decision": "allow" | "allow_session" | "deny" }
{ "type": "session.cancel", "sessionId": "..." }
{ "type": "pty.input", "sessionId": "...", "data": "..." }
{ "type": "pty.resize", "sessionId": "...", "cols": 80, "rows": 24 }
{ "type": "ping", "ts": 1700000000000 }
```
