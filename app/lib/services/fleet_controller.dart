import 'dart:async';
import 'dart:math' as math;

import 'package:bonsoir/bonsoir.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;

import '../models/models.dart';
import 'host_connection.dart';
import 'host_storage.dart';
import 'notification_service.dart';
import 'sample_fleet.dart';

/// Multi-laptop fleet state coordinator:
/// - Maintains one [HostConnection] per paired workstation
/// - Listens for `_aether._tcp` mDNS announcements to auto-refresh LAN IPs
/// - Aggregates & triages all sessions (`needs_approval` -> `running` -> `idle` -> `error`)
/// - Fires local notifications on new `approval.requested` events
/// - Supports optional "Preview Sample Workspace" mode when 0 laptops are paired
class FleetController extends ChangeNotifier {
  FleetController({
    HostStorage? storage,
    NotificationService? notifications,
    this._httpClient,
    this._webSocketFactory,
    this._enableMdns = true,
  }) : _storage = storage ?? SecureHostStorage(),
       _notifications = notifications ?? NotificationService();

  final HostStorage _storage;
  final NotificationService _notifications;
  final http.Client? _httpClient;
  final WebSocketChannelFactory? _webSocketFactory;
  final bool _enableMdns;

  final List<PairedHost> _hosts = [];
  final List<PinnedProject> _pinnedProjects = [];
  final Map<String, HostConnection> _connections = {};
  ThemeMode _themeMode = ThemeMode.dark;
  AccessMode _defaultAccessMode = AccessMode.autoEdit;
  bool _initialized = false;
  bool _previewSampleMode = false;
  bool _loadingMoreSessions = false;

  String? _activeHostId;
  String? _activeSessionId;
  VoidCallback? _onOpenActiveSessionFromNotification;

  // Sample mode mutable state so Allow/Decline/Send work interactively in preview.
  final Map<String, List<SessionSummary>> _sampleSessions = {};
  final Map<String, List<ChatMessage>> _sampleMessages = {};
  final Map<String, String> _samplePty = {};
  final Set<String> _samplePausedHostIds = {};

  BonsoirDiscovery? _mdnsDiscovery;
  StreamSubscription<BonsoirDiscoveryEvent>? _mdnsSub;

  bool get initialized => _initialized;
  ThemeMode get themeMode => _themeMode;
  AccessMode get defaultAccessMode => _defaultAccessMode;
  bool get isDarkMode => _themeMode == ThemeMode.dark;
  bool get previewSampleMode => _previewSampleMode && _hosts.isEmpty;
  bool get isLoadingMoreSessions => _loadingMoreSessions;

  int get totalSessionCount {
    if (previewSampleMode) return allSessions.length;
    var total = 0;
    for (final h in _hosts) {
      final conn = _connections[h.machineId];
      if (conn == null) continue;
      total += math.max(conn.totalSessions, conn.sessions.length);
    }
    return total;
  }

  bool get hasMoreRemoteSessions {
    if (previewSampleMode) return false;
    return _connections.values.any((c) => c.hasMoreSessions);
  }

  List<PairedHost> get hosts => previewSampleMode
      ? SampleFleet.hosts
      : List.unmodifiable(_hosts);

  List<PinnedProject> get pinnedProjects => List.unmodifiable(_pinnedProjects);

  bool isProjectPinned(String machineId, String cwd) {
    final normalized = cwd.trim();
    if (machineId.isEmpty || normalized.isEmpty) return false;
    return _pinnedProjects.any(
      (p) => p.machineId == machineId && p.cwd == normalized,
    );
  }

  Future<void> togglePinProject({
    required String machineId,
    required String cwd,
    String? projectName,
  }) async {
    final normalized = cwd.trim();
    if (machineId.isEmpty || normalized.isEmpty) return;

    final existingIdx = _pinnedProjects.indexWhere(
      (p) => p.machineId == machineId && p.cwd == normalized,
    );
    if (existingIdx >= 0) {
      _pinnedProjects.removeAt(existingIdx);
    } else {
      final trimmedName = projectName?.trim();
      _pinnedProjects.add(
        PinnedProject(
          machineId: machineId,
          cwd: normalized,
          projectName: (trimmedName != null && trimmedName.isNotEmpty)
              ? trimmedName
              : _extractProjectName(normalized),
          pinnedAt: DateTime.now().toUtc(),
        ),
      );
    }
    notifyListeners();
    await _storage.savePinnedProjects(_pinnedProjects);
  }

