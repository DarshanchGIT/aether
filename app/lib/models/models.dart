import 'dart:convert';

/// Root navigation tabs hosted by [HomeShell] and [FloatingDock].
enum AetherTab { home, sessions, changes, chat }

/// Supported AI coding agents and shell backends on a paired Linux host.
enum AgentKind {
  claude('claude', 'Claude'),
  agy('agy', 'Gemini'),
  codex('codex', 'Codex'),
  pty('pty', 'Shell');

  const AgentKind(this.wireValue, this.displayName);

  final String wireValue;
  final String displayName;

  static AgentKind fromWire(String? value) {
    return AgentKind.values.firstWhere(
      (e) => e.wireValue == value,
      orElse: () => AgentKind.claude,
    );
  }
}

/// Origin runtime that spawned or owns a session on the laptop.
enum SessionOrigin {
  vscode('vscode', 'VS Code'),
  cli('cli', 'CLI'),
  acp('acp', 'ACP'),
  appServer('app-server', 'App Server'),
  pty('pty', 'PTY');

  const SessionOrigin(this.wireValue, this.displayName);

  final String wireValue;
  final String displayName;

  static SessionOrigin fromWire(String? value) {
    return SessionOrigin.values.firstWhere(
      (e) => e.wireValue == value,
      orElse: () => SessionOrigin.cli,
    );
  }
}

/// Lifecycle state of an agent session.
enum SessionStatus {
  needsApproval('needs_approval', 'Needs approval'),
  running('running', 'Running'),
  idle('idle', 'Idle'),
  error('error', 'Error');

  const SessionStatus(this.wireValue, this.label);

  final String wireValue;
  final String label;

  static SessionStatus fromWire(String? value) {
    return SessionStatus.values.firstWhere(
      (e) => e.wireValue == value,
      orElse: () => SessionStatus.idle,
    );
  }

  /// Fleet triage ordering: approvals first, then running, idle, error.
  int get triageRank => switch (this) {
    SessionStatus.needsApproval => 0,
    SessionStatus.running => 1,
    SessionStatus.idle => 2,
    SessionStatus.error => 3,
  };
}

/// Permission / autonomy mode controlling how an agent handles edits and commands.
enum AccessMode {
  autoEdit(
    'auto_edit',
    'Auto-Edit',
    'Auto-Edit',
    'Edits files automatically; asks before shell commands.',
  ),
  fullAuto(
    'full_auto',
    'Full Auto',
    'Full Auto',
    'Runs edits and commands autonomously without asking.',
  ),
  ask(
    'ask',
    'Ask All',
    'Ask',
    'Asks your approval before every file edit and command.',
  );

  const AccessMode(
    this.wireName,
    this.displayName,
    this.shortLabel,
    this.description,
  );

  final String wireName;
  final String displayName;
  final String shortLabel;
  final String description;

  static AccessMode fromWire(
    String? raw, {
    AccessMode fallback = AccessMode.ask,
  }) {
    return AccessMode.values.firstWhere(
      (e) => e.wireName == raw,
      orElse: () => fallback,
    );
  }
}

/// Active transport route to a paired Linux laptop.
enum ConnectionRoute {
  lan('LAN'),
  tailscale('Tailscale'),
  paused('Paused'),
  offline('Offline');

  const ConnectionRoute(this.label);

  final String label;
}

/// Role of a chat message inside a session transcript.
enum ChatRole {
  user('user'),
  assistant('assistant'),
  tool('tool'),
  system('system');

  const ChatRole(this.wireValue);

  final String wireValue;

  static ChatRole fromWire(String? value) {
    return ChatRole.values.firstWhere(
      (e) => e.wireValue == value,
      orElse: () => ChatRole.assistant,
    );
  }
}

/// Git file status inside a diff response.
enum DiffFileStatus {
  modified('modified'),
  added('added'),
  deleted('deleted'),
  renamed('renamed');

  const DiffFileStatus(this.wireValue);

  final String wireValue;

  static DiffFileStatus fromWire(String? value) {
    return DiffFileStatus.values.firstWhere(
      (e) => e.wireValue == value,
      orElse: () => DiffFileStatus.modified,
    );
  }
}

