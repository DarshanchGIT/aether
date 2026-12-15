export type AgentKind = 'claude' | 'agy' | 'codex' | 'pty';
export type SessionOrigin = 'vscode' | 'cli' | 'acp' | 'app-server' | 'pty';
export type SessionStatus = 'needs_approval' | 'running' | 'idle' | 'error';
export type AccessMode = 'auto_edit' | 'full_auto' | 'ask';
export const ACCESS_MODES: readonly AccessMode[] = ['auto_edit', 'full_auto', 'ask'] as const;

export interface DiffStats {
  files: number;
  added: number;
  deleted: number;
  branch?: string | null;
}

export interface SessionSummary {
  id: string;
  agent: AgentKind;
  origin: SessionOrigin;
  title: string;
  cwd: string;
  status: SessionStatus;
  accessMode?: AccessMode;
  updatedAt: string;
  lastPreview?: string;
  pendingApproval?: ApprovalRequest | null;
  diffStats?: DiffStats | null;
}

export interface ChatMessage {
  id: string;
  sessionId: string;
  role: 'user' | 'assistant' | 'tool' | 'system';
  text: string;
  toolName?: string;
  toolInput?: Record<string, unknown>;
  timestamp: string;
  queued?: boolean;
}

export interface ApprovalRequest {
  id: string;
  sessionId: string;
  agent: AgentKind;
  toolName: string;
  summary: string;
  commandOrDetail: string;
  cwd: string;
  createdAt: string;
}

export interface DiffHunkLine {
  kind: 'ctx' | 'add' | 'del';
  lineNumber: string;
  text: string;
}

export interface DiffHunk {
  header: string;
  lines: DiffHunkLine[];
}

export interface FileDiff {
  path: string;
  status: 'modified' | 'added' | 'deleted' | 'renamed';
  added: number;
  deleted: number;
  hunks: DiffHunk[];
}

export interface GitDiffResponse {
  branch: string;
  files: FileDiff[];
  totalAdded: number;
  totalDeleted: number;
}

export interface DirectoryEntry {
  name: string;
  path: string;
  isGitRepo: boolean;
}

export interface DirectoryListingResponse {
  current: string;
  parent: string | null;
  entries: DirectoryEntry[];
}

export interface HealthResponse {
  ok: boolean;
  machineId: string;
  hostname: string;
  version: number;
  tailscaleIp: string | null;
}

export interface PairingPayload {
  v: 1;
  machineId: string;
  hostname: string;
  lanUrl: string;
  tailscaleUrl: string | null;
  token: string;
}

export interface BridgeConfig {
  machineId: string;
  authToken: string;
  port: number;
}

export interface CreateSessionBody {
  agent: AgentKind;
  cwd: string;
  prompt?: string;
  command?: string;
  accessMode?: AccessMode;
}

export interface ClaudePermissionHookPayload {
  session_id: string;
  transcript_path?: string;
  cwd?: string;
  hook_event_name?: string;
  tool_name?: string;
  tool_input?: Record<string, unknown>;
  permission_suggestions?: unknown[];
}

export interface ClaudeStopHookPayload {
  session_id: string;
  transcript_path?: string;
  cwd?: string;
  hook_event_name?: string;
  stop_hook_active?: boolean;
}

export type ApprovalDecision = 'allow' | 'allow_session' | 'deny';

export type ServerWsEvent =
  | {
      type: 'hello';
      machineId: string;
      hostname: string;
      version: number;
    }
  | {
      type: 'sessions.snapshot';
      sessions: SessionSummary[];
      total?: number;
    }
  | {
      type: 'session.updated';
      session: SessionSummary;
    }
  | {
      type: 'message.append';
      sessionId: string;
      message: ChatMessage;
    }
  | {
      type: 'message.delta';
      sessionId: string;
      messageId: string;
      delta: string;
    }
  | {
      type: 'approval.requested';
      approval: ApprovalRequest;
    }
  | {
      type: 'approval.resolved';
      approvalId: string;
      sessionId: string;
      decision: 'allow' | 'deny' | 'timeout';
    }
  | {
      type: 'pty.output';
      sessionId: string;
      data: string;
    }
  | {
      type: 'pong';
      ts: number;
    }
  | {
      type: 'error';
      message: string;
    };

export type ClientWsEvent =
  | {
      type: 'session.subscribe';
      sessionId: string;
    }
  | {
      type: 'session.send';
      sessionId: string;
      prompt: string;
    }
  | {
      type: 'session.set_mode';
      sessionId: string;
      accessMode: AccessMode;
    }
  | {
      type: 'approval.decide';
      approvalId: string;
      decision: ApprovalDecision;
    }
  | {
      type: 'session.cancel';
      sessionId: string;
    }
  | {
      type: 'pty.input';
      sessionId: string;
      data: string;
    }
  | {
      type: 'pty.resize';
      sessionId: string;
      cols: number;
      rows: number;
    }
  | {
      type: 'ping';
      ts: number;
    };

export type BridgeEventListener = (event: ServerWsEvent) => void;