  int get pairedHostCount => hosts.length;

  bool isHostPaused(String machineId) {
    if (previewSampleMode) {
      return _samplePausedHostIds.contains(machineId);
    }
    final conn = _connections[machineId];
    if (conn != null) return conn.isPaused;
    for (final h in _hosts) {
      if (h.machineId == machineId) return h.paused;
    }
    return false;
  }

  bool get allHostsPaused =>
      hosts.isNotEmpty && hosts.every((h) => isHostPaused(h.machineId));

  int get onlineHostCount {
    var count = 0;
    for (final h in hosts) {
      final route = routeForHost(h.machineId);
      if (route == ConnectionRoute.lan || route == ConnectionRoute.tailscale) {
        count++;
      }
    }
    return count;
  }

  ConnectionRoute routeForHost(String machineId) {
    if (previewSampleMode) {
      if (_samplePausedHostIds.contains(machineId)) {
        return ConnectionRoute.paused;
      }
      return SampleFleet.routes[machineId] ?? ConnectionRoute.lan;
    }
    if (isHostPaused(machineId)) {
      return ConnectionRoute.paused;
    }
    return _connections[machineId]?.route ?? ConnectionRoute.offline;
  }

  HostConnection? connectionFor(String machineId) => _connections[machineId];

  bool get hasAnyTailscaleRoute {
    for (final h in hosts) {
      if (routeForHost(h.machineId) == ConnectionRoute.tailscale) {
        return true;
      }
    }
    return false;
  }

  List<String> get tailscaleHostnames => [
    for (final h in hosts)
      if (routeForHost(h.machineId) == ConnectionRoute.tailscale) h.hostname,
  ];

  /// All sessions across all hosts sorted by triage priority then recency.
  List<HostSessionRef> get allSessions {
    final items = <HostSessionRef>[];
    if (previewSampleMode) {
      for (final h in SampleFleet.hosts) {
        final list = _sampleSessions[h.machineId] ?? const [];
        final route = routeForHost(h.machineId);
        for (final s in list) {
          items.add(HostSessionRef(host: h, session: s, route: route));
        }
      }
    } else {
      for (final h in _hosts) {
        final conn = _connections[h.machineId];
        if (conn == null) continue;
        for (final s in conn.sessions) {
          items.add(HostSessionRef(host: h, session: s, route: conn.route));
        }
      }
    }

    items.sort((a, b) {
      final rankCmp = a.session.status.triageRank.compareTo(
        b.session.status.triageRank,
      );
      if (rankCmp != 0) return rankCmp;
      return b.session.updatedAt.compareTo(a.session.updatedAt);
    });
    return items;
  }

  List<HostSessionRef> get pendingApprovals => allSessions
      .where(
        (item) =>
            item.session.status == SessionStatus.needsApproval &&
            item.session.pendingApproval != null,
      )
      .toList(growable: false);