/// Line classification inside a unified diff hunk.
enum DiffLineKind {
  ctx('ctx'),
  add('add'),
  del('del');

  const DiffLineKind(this.wireValue);

  final String wireValue;

  static DiffLineKind fromWire(String? value) {
    return DiffLineKind.values.firstWhere(
      (e) => e.wireValue == value,
      orElse: () => DiffLineKind.ctx,
    );
  }
}

/// Paired Linux workstation credentials and endpoints from QR onboarding.
class PairedHost {
  const PairedHost({
    this.v = 1,
    required this.machineId,
    required this.hostname,
    required this.lanUrl,
    this.tailscaleUrl,
    required this.token,
    this.paused = false,
  });

  final int v;
  final String machineId;
  final String hostname;
  final String lanUrl;
  final String? tailscaleUrl;
  final String token;
  final bool paused;

  factory PairedHost.fromJson(Map<String, dynamic> json) {
    final lanRaw = (json['lanUrl'] as String? ?? '').trim();
    final tsRaw = (json['tailscaleUrl'] as String?)?.trim();
    return PairedHost(
      v: (json['v'] as num?)?.toInt() ?? 1,
      machineId: json['machineId'] as String? ?? '',
      hostname: json['hostname'] as String? ?? 'linux-host',
      lanUrl: _stripTrailingSlash(lanRaw),
      tailscaleUrl: (tsRaw == null || tsRaw.isEmpty)
          ? null
          : _stripTrailingSlash(tsRaw),
      token: json['token'] as String? ?? '',
      paused: json['paused'] == true,
    );
  }

  /// Parses either a compact `aether://p?...` pairing URI or the JSON payload
  /// specified in PROTOCOL.md.
  factory PairedHost.fromQrPayload(String rawPayload) {
    final trimmed = rawPayload.trim();
    if (trimmed.startsWith('aether://')) {
      final uri = Uri.tryParse(trimmed);
      if (uri == null ||
          uri.scheme != 'aether' ||
          (uri.host != 'p' && uri.path != '/p')) {
        throw const FormatException('Invalid Aether pairing URI.');
      }
      final qp = uri.queryParameters;
      final machineId = (qp['i'] ?? '').trim();
      final hostnameRaw = (qp['h'] ?? '').trim();
      final lanRaw = (qp['l'] ?? '').trim();
      final tsRaw = (qp['s'] ?? '').trim();
      final token = (qp['t'] ?? '').trim();

      if (machineId.isEmpty || lanRaw.isEmpty || token.isEmpty) {
        throw const FormatException(
          'Pairing payload is missing machineId, lanUrl, or token.',
        );
      }

      return PairedHost(
        v: int.tryParse(qp['v'] ?? '') ?? 1,
        machineId: machineId,
        hostname: hostnameRaw.isEmpty ? 'linux-host' : hostnameRaw,
        lanUrl: _stripTrailingSlash(_ensureHttpScheme(lanRaw)),
        tailscaleUrl: tsRaw.isEmpty
            ? null
            : _stripTrailingSlash(_ensureHttpScheme(tsRaw)),
        token: token,
      );
    }

    final decoded = jsonDecode(trimmed);
    if (decoded is! Map<String, dynamic>) {
      throw const FormatException('Pairing payload must be a JSON object.');
    }
    final host = PairedHost.fromJson(decoded);
    if (host.machineId.isEmpty || host.lanUrl.isEmpty || host.token.isEmpty) {
      throw const FormatException(
        'Pairing payload is missing machineId, lanUrl, or token.',
      );
    }
    return host;
  }

  Map<String, dynamic> toJson() => {
    'v': v,
    'machineId': machineId,
    'hostname': hostname,
    'lanUrl': lanUrl,
    'tailscaleUrl': tailscaleUrl,
    'token': token,
    'paused': paused,
  };

