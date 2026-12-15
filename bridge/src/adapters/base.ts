import type {
  AccessMode,
  AgentKind,
  ApprovalDecision,
  BridgeEventListener,
  ChatMessage,
  SessionSummary,
} from '../types.js';

export interface LaunchSessionOptions {
  cwd: string;
  prompt?: string;
  command?: string;
  accessMode?: AccessMode;
}

export interface AgentAdapter {
  readonly kind: AgentKind;
  start(): Promise<void>;
  stop(): Promise<void>;
  getSessions(): SessionSummary[];
  getSession(sessionId: string): SessionSummary | undefined;
  getMessages(sessionId: string): ChatMessage[] | Promise<ChatMessage[]>;
  sendPrompt(sessionId: string, prompt: string): Promise<ChatMessage | void>;
  launchSession(opts: LaunchSessionOptions): Promise<SessionSummary>;
  setAccessMode?(sessionId: string, accessMode: AccessMode): SessionSummary | undefined;
  cancelSession(sessionId: string): Promise<void>;
  resolveApproval(approvalId: string, decision: ApprovalDecision): boolean;
  onEvent(listener: BridgeEventListener): () => void;
}