  /// Recent project directories grouped by `(machineId, cwd)` ordered by pin & latest activity.
  List<ProjectGroup> get recentProjects {
    final grouped = <String, List<HostSessionRef>>{};
    for (final item in allSessions) {
      final cwd = item.session.cwd.trim();
      if (cwd.isEmpty) continue;
      final key = '${item.host.machineId}|$cwd';
      grouped.putIfAbsent(key, () => []).add(item);
    }

    final pinByKey = <String, PinnedProject>{
      for (final pin in _pinnedProjects) pin.key: pin,
    };

    final projects = <ProjectGroup>[];
    for (final mapEntry in grouped.entries) {
      final entry = mapEntry.value;
      entry.sort((a, b) => b.session.updatedAt.compareTo(a.session.updatedAt));
      final latest = entry.first;
      final cwd = latest.session.cwd.trim();
      final agents = <AgentKind>[];
      var activeCount = 0;
      String? branch;
      var addedLines = 0;
      var deletedLines = 0;
      var hasDiff = false;
      for (final ref in entry) {
        if (!agents.contains(ref.session.agent)) {
          agents.add(ref.session.agent);
        }
        if (ref.session.status == SessionStatus.running ||
            ref.session.status == SessionStatus.needsApproval) {
          activeCount++;
        }
        final ds = ref.session.diffStats;
        if (ds != null) {
          final candidateBranch = ds.branch?.trim();
          if (branch == null &&
              candidateBranch != null &&
              candidateBranch.isNotEmpty) {
            branch = candidateBranch;
          }
          if (!hasDiff && (ds.added > 0 || ds.deleted > 0)) {
            addedLines = ds.added;
            deletedLines = ds.deleted;
            hasDiff = true;
          }
        }
      }
      projects.add(
        ProjectGroup(
          projectName: _extractProjectName(cwd),
          shortPath: _shortenHomePath(cwd),
          cwd: cwd,
          host: latest.host,
          route: latest.route,
          activeCount: activeCount,
          totalCount: entry.length,
          agents: List.unmodifiable(agents),
          latestUpdatedAt: latest.session.updatedAt,
          branch: branch,
          addedLines: addedLines,
          deletedLines: deletedLines,
          isPinned: pinByKey.containsKey(mapEntry.key),
        ),
      );
    }

    for (final pin in _pinnedProjects) {
      if (grouped.containsKey(pin.key)) continue;
      final matchedHost = hosts.firstWhere(
        (h) => h.machineId == pin.machineId,
        orElse: () => PairedHost(
          machineId: pin.machineId,
          hostname: pin.machineId,
          lanUrl: '',
          token: '',
        ),
      );
      projects.add(
        ProjectGroup(
          projectName: pin.projectName.isNotEmpty
              ? pin.projectName
              : _extractProjectName(pin.cwd),
          shortPath: _shortenHomePath(pin.cwd),
          cwd: pin.cwd,
          host: matchedHost,
          route: routeForHost(matchedHost.machineId),
          activeCount: 0,
          totalCount: 0,
          agents: const [],
          latestUpdatedAt: pin.pinnedAt,
          isPinned: true,
        ),
      );
    }

    projects.sort((a, b) {
      if (a.isPinned != b.isPinned) {
        return a.isPinned ? -1 : 1;
      }
      if (a.isPinned && b.isPinned) {
        final pinA = pinByKey['${a.host.machineId}|${a.cwd}'];
        final pinB = pinByKey['${b.host.machineId}|${b.cwd}'];
        final cmp = (pinB?.pinnedAt ?? b.latestUpdatedAt).compareTo(
          pinA?.pinnedAt ?? a.latestUpdatedAt,
        );
        if (cmp != 0) return cmp;
      }
      return b.latestUpdatedAt.compareTo(a.latestUpdatedAt);
    });
    return List.unmodifiable(projects);
  }

  static String _extractProjectName(String cwd) {
    final segments = cwd.split('/').where((s) => s.isNotEmpty).toList();
    return segments.isEmpty ? cwd : segments.last;
  }

  static String _shortenHomePath(String cwd) {
    if (!cwd.startsWith('/home/')) return cwd;
    final parts = cwd.split('/');
    // ['', 'home', '<user>', ...]
    if (parts.length == 3) return '~';
    if (parts.length > 3) return '~/${parts.sublist(3).join('/')}';
    return cwd;
  }

  HostSessionRef? get activeSession {
    final list = allSessions;
    if (list.isEmpty) return null;
    if (_activeHostId != null && _activeSessionId != null) {
      for (final item in list) {
        if (item.host.machineId == _activeHostId &&
            item.session.id == _activeSessionId) {
          return item;
        }
      }
    }
    return list.first;
  }

  Future<void> initialize({
    VoidCallback? onNotificationSelectSession,
  }) async {
    if (_initialized) return;
    _onOpenActiveSessionFromNotification = onNotificationSelectSession;

    _themeMode = await _storage.loadThemeMode();
    _defaultAccessMode = await _storage.loadDefaultAccessMode();
    final loadedPins = await _storage.loadPinnedProjects();
    _pinnedProjects
      ..clear()
      ..addAll(loadedPins);
    final loadedHosts = await _storage.loadHosts();
    _hosts
      ..clear()
      ..addAll(loadedHosts);

    for (final host in _hosts) {
      _attachConnection(host);
    }

    _seedSampleData();
    _initialized = true;
    notifyListeners();

    await _notifications.initialize(
      onTap: (payload) {
        if (payload == null) return;
        final parts = payload.split('|');
        if (parts.length == 2) {
          selectSession(parts[0], parts[1]);
          _onOpenActiveSessionFromNotification?.call();
        }
      },
    );

    if (_enableMdns) {
      unawaited(_startMdnsDiscovery());
    }
  }