  PairedHost copyWith({
    int? v,
    String? machineId,
    String? hostname,
    String? lanUrl,
    String? tailscaleUrl,
    bool clearTailscaleUrl = false,
    String? token,
    bool? paused,
  }) {
    return PairedHost(
      v: v ?? this.v,
      machineId: machineId ?? this.machineId,
      hostname: hostname ?? this.hostname,
      lanUrl: lanUrl != null ? _stripTrailingSlash(lanUrl) : this.lanUrl,
      tailscaleUrl: clearTailscaleUrl
          ? null
          : (tailscaleUrl != null
                ? _stripTrailingSlash(tailscaleUrl)
                : this.tailscaleUrl),
      token: token ?? this.token,
      paused: paused ?? this.paused,
    );
  }

  static String _ensureHttpScheme(String hostOrUrl) {
    if (hostOrUrl.startsWith('http://') || hostOrUrl.startsWith('https://')) {
      return hostOrUrl;
    }
    return 'http://$hostOrUrl';
  }

  static String _stripTrailingSlash(String url) =>
      url.endsWith('/') ? url.substring(0, url.length - 1) : url;
}

/// Summary line counts for git changes on a session.
class DiffStats {
  const DiffStats({
    required this.files,
    required this.added,
    required this.deleted,
    this.branch,
  });

  final int files;
  final int added;
  final int deleted;
  final String? branch;

  factory DiffStats.fromJson(Map<String, dynamic> json) {
    return DiffStats(
      files: (json['files'] as num?)?.toInt() ?? 0,
      added: (json['added'] as num?)?.toInt() ?? 0,
      deleted: (json['deleted'] as num?)?.toInt() ?? 0,
      branch: json['branch'] as String?,
    );
  }

  Map<String, dynamic> toJson() => {
    'files': files,
    'added': added,
    'deleted': deleted,
    if (branch != null) 'branch': branch,
  };
}

/// Pending tool execution permission request blocking an agent session.
class ApprovalRequest {
  const ApprovalRequest({
    required this.id,
    required this.sessionId,
    required this.agent,
    required this.toolName,
    required this.summary,
    required this.commandOrDetail,
    required this.cwd,
    required this.createdAt,
  });

  final String id;
  final String sessionId;
  final AgentKind agent;
  final String toolName;
  final String summary;
  final String commandOrDetail;
  final String cwd;
  final DateTime createdAt;

  factory ApprovalRequest.fromJson(Map<String, dynamic> json) {
    return ApprovalRequest(
      id: json['id'] as String? ?? '',
      sessionId: json['sessionId'] as String? ?? '',
      agent: AgentKind.fromWire(json['agent'] as String?),
      toolName: json['toolName'] as String? ?? 'Tool',
      summary: json['summary'] as String? ?? '',
      commandOrDetail: json['commandOrDetail'] as String? ?? '',
      cwd: json['cwd'] as String? ?? '',
      createdAt:
          DateTime.tryParse(json['createdAt'] as String? ?? '') ??
          DateTime.now().toUtc(),
    );
  }

  Map<String, dynamic> toJson() => {
    'id': id,
    'sessionId': sessionId,
    'agent': agent.wireValue,
    'toolName': toolName,
    'summary': summary,
    'commandOrDetail': commandOrDetail,
    'cwd': cwd,
    'createdAt': createdAt.toUtc().toIso8601String(),
  };
}

/// Summary of an active or recent coding agent session.
class SessionSummary {
  const SessionSummary({
    required this.id,
    required this.agent,
    required this.origin,
    required this.title,
    required this.cwd,
    required this.status,
    required this.updatedAt,
    this.accessMode = AccessMode.ask,
    this.lastPreview,
    this.pendingApproval,
    this.diffStats,
  });

  final String id;
  final AgentKind agent;
  final SessionOrigin origin;
  final String title;
  final String cwd;
  final SessionStatus status;
  final DateTime updatedAt;
  final AccessMode accessMode;
  final String? lastPreview;
  final ApprovalRequest? pendingApproval;
  final DiffStats? diffStats;