  void _seedSampleData() {
    _sampleSessions.clear();
    _sampleMessages.clear();
    _samplePty.clear();
    for (final h in SampleFleet.hosts) {
      final sessions = SampleFleet.initialSessionsFor(h.machineId);
      _sampleSessions[h.machineId] = List.of(sessions);
      for (final s in sessions) {
        _sampleMessages[s.id] = List.of(SampleFleet.messagesFor(s.id));
        if (s.agent == AgentKind.pty) {
          _samplePty[s.id] = SampleFleet.samplePtyOutput;
        }
      }
    }
  }

  void toggleSamplePreview([bool? enabled]) {
    _previewSampleMode = enabled ?? !_previewSampleMode;
    if (!_previewSampleMode) {
      _samplePausedHostIds.clear();
    }
    if (_previewSampleMode && _sampleSessions.isEmpty) {
      _seedSampleData();
    }
    if (_previewSampleMode && allSessions.isNotEmpty) {
      final first = allSessions.first;
      _activeHostId = first.host.machineId;
      _activeSessionId = first.session.id;
    }
    notifyListeners();
  }

  Future<void> toggleTheme() async {
    _themeMode = _themeMode == ThemeMode.dark
        ? ThemeMode.light
        : ThemeMode.dark;
    notifyListeners();
    await _storage.saveThemeMode(_themeMode);
  }

  Future<void> setDefaultAccessMode(AccessMode mode) async {
    if (_defaultAccessMode == mode) return;
    _defaultAccessMode = mode;
    notifyListeners();
    await _storage.saveDefaultAccessMode(mode);
  }

  Future<void> addOrUpdateHost(PairedHost host) async {
    _previewSampleMode = false;
    final idx = _hosts.indexWhere((h) => h.machineId == host.machineId);
    if (idx >= 0) {
      _hosts[idx] = host;
      _connections[host.machineId]?.updateHost(host);
    } else {
      _hosts.add(host);
      _attachConnection(host);
    }
    await _storage.saveHosts(_hosts);
    notifyListeners();
  }

  Future<void> setHostPaused(String machineId, bool paused) async {
    if (previewSampleMode) {
      final changed = paused
          ? _samplePausedHostIds.add(machineId)
          : _samplePausedHostIds.remove(machineId);
      if (changed) {
        if (paused) {
          final list = _sampleSessions[machineId];
          if (list != null) {
            for (var i = 0; i < list.length; i++) {
              final s = list[i];
              if (s.pendingApproval != null ||
                  s.status == SessionStatus.needsApproval) {
                list[i] = s.copyWith(
                  status: s.status == SessionStatus.needsApproval
                      ? SessionStatus.idle
                      : s.status,
                  clearPendingApproval: true,
                );
              }
            }
          }
        }
        notifyListeners();
      }
      return;
    }

    final idx = _hosts.indexWhere((h) => h.machineId == machineId);
    if (idx < 0) return;

    final updated = _hosts[idx].copyWith(paused: paused);
    _hosts[idx] = updated;
    final saveFuture = _storage.saveHosts(_hosts);

    final conn = _connections[machineId];
    if (conn != null) {
      conn.updateHost(updated);
      if (paused) {
        await conn.pause();
      } else {
        unawaited(conn.connect());
      }
    }
    notifyListeners();
    await saveFuture;
  }

  Future<void> toggleHostPaused(String machineId) {
    return setHostPaused(machineId, !isHostPaused(machineId));
  }

  Future<void> removeHost(String machineId) async {
    _hosts.removeWhere((h) => h.machineId == machineId);
    final conn = _connections.remove(machineId);
    conn?.removeListener(_onConnectionChanged);
    conn?.dispose();
    if (_activeHostId == machineId) {
      _activeHostId = null;
      _activeSessionId = null;
    }
    await _storage.saveHosts(_hosts);
    notifyListeners();
  }

  Future<void> refreshAll() async {
    for (final conn in _connections.values) {
      if (conn.isPaused) continue;
      if (conn.route == ConnectionRoute.offline) {
        await conn.connect();
      } else {
        try {
          await conn.fetchSessions();
        } catch (_) {}
      }
    }
  }

  Future<void> loadMoreSessions({AgentKind? agent, String? cwd}) async {
    if (previewSampleMode || _loadingMoreSessions) return;
    _loadingMoreSessions = true;
    notifyListeners();
    try {
      for (final conn in _connections.values) {
        if (!conn.isConnected || !conn.hasMoreSessions) continue;
        await conn.fetchSessions(
          limit: 10,
          offset: conn.sessions.length,
          agent: agent,
          cwd: cwd,
          append: true,
        );
      }
    } catch (_) {
      // Transient fetch failures leave existing sessions intact.
    } finally {
      _loadingMoreSessions = false;
      notifyListeners();
    }
  }

  void selectSession(String machineId, String sessionId) {
    _activeHostId = machineId;
    _activeSessionId = sessionId;
    if (!previewSampleMode) {
      final conn = _connections[machineId];
      if (conn != null) {
        conn.subscribeSession(sessionId);
        unawaited(conn.getMessages(sessionId).catchError((_) => <ChatMessage>[]));
      }
    }
    notifyListeners();
  }

  List<ChatMessage> messagesFor(String machineId, String sessionId) {
    if (previewSampleMode) {
      return List.unmodifiable(_sampleMessages[sessionId] ?? const []);
    }
    return _connections[machineId]?.messagesFor(sessionId) ?? const [];
  }

  bool isLoadingMessages(String machineId, String sessionId) {
    if (previewSampleMode) return false;
    return _connections[machineId]?.isLoadingMessages(sessionId) ?? false;
  }

  bool hasLoadedMessages(String machineId, String sessionId) {
    if (previewSampleMode) return true;
    return _connections[machineId]?.hasLoadedMessages(sessionId) ?? false;
  }

  String ptyOutputFor(String machineId, String sessionId) {
    if (previewSampleMode) {
      return _samplePty[sessionId] ?? '';
    }
    return _connections[machineId]?.ptyOutputFor(sessionId) ?? '';
  }

  bool isApprovalBusy(String machineId, String approvalId) {
    if (previewSampleMode) return false;
    return _connections[machineId]?.isApprovalBusy(approvalId) ?? false;
  }

  void sendPrompt(String machineId, String sessionId, String prompt) {
    final trimmed = prompt.trim();
    if (trimmed.isEmpty) return;

    if (previewSampleMode) {
      final list = _sampleMessages.putIfAbsent(sessionId, () => []);
      final session = _findSampleSession(machineId, sessionId);
      final isRunning = session?.status == SessionStatus.running;
      list.add(
        ChatMessage(
          id: 'sample-msg-${DateTime.now().millisecondsSinceEpoch}',
          sessionId: sessionId,
          role: ChatRole.user,
          text: trimmed,
          timestamp: DateTime.now().toUtc(),
          queued: isRunning,
        ),
      );
      if (session != null && !isRunning) {
        _updateSampleSession(
          machineId,
          session.copyWith(
            status: SessionStatus.running,
            updatedAt: DateTime.now().toUtc(),
            lastPreview: trimmed,
          ),
        );
      }
      notifyListeners();
      return;
    }

    _connections[machineId]?.sendPrompt(sessionId, trimmed);
  }

  void decideApproval(
    String machineId,
    ApprovalRequest approval, {
    required bool allow,
    bool allowSession = false,
  }) {
    final effectiveAllow = allow || allowSession;
    if (previewSampleMode) {
      final session = _findSampleSession(machineId, approval.sessionId);
      if (session != null) {
        _updateSampleSession(
          machineId,
          session.copyWith(
            accessMode: allowSession ? AccessMode.fullAuto : session.accessMode,
            status: effectiveAllow ? SessionStatus.running : SessionStatus.idle,
            clearPendingApproval: true,
            updatedAt: DateTime.now().toUtc(),
            lastPreview: allowSession
                ? 'Allowed ${approval.toolName} · switched to Full Auto'
                : (effectiveAllow
                      ? 'Approved ${approval.toolName}'
                      : 'Declined ${approval.toolName}'),
          ),
        );
      }
      final msgs = _sampleMessages.putIfAbsent(approval.sessionId, () => []);
      msgs.add(
        ChatMessage(
          id: 'sample-decision-${DateTime.now().millisecondsSinceEpoch}',
          sessionId: approval.sessionId,
          role: ChatRole.system,
          text: allowSession
              ? 'Allowed ${approval.toolName} and switched session to Full Auto.'
              : (effectiveAllow
                    ? 'Allowed ${approval.toolName} execution.'
                    : 'Declined ${approval.toolName} execution.'),
          timestamp: DateTime.now().toUtc(),
        ),
      );
      notifyListeners();
      return;
    }

    _connections[machineId]?.decideApproval(
      approval,
      allow: effectiveAllow,
      allowSession: allowSession,
    );
  }