  factory SessionSummary.fromJson(Map<String, dynamic> json) {
    final pendingJson = json['pendingApproval'];
    final diffJson = json['diffStats'];
    return SessionSummary(
      id: json['id'] as String? ?? '',
      agent: AgentKind.fromWire(json['agent'] as String?),
      origin: SessionOrigin.fromWire(json['origin'] as String?),
      title: json['title'] as String? ?? 'Untitled session',
      cwd: json['cwd'] as String? ?? '',
      status: SessionStatus.fromWire(json['status'] as String?),
      updatedAt:
          DateTime.tryParse(json['updatedAt'] as String? ?? '') ??
          DateTime.now().toUtc(),
      accessMode: AccessMode.fromWire(json['accessMode'] as String?),
      lastPreview: json['lastPreview'] as String?,
      pendingApproval: pendingJson is Map<String, dynamic>
          ? ApprovalRequest.fromJson(pendingJson)
          : null,
      diffStats: diffJson is Map<String, dynamic>
          ? DiffStats.fromJson(diffJson)
          : null,
    );
  }

  Map<String, dynamic> toJson() => {
    'id': id,
    'agent': agent.wireValue,
    'origin': origin.wireValue,
    'title': title,
    'cwd': cwd,
    'status': status.wireValue,
    'updatedAt': updatedAt.toUtc().toIso8601String(),
    'accessMode': accessMode.wireName,
    if (lastPreview != null) 'lastPreview': lastPreview,
    'pendingApproval': pendingApproval?.toJson(),
    'diffStats': diffStats?.toJson(),
  };

  SessionSummary copyWith({
    String? id,
    AgentKind? agent,
    SessionOrigin? origin,
    String? title,
    String? cwd,
    SessionStatus? status,
    DateTime? updatedAt,
    AccessMode? accessMode,
    String? lastPreview,
    ApprovalRequest? pendingApproval,
    bool clearPendingApproval = false,
    DiffStats? diffStats,
  }) {
    return SessionSummary(
      id: id ?? this.id,
      agent: agent ?? this.agent,
      origin: origin ?? this.origin,
      title: title ?? this.title,
      cwd: cwd ?? this.cwd,
      status: status ?? this.status,
      updatedAt: updatedAt ?? this.updatedAt,
      accessMode: accessMode ?? this.accessMode,
      lastPreview: lastPreview ?? this.lastPreview,
      pendingApproval: clearPendingApproval
          ? null
          : (pendingApproval ?? this.pendingApproval),
      diffStats: diffStats ?? this.diffStats,
    );
  }
}

/// A transcript item inside a coding agent session.
class ChatMessage {
  const ChatMessage({
    required this.id,
    required this.sessionId,
    required this.role,
    required this.text,
    this.toolName,
    this.toolInput,
    required this.timestamp,
    this.queued = false,
  });

  final String id;
  final String sessionId;
  final ChatRole role;
  final String text;
  final String? toolName;
  final Map<String, dynamic>? toolInput;
  final DateTime timestamp;
  final bool queued;

  factory ChatMessage.fromJson(Map<String, dynamic> json) {
    final rawInput = json['toolInput'];
    return ChatMessage(
      id: json['id'] as String? ?? '',
      sessionId: json['sessionId'] as String? ?? '',
      role: ChatRole.fromWire(json['role'] as String?),
      text: json['text'] as String? ?? '',
      toolName: json['toolName'] as String?,
      toolInput: rawInput is Map<String, dynamic>
          ? Map<String, dynamic>.from(rawInput)
          : (rawInput is Map ? Map<String, dynamic>.from(rawInput) : null),
      timestamp:
          DateTime.tryParse(json['timestamp'] as String? ?? '') ??
          DateTime.now().toUtc(),
      queued: json['queued'] as bool? ?? false,
    );
  }

  Map<String, dynamic> toJson() => {
    'id': id,
    'sessionId': sessionId,
    'role': role.wireValue,
    'text': text,
    if (toolName != null) 'toolName': toolName,
    if (toolInput != null) 'toolInput': toolInput,
    'timestamp': timestamp.toUtc().toIso8601String(),
    if (queued) 'queued': queued,
  };