  Future<void> setSessionAccessMode(
    String machineId,
    String sessionId,
    AccessMode accessMode,
  ) async {
    if (previewSampleMode) {
      final session = _findSampleSession(machineId, sessionId);
      if (session != null) {
        _updateSampleSession(
          machineId,
          session.copyWith(
            accessMode: accessMode,
            updatedAt: DateTime.now().toUtc(),
          ),
        );
        notifyListeners();
      }
      return;
    }

    final conn = _connections[machineId];
    if (conn == null) {
      throw Exception('Selected laptop is not connected.');
    }
    await conn.setSessionAccessMode(sessionId, accessMode);
  }

  void cancelSession(String machineId, String sessionId) {
    if (previewSampleMode) {
      final session = _findSampleSession(machineId, sessionId);
      if (session != null) {
        _updateSampleSession(
          machineId,
          session.copyWith(
            status: SessionStatus.idle,
            updatedAt: DateTime.now().toUtc(),
          ),
        );
      }
      notifyListeners();
      return;
    }
    _connections[machineId]?.cancelSession(sessionId);
  }

  void sendPtyInput(String machineId, String sessionId, String data) {
    if (previewSampleMode) {
      final prev = _samplePty[sessionId] ?? '';
      _samplePty[sessionId] = '$prev$data';
      notifyListeners();
      return;
    }
    _connections[machineId]?.sendPtyInput(sessionId, data);
  }

  Future<SessionDiffResponse?> loadDiff(String machineId, String sessionId) async {
    if (previewSampleMode) {
      return SampleFleet.diffFor(sessionId);
    }
    final conn = _connections[machineId];
    if (conn == null) return null;
    return conn.getDiff(sessionId);
  }

  Future<DirectoryListing> listDirectories(
    String machineId, {
    String? path,
  }) async {
    if (previewSampleMode) {
      final base = (path == null || path.isEmpty) ? '/home/darshan/src' : path;
      return DirectoryListing(
        current: base,
        parent: base == '/' ? null : '/home/darshan',
        entries: const [
          DirectoryEntry(
            name: 'payments-api',
            path: '/home/darshan/src/payments-api',
            isGitRepo: true,
          ),
          DirectoryEntry(
            name: 'aether',
            path: '/home/darshan/src/aether',
            isGitRepo: true,
          ),
          DirectoryEntry(
            name: 'scratch',
            path: '/home/darshan/src/scratch',
            isGitRepo: false,
          ),
        ],
      );
    }
    final conn = _connections[machineId];
    if (conn == null) {
      throw Exception('Host is not paired.');
    }
    return conn.listDirectories(path: path);
  }

  Future<SessionSummary> createSession({
    required String machineId,
    required AgentKind agent,
    required String cwd,
    String? prompt,
    String? command,
    AccessMode? accessMode,
  }) async {
    final effectiveMode = accessMode ?? _defaultAccessMode;
    if (previewSampleMode) {
      final folderName = cwd.split('/').where((s) => s.isNotEmpty).lastOrNull ??
          cwd;
      final session = SessionSummary(
        id: '${agent.wireValue}:sample-${DateTime.now().millisecondsSinceEpoch}',
        agent: agent,
        origin: agent == AgentKind.pty ? SessionOrigin.pty : SessionOrigin.cli,
        title: '$folderName · ${agent.displayName}',
        cwd: cwd,
        status: SessionStatus.running,
        updatedAt: DateTime.now().toUtc(),
        accessMode: effectiveMode,
        lastPreview: prompt ?? command ?? 'Started new ${agent.displayName} session',
      );
      _sampleSessions.putIfAbsent(machineId, () => []).insert(0, session);
      _sampleMessages[session.id] = [
        if (prompt != null && prompt.trim().isNotEmpty)
          ChatMessage(
            id: 'sample-init-${DateTime.now().millisecondsSinceEpoch}',
            sessionId: session.id,
            role: ChatRole.user,
            text: prompt.trim(),
            timestamp: DateTime.now().toUtc(),
          ),
      ];
      selectSession(machineId, session.id);
      notifyListeners();
      return session;
    }

    final conn = _connections[machineId];
    if (conn == null) {
      throw Exception('Selected laptop is not connected.');
    }
    final created = await conn.createSession(
      agent: agent,
      cwd: cwd,
      prompt: prompt,
      command: command,
      accessMode: effectiveMode,
    );
    selectSession(machineId, created.id);
    notifyListeners();
    return created;
  }

  void _attachConnection(PairedHost host) {
    final conn = HostConnection(
      host: host,
      httpClient: _httpClient,
      webSocketFactory: _webSocketFactory,
      onApprovalRequested: (h, approval) {
        if (isHostPaused(h.machineId)) return;
        unawaited(
          _notifications.showApprovalNotification(
            host: h,
            approval: approval,
          ),
        );
      },
    );
    conn.addListener(_onConnectionChanged);
    _connections[host.machineId] = conn;
    if (host.paused) {
      unawaited(conn.pause());
    } else {
      unawaited(conn.connect());
    }
  }

  void _onConnectionChanged() {
    notifyListeners();
  }

  SessionSummary? _findSampleSession(String machineId, String sessionId) {
    final list = _sampleSessions[machineId];
    if (list == null) return null;
    for (final s in list) {
      if (s.id == sessionId) return s;
    }
    return null;
  }

  void _updateSampleSession(String machineId, SessionSummary updated) {
    final list = _sampleSessions[machineId];
    if (list == null) return;
    final idx = list.indexWhere((s) => s.id == updated.id);
    if (idx >= 0) {
      list[idx] = updated;
    }
  }

  Future<void> _startMdnsDiscovery() async {
    try {
      final discovery = BonsoirDiscovery(
        type: '_aether._tcp',
        printLogs: kDebugMode,
      );
      await discovery.initialize();
      _mdnsDiscovery = discovery;
      _mdnsSub = discovery.eventStream?.listen((event) {
        if (event is BonsoirDiscoveryServiceFoundEvent) {
          discovery.serviceResolver.resolveService(event.service);
        } else if (event is BonsoirDiscoveryServiceResolvedEvent) {
          _applyResolvedMdnsService(event.service);
        } else if (event is BonsoirDiscoveryServiceUpdatedEvent) {
          _applyResolvedMdnsService(event.service);
        }
      });
      await discovery.start();
    } on MissingPluginException {
      // Safe no-op in headless widget/unit tests.
    } on PlatformException {
      // Ignore NSD platform initialization failures.
    } catch (_) {}
  }

  void _applyResolvedMdnsService(BonsoirService service) {
    final machineId = service.attributes['machineId'];
    if (machineId == null || machineId.isEmpty) return;
    final idx = _hosts.indexWhere((h) => h.machineId == machineId);
    if (idx < 0) return;

    final ipv4 = _pickBestIpv4(service.hostAddresses);
    if (ipv4 == null) return;

    final port = service.port > 0 ? service.port : 7777;
    final newLanUrl = 'http://$ipv4:$port';
    final current = _hosts[idx];
    if (current.lanUrl == newLanUrl) return;

    final updated = current.copyWith(lanUrl: newLanUrl);
    _hosts[idx] = updated;
    _connections[machineId]?.updateHost(updated);
    unawaited(_storage.saveHosts(_hosts));
    notifyListeners();
  }

  String? _pickBestIpv4(List<String> addresses) {
    for (final addr in addresses) {
      if (addr.contains('.') && !addr.startsWith('127.')) {
        return addr;
      }
    }
    return null;
  }

  @override
  void dispose() {
    _mdnsSub?.cancel();
    unawaited(_mdnsDiscovery?.stop() ?? Future.value());
    for (final conn in _connections.values) {
      conn.removeListener(_onConnectionChanged);
      conn.dispose();
    }
    _connections.clear();
    super.dispose();
  }
}