  ChatMessage copyWith({
    String? id,
    String? sessionId,
    ChatRole? role,
    String? text,
    String? toolName,
    Map<String, dynamic>? toolInput,
    DateTime? timestamp,
    bool? queued,
  }) {
    return ChatMessage(
      id: id ?? this.id,
      sessionId: sessionId ?? this.sessionId,
      role: role ?? this.role,
      text: text ?? this.text,
      toolName: toolName ?? this.toolName,
      toolInput: toolInput ?? this.toolInput,
      timestamp: timestamp ?? this.timestamp,
      queued: queued ?? this.queued,
    );
  }
}

/// Single line inside a unified diff hunk.
class DiffLine {
  const DiffLine({
    required this.kind,
    required this.lineNumber,
    required this.text,
  });

  final DiffLineKind kind;
  final String lineNumber;
  final String text;

  factory DiffLine.fromJson(Map<String, dynamic> json) {
    return DiffLine(
      kind: DiffLineKind.fromWire(json['kind'] as String?),
      lineNumber: json['lineNumber']?.toString() ?? '',
      text: json['text'] as String? ?? '',
    );
  }

  Map<String, dynamic> toJson() => {
    'kind': kind.wireValue,
    'lineNumber': lineNumber,
    'text': text,
  };
}

/// Unified diff hunk inside a [FileDiff].
class DiffHunk {
  const DiffHunk({required this.header, required this.lines});

  final String header;
  final List<DiffLine> lines;

  factory DiffHunk.fromJson(Map<String, dynamic> json) {
    final rawLines = json['lines'] as List<dynamic>? ?? const [];
    return DiffHunk(
      header: json['header'] as String? ?? '',
      lines: rawLines
          .whereType<Map>()
          .map((e) => DiffLine.fromJson(Map<String, dynamic>.from(e)))
          .toList(growable: false),
    );
  }

  Map<String, dynamic> toJson() => {
    'header': header,
    'lines': lines.map((l) => l.toJson()).toList(growable: false),
  };
}

/// Per-file diff returned by `/api/sessions/:id/diff`.
class FileDiff {
  const FileDiff({
    required this.path,
    required this.status,
    required this.added,
    required this.deleted,
    required this.hunks,
  });

  final String path;
  final DiffFileStatus status;
  final int added;
  final int deleted;
  final List<DiffHunk> hunks;

  String get fileName {
    final idx = path.lastIndexOf('/');
    return idx >= 0 && idx < path.length - 1 ? path.substring(idx + 1) : path;
  }

  factory FileDiff.fromJson(Map<String, dynamic> json) {
    final rawHunks = json['hunks'] as List<dynamic>? ?? const [];
    return FileDiff(
      path: json['path'] as String? ?? '',
      status: DiffFileStatus.fromWire(json['status'] as String?),
      added: (json['added'] as num?)?.toInt() ?? 0,
      deleted: (json['deleted'] as num?)?.toInt() ?? 0,
      hunks: rawHunks
          .whereType<Map>()
          .map((e) => DiffHunk.fromJson(Map<String, dynamic>.from(e)))
          .toList(growable: false),
    );
  }

  Map<String, dynamic> toJson() => {
    'path': path,
    'status': status.wireValue,
    'added': added,
    'deleted': deleted,
    'hunks': hunks.map((h) => h.toJson()).toList(growable: false),
  };
}

/// Complete diff payload for a session workspace.
class SessionDiffResponse {
  const SessionDiffResponse({
    required this.branch,
    required this.files,
    required this.totalAdded,
    required this.totalDeleted,
  });

  final String branch;
  final List<FileDiff> files;
  final int totalAdded;
  final int totalDeleted;

  factory SessionDiffResponse.fromJson(Map<String, dynamic> json) {
    final rawFiles = json['files'] as List<dynamic>? ?? const [];
    return SessionDiffResponse(
      branch: json['branch'] as String? ?? 'HEAD',
      files: rawFiles
          .whereType<Map>()
          .map((e) => FileDiff.fromJson(Map<String, dynamic>.from(e)))
          .toList(growable: false),
      totalAdded: (json['totalAdded'] as num?)?.toInt() ?? 0,
      totalDeleted: (json['totalDeleted'] as num?)?.toInt() ?? 0,
    );
  }
}

/// Single subdirectory entry returned by `/api/directories`.
class DirectoryEntry {
  const DirectoryEntry({
    required this.name,
    required this.path,
    required this.isGitRepo,
  });

  final String name;
  final String path;
  final bool isGitRepo;

  factory DirectoryEntry.fromJson(Map<String, dynamic> json) {
    return DirectoryEntry(
      name: json['name'] as String? ?? '',
      path: json['path'] as String? ?? '',
      isGitRepo: json['isGitRepo'] as bool? ?? false,
    );
  }

  Map<String, dynamic> toJson() => {
    'name': name,
    'path': path,
    'isGitRepo': isGitRepo,
  };
}

/// Remote directory listing returned by `/api/directories`.
class DirectoryListing {
  const DirectoryListing({
    required this.current,
    this.parent,
    required this.entries,
  });

  final String current;
  final String? parent;
  final List<DirectoryEntry> entries;

  factory DirectoryListing.fromJson(Map<String, dynamic> json) {
    final rawEntries = json['entries'] as List<dynamic>? ?? const [];
    return DirectoryListing(
      current: json['current'] as String? ?? '/',
      parent: json['parent'] as String?,
      entries: rawEntries
          .whereType<Map>()
          .map((e) => DirectoryEntry.fromJson(Map<String, dynamic>.from(e)))
          .toList(growable: false),
    );
  }

  Map<String, dynamic> toJson() => {
    'current': current,
    'parent': parent,
    'entries': entries.map((e) => e.toJson()).toList(growable: false),
  };
}

/// Fleet-wide session reference binding a [SessionSummary] to its owning [PairedHost].
class HostSessionRef {
  const HostSessionRef({
    required this.host,
    required this.session,
    required this.route,
  });

  final PairedHost host;
  final SessionSummary session;
  final ConnectionRoute route;
}

/// Paginated session response returned by `/api/sessions`.
class PagedSessionsResult {
  const PagedSessionsResult({
    required this.sessions,
    required this.total,
    required this.hasMore,
    required this.offset,
    required this.limit,
  });

  final List<SessionSummary> sessions;
  final int total;
  final bool hasMore;
  final int offset;
  final int limit;
}

/// Recent project workspace grouped by `(machineId, cwd)`.
class ProjectGroup {
  const ProjectGroup({
    required this.projectName,
    required this.shortPath,
    required this.cwd,
    required this.host,
    required this.route,
    required this.activeCount,
    required this.totalCount,
    required this.agents,
    required this.latestUpdatedAt,
    this.branch,
    this.addedLines = 0,
    this.deletedLines = 0,
    this.isPinned = false,
  });

  final String projectName;
  final String shortPath;
  final String cwd;
  final PairedHost host;
  final ConnectionRoute route;
  final int activeCount;
  final int totalCount;
  final List<AgentKind> agents;
  final DateTime latestUpdatedAt;
  final String? branch;
  final int addedLines;
  final int deletedLines;
  final bool isPinned;
}

/// User-pinned project directory displayed at the top of Home Projects.
class PinnedProject {
  const PinnedProject({
    required this.machineId,
    required this.cwd,
    required this.projectName,
    required this.pinnedAt,
  });

  final String machineId;
  final String cwd;
  final String projectName;
  final DateTime pinnedAt;

  String get key => '$machineId|$cwd';

  factory PinnedProject.fromJson(Map<String, dynamic> json) {
    final cwd = (json['cwd'] as String? ?? '').trim();
    final rawName = (json['projectName'] as String? ?? '').trim();
    final segments = cwd.split('/').where((s) => s.isNotEmpty).toList();
    final fallbackName = segments.isEmpty ? cwd : segments.last;
    return PinnedProject(
      machineId: json['machineId'] as String? ?? '',
      cwd: cwd,
      projectName: rawName.isNotEmpty ? rawName : fallbackName,
      pinnedAt:
          DateTime.tryParse(json['pinnedAt'] as String? ?? '') ??
          DateTime.now().toUtc(),
    );
  }

  Map<String, dynamic> toJson() => {
    'machineId': machineId,
    'cwd': cwd,
    'projectName': projectName,
    'pinnedAt': pinnedAt.toUtc().toIso8601String(),
  };
}
