import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:web_socket_channel/web_socket_channel.dart';

import '../models/models.dart';

typedef WebSocketChannelFactory = WebSocketChannel Function(Uri uri);

/// Manages dual-network health probing, authenticated WebSocket streaming,
/// and REST calls for a single paired Linux laptop.
class HostConnection extends ChangeNotifier {
  HostConnection({
    required this._host,
    http.Client? httpClient,
    WebSocketChannelFactory? webSocketFactory,
    this.onApprovalRequested,
  }) : _http = httpClient ?? http.Client(),
       _wsFactory = webSocketFactory ?? WebSocketChannel.connect,
       _paused = _host.paused,
       _route = _host.paused ? ConnectionRoute.paused : ConnectionRoute.offline;

  PairedHost _host;
  final http.Client _http;
  final WebSocketChannelFactory _wsFactory;
  final void Function(PairedHost host, ApprovalRequest approval)?
  onApprovalRequested;

  ConnectionRoute _route;
  String? _activeBaseUrl;
  String? _lastError;
  bool _disposed = false;
  bool _connecting = false;
  bool _paused;
  int _backoffAttempts = 0;

  WebSocketChannel? _channel;
  StreamSubscription<dynamic>? _wsSub;
  Timer? _reconnectTimer;
  Timer? _pingTimer;

  final Map<String, SessionSummary> _sessionsById = {};
  final Map<String, List<ChatMessage>> _messagesBySession = {};
  final Map<String, Map<String, StringBuffer>> _deltaBuffersBySession = {};
  final Map<String, StringBuffer> _ptyBufferBySession = {};
  final Set<String> _notifiedApprovalIds = {};
  final Set<String> _pendingApprovalInFlight = {};
  final Set<String> _subscribedSessions = {};
  final Set<String> _loadingMessages = {};
  final Set<String> _loadedMessages = {};
  int _totalSessions = 0;
  bool _hasMoreSessions = false;

  PairedHost get host => _host;
  ConnectionRoute get route => _route;
  String? get activeBaseUrl => _activeBaseUrl;
  String? get lastError => _lastError;
  bool get isPaused => _paused;
  bool get isConnected =>
      !_paused && _route != ConnectionRoute.offline && _channel != null;
  int get totalSessions => math.max(_totalSessions, _sessionsById.length);
  bool get hasMoreSessions => _hasMoreSessions;

  List<SessionSummary> get sessions => _sessionsById.values.toList(growable: false);

  List<ChatMessage> messagesFor(String sessionId) =>
      List.unmodifiable(_messagesBySession[sessionId] ?? const []);

  bool isLoadingMessages(String sessionId) =>
      _loadingMessages.contains(sessionId);

  bool hasLoadedMessages(String sessionId) =>
      _loadedMessages.contains(sessionId);

  String ptyOutputFor(String sessionId) =>
      _ptyBufferBySession[sessionId]?.toString() ?? '';

  bool isApprovalBusy(String approvalId) =>
      _pendingApprovalInFlight.contains(approvalId);

  /// Updates the host metadata (for instance when mDNS discovers a new LAN IP)
  /// and reconnects if we are currently offline or routed via Tailscale.
  /// When paused, updates host endpoints while staying paused until resumed.
  void updateHost(PairedHost updated) {
    final lanChanged = updated.lanUrl != _host.lanUrl;
    _host = updated;
    notifyListeners();
    if (!_paused &&
        lanChanged &&
        (_route == ConnectionRoute.offline ||
            _route == ConnectionRoute.tailscale)) {
      _backoffAttempts = 0;
      connect();
    }
  }

  /// Pauses this host's LAN/Tailscale connection & approval notifications
  /// without unpairing or deleting credentials.
  Future<void> pause() async {
    if (_disposed) return;
    _paused = true;
    _reconnectTimer?.cancel();
    _reconnectTimer = null;
    _backoffAttempts = 0;
    await _closeSocketOnly();
    if (_disposed) return;
    _route = ConnectionRoute.paused;
    _activeBaseUrl = null;
    _lastError = null;
    _pendingApprovalInFlight.clear();
    _notifiedApprovalIds.clear();
    for (final entry in _sessionsById.entries.toList()) {
      final session = entry.value;
      if (session.pendingApproval != null ||
          session.status == SessionStatus.needsApproval) {
        _sessionsById[entry.key] = session.copyWith(
          status: session.status == SessionStatus.needsApproval
              ? SessionStatus.idle
              : session.status,
          clearPendingApproval: true,
        );
      }
    }
    notifyListeners();
  }

  /// Probes LAN first (2.5s timeout), falls back to Tailscale, then opens `/ws`.
  Future<void> connect() async {
    if (_disposed || _connecting) return;
    _paused = false;
    if (_route == ConnectionRoute.paused) {
      _route = ConnectionRoute.offline;
      notifyListeners();
    }
    _connecting = true;
    _reconnectTimer?.cancel();

    try {
      String? chosenUrl;
      ConnectionRoute chosenRoute = ConnectionRoute.offline;

      if (_host.lanUrl.isNotEmpty) {
        final lanOk = await _probeHealth(
          _host.lanUrl,
          timeout: const Duration(milliseconds: 2500),
        );
        if (lanOk) {
          chosenUrl = _host.lanUrl;
          chosenRoute = ConnectionRoute.lan;
        }
      }

      if (chosenUrl == null &&
          _host.tailscaleUrl != null &&
          _host.tailscaleUrl!.isNotEmpty) {
        final tsOk = await _probeHealth(
          _host.tailscaleUrl!,
          timeout: const Duration(milliseconds: 3500),
        );
        if (tsOk) {
          chosenUrl = _host.tailscaleUrl!;
          chosenRoute = ConnectionRoute.tailscale;
        }
      }

      if (_disposed || _paused) return;

      if (chosenUrl == null) {
        _setOffline('Host unreachable on LAN or Tailscale.');
        _scheduleReconnect();
        return;
      }

      _activeBaseUrl = chosenUrl;
      _route = chosenRoute;
      _lastError = null;
      _backoffAttempts = 0;
      notifyListeners();

      await _openWebSocket(chosenUrl);
      if (_disposed || _paused) return;
      await fetchSessions();
    } catch (e) {
      if (!_disposed && !_paused) {
        _setOffline(e.toString());
        _scheduleReconnect();
      }
    } finally {
      _connecting = false;
    }
  }

  Future<bool> _probeHealth(
    String baseUrl, {
    required Duration timeout,
  }) async {
    try {
      final uri = Uri.parse('$baseUrl/health');
      final res = await _http.get(uri).timeout(timeout);
      if (res.statusCode < 200 || res.statusCode >= 300) return false;
      final json = jsonDecode(res.body);
      return json is Map && json['ok'] == true;
    } catch (_) {
      return false;
    }
  }

  Future<void> _openWebSocket(String baseUrl) async {
    await _closeSocketOnly();
    final httpUri = Uri.parse(baseUrl);
    final wsScheme = httpUri.scheme == 'https' ? 'wss' : 'ws';
    final wsUri = httpUri.replace(
      scheme: wsScheme,
      path: '${httpUri.path.endsWith('/') ? httpUri.path.substring(0, httpUri.path.length - 1) : httpUri.path}/ws',
      queryParameters: {'token': _host.token},
    );

    final channel = _wsFactory(wsUri);
    _channel = channel;

    _wsSub = channel.stream.listen(
      (raw) {
        if (raw is String) {
          try {
            final decoded = jsonDecode(raw);
            if (decoded is Map<String, dynamic>) {
              handleServerEvent(decoded);
            } else if (decoded is Map) {
              handleServerEvent(Map<String, dynamic>.from(decoded));
            }
          } catch (_) {}
        }
      },
      onError: (Object err) {
        if (_disposed || _paused) return;
        _setOffline(err.toString());
        _scheduleReconnect();
      },
      onDone: () {
        if (_disposed || _paused) return;
        _setOffline('Connection closed.');
        _scheduleReconnect();
      },
    );

    _pingTimer?.cancel();
    _pingTimer = Timer.periodic(const Duration(seconds: 25), (_) {
      _sendWs({'type': 'ping', 'ts': DateTime.now().millisecondsSinceEpoch});
    });

    for (final sid in _subscribedSessions) {
      _sendWs({'type': 'session.subscribe', 'sessionId': sid});
    }
  }

  void _setOffline(String? error) {
    _pingTimer?.cancel();
    _wsSub?.cancel();
    _wsSub = null;
    _channel = null;
    _route = ConnectionRoute.offline;
    _activeBaseUrl = null;
    _lastError = error;
    notifyListeners();
  }

  void _scheduleReconnect() {
    if (_disposed || _paused) return;
    _reconnectTimer?.cancel();
    final seconds = math.min(30, 2 * math.pow(2, _backoffAttempts).toInt());
    _backoffAttempts = math.min(_backoffAttempts + 1, 5);
    _reconnectTimer = Timer(Duration(seconds: seconds), () {
      if (!_disposed && !_paused) {
        connect();
      }
    });
  }

  void _notifyApproval(ApprovalRequest approval) {
    if (_paused) return;
    if (_notifiedApprovalIds.add(approval.id)) {
      onApprovalRequested?.call(_host, approval);
    }
  }

  Future<void> _closeSocketOnly() async {
    _pingTimer?.cancel();
    await _wsSub?.cancel();
    _wsSub = null;
    try {
      await _channel?.sink.close();
    } catch (_) {}
    _channel = null;
  }

  /// Processes a single Server -> Phone WebSocket event per PROTOCOL.md.
  @visibleForTesting
  void handleServerEvent(Map<String, dynamic> event) {
    final type = event['type'] as String?;
    switch (type) {
      case 'hello':
        final hostname = event['hostname'] as String?;
        if (hostname != null && hostname.isNotEmpty && hostname != _host.hostname) {
          _host = _host.copyWith(hostname: hostname);
          notifyListeners();
        }
        break;

      case 'sessions.snapshot':
        final list = event['sessions'] as List<dynamic>? ?? const [];
        _sessionsById.clear();
        for (final item in list.whereType<Map>()) {
          final summary = SessionSummary.fromJson(
            Map<String, dynamic>.from(item),
          );
          _sessionsById[summary.id] = summary;
          final approval = summary.pendingApproval;
          if (approval != null) {
            _notifyApproval(approval);
          }
        }
        _totalSessions =
            (event['total'] as num?)?.toInt() ?? _sessionsById.length;
        if (event['hasMore'] is bool) {
          _hasMoreSessions = event['hasMore'] as bool;
        }
        notifyListeners();
        break;

      case 'session.updated':
        final rawSession = event['session'];
        if (rawSession is Map) {
          final summary = SessionSummary.fromJson(
            Map<String, dynamic>.from(rawSession),
          );
          _sessionsById[summary.id] = summary;
          final approval = summary.pendingApproval;
          if (approval != null) {
            _notifyApproval(approval);
          }
          notifyListeners();
        }
        break;

      case 'message.append':
        final sid = event['sessionId'] as String?;
        final rawMsg = event['message'];
        if (sid != null && rawMsg is Map) {
          var msg = ChatMessage.fromJson(Map<String, dynamic>.from(rawMsg));
          final buffers = _deltaBuffersBySession[sid];
          final buf = buffers?.remove(msg.id);
          if (buf != null && buf.isNotEmpty) {
            msg = msg.copyWith(text: msg.text + buf.toString());
          }
          final list = _messagesBySession.putIfAbsent(sid, () => []);
          final existingIndex = list.indexWhere((m) => m.id == msg.id);
          if (existingIndex >= 0) {
            list[existingIndex] = msg;
          } else if (msg.role == ChatRole.user) {
            final trimmedIncoming = msg.text.trim();
            final optimisticIdx = list.lastIndexWhere(
              (m) =>
                  m.id.startsWith('local-user:') &&
                  m.role == ChatRole.user &&
                  m.text.trim() == trimmedIncoming,
            );
            if (optimisticIdx >= 0) {
              list[optimisticIdx] = msg;
            } else {
              list.add(msg);
            }
          } else {
            list.add(msg);
          }
          notifyListeners();
        }
        break;

      case 'message.delta':
        final sid = event['sessionId'] as String?;
        final mid = event['messageId'] as String?;
        final delta = event['delta'] as String? ?? '';
        if (sid != null && mid != null && delta.isNotEmpty) {
          final existing = _messagesBySession[sid];
          if (existing != null) {
            final idx = existing.indexWhere((m) => m.id == mid);
            if (idx >= 0) {
              existing[idx] = existing[idx].copyWith(
                text: existing[idx].text + delta,
              );
              notifyListeners();
              break;
            }
          }
          final buffers = _deltaBuffersBySession.putIfAbsent(sid, () => {});
          final buf = buffers.putIfAbsent(mid, StringBuffer.new);
          buf.write(delta);
          notifyListeners();
        }
        break;

      case 'approval.requested':
        final rawApproval = event['approval'];
        if (rawApproval is Map) {
          final approval = ApprovalRequest.fromJson(
            Map<String, dynamic>.from(rawApproval),
          );
          final existing = _sessionsById[approval.sessionId];
          if (existing != null) {
            _sessionsById[approval.sessionId] = existing.copyWith(
              status: SessionStatus.needsApproval,
              pendingApproval: approval,
            );
          }
          _notifyApproval(approval);
          notifyListeners();
        }
        break;

      case 'approval.resolved':
        final approvalId = event['approvalId'] as String?;
        final sid = event['sessionId'] as String?;
        if (approvalId != null) {
          _pendingApprovalInFlight.remove(approvalId);
        }
        if (sid != null) {
          final existing = _sessionsById[sid];
          if (existing != null &&
              (approvalId == null ||
                  existing.pendingApproval?.id == approvalId)) {
            _sessionsById[sid] = existing.copyWith(
              status: SessionStatus.running,
              clearPendingApproval: true,
            );
          }
        }
        notifyListeners();
        break;

      case 'pty.output':
        final sid = event['sessionId'] as String?;
        final data = event['data'] as String?;
        if (sid != null && data != null) {
          final buf = _ptyBufferBySession.putIfAbsent(sid, StringBuffer.new);
          buf.write(data);
          // Bound local terminal buffer to last ~64KB to keep UI snappy.
          if (buf.length > 65536) {
            final trimmed = buf.toString().substring(buf.length - 48000);
            buf
              ..clear()
              ..write(trimmed);
          }
          notifyListeners();
        }
        break;

      case 'error':
        _lastError = event['message'] as String? ?? 'Host bridge error';
        notifyListeners();
        break;

      case 'pong':
      default:
        break;
    }
  }

  void _sendWs(Map<String, dynamic> payload) {
    final channel = _channel;
    if (channel == null) return;
    try {
      channel.sink.add(jsonEncode(payload));
    } catch (_) {}
  }

  void subscribeSession(String sessionId) {
    _subscribedSessions.add(sessionId);
    _sendWs({'type': 'session.subscribe', 'sessionId': sessionId});
  }

  void sendPrompt(String sessionId, String prompt) {
    final trimmed = prompt.trim();
    if (trimmed.isEmpty) return;

    if (_channel == null) {
      _lastError = _paused
          ? 'Laptop is paused — resume to send prompts.'
          : 'Laptop is offline — prompt could not be sent.';
      notifyListeners();
      return;
    }

    final now = DateTime.now().toUtc();
    final list = _messagesBySession.putIfAbsent(sessionId, () => []);
    list.add(
      ChatMessage(
        id: 'local-user:${now.microsecondsSinceEpoch}',
        sessionId: sessionId,
        role: ChatRole.user,
        text: trimmed,
        timestamp: now,
      ),
    );

    final existing = _sessionsById[sessionId];
    if (existing != null) {
      _sessionsById[sessionId] = existing.copyWith(
        status: existing.status == SessionStatus.needsApproval
            ? SessionStatus.needsApproval
            : SessionStatus.running,
        updatedAt: now,
        lastPreview: trimmed,
      );
    }
    _lastError = null;
    notifyListeners();

    _sendWs({
      'type': 'session.send',
      'sessionId': sessionId,
      'prompt': trimmed,
    });
  }

  void decideApproval(
    ApprovalRequest approval, {
    required bool allow,
    bool allowSession = false,
  }) {
    _pendingApprovalInFlight.add(approval.id);
    if (allowSession) {
      final existing = _sessionsById[approval.sessionId];
      if (existing != null) {
        _sessionsById[approval.sessionId] = existing.copyWith(
          accessMode: AccessMode.fullAuto,
        );
      }
    }
    notifyListeners();
    _sendWs({
      'type': 'approval.decide',
      'approvalId': approval.id,
      'decision': allowSession ? 'allow_session' : (allow ? 'allow' : 'deny'),
    });
  }

  void cancelSession(String sessionId) {
    _sendWs({'type': 'session.cancel', 'sessionId': sessionId});
  }

  void sendPtyInput(String sessionId, String data) {
    _sendWs({
      'type': 'pty.input',
      'sessionId': sessionId,
      'data': data,
    });
  }

  void resizePty(String sessionId, int cols, int rows) {
    _sendWs({
      'type': 'pty.resize',
      'sessionId': sessionId,
      'cols': cols,
      'rows': rows,
    });
  }

  Map<String, String> get _authHeaders => {
    'Authorization': 'Bearer ${_host.token}',
    'Content-Type': 'application/json',
  };

  String get _restBase => _activeBaseUrl ?? _host.lanUrl;

  Future<PagedSessionsResult> fetchSessions({
    int? limit,
    int offset = 0,
    AgentKind? agent,
    String? cwd,
    bool append = false,
  }) async {
    final queryParams = <String, String>{
      if (limit != null) 'limit': limit.toString(),
      if (offset > 0) 'offset': offset.toString(),
      if (agent != null) 'agent': agent.wireValue,
      if (cwd != null && cwd.isNotEmpty) 'cwd': cwd,
    };
    final baseUri = Uri.parse('$_restBase/api/sessions');
    final uri = queryParams.isEmpty
        ? baseUri
        : baseUri.replace(queryParameters: queryParams);

    final res = await _http
        .get(uri, headers: _authHeaders)
        .timeout(const Duration(seconds: 6));
    _throwIfBadStatus(res);
    final decoded = jsonDecode(res.body) as Map<String, dynamic>;
    final list = decoded['sessions'] as List<dynamic>? ?? const [];
    final parsed = list
        .whereType<Map>()
        .map((e) => SessionSummary.fromJson(Map<String, dynamic>.from(e)))
        .toList(growable: false);

    final total = (decoded['total'] as num?)?.toInt() ?? parsed.length;
    final hasMore = decoded['hasMore'] as bool? ?? false;
    final isUnfiltered = agent == null && (cwd == null || cwd.isEmpty);

    if (!append && isUnfiltered) {
      _sessionsById
        ..clear()
        ..addEntries(parsed.map((s) => MapEntry(s.id, s)));
      _totalSessions = total;
      _hasMoreSessions = hasMore;
    } else {
      for (final s in parsed) {
        _sessionsById[s.id] = s;
      }
      if (isUnfiltered) {
        _totalSessions = total;
        _hasMoreSessions = hasMore;
      }
    }

    notifyListeners();
    return PagedSessionsResult(
      sessions: parsed,
      total: total,
      hasMore: hasMore,
      offset: offset,
      limit: limit ?? parsed.length,
    );
  }

  Future<List<ChatMessage>> getMessages(String sessionId) async {
    _loadingMessages.add(sessionId);
    notifyListeners();
    try {
      final encodedId = Uri.encodeComponent(sessionId);
      final uri = Uri.parse('$_restBase/api/sessions/$encodedId/messages');
      final res = await _http
          .get(uri, headers: _authHeaders)
          .timeout(const Duration(seconds: 8));
      _throwIfBadStatus(res);
      final decoded = jsonDecode(res.body) as Map<String, dynamic>;
      final list = decoded['messages'] as List<dynamic>? ?? const [];
      final parsed = list
          .whereType<Map>()
          .map((e) => ChatMessage.fromJson(Map<String, dynamic>.from(e)))
          .toList(growable: false);

      final pendingBuffers = _deltaBuffersBySession.remove(sessionId);
      if (pendingBuffers != null && pendingBuffers.isNotEmpty) {
        for (final msg in parsed) {
          final buf = pendingBuffers.remove(msg.id);
          if (buf != null && buf.isNotEmpty) {
            final idx = parsed.indexWhere((m) => m.id == msg.id);
            if (idx >= 0) {
              parsed[idx] = parsed[idx].copyWith(
                text: parsed[idx].text + buf.toString(),
              );
            }
          }
        }
        for (final entry in pendingBuffers.entries) {
          parsed.add(
            ChatMessage(
              id: entry.key,
              sessionId: sessionId,
              role: ChatRole.assistant,
              text: entry.value.toString(),
              timestamp: DateTime.now().toUtc(),
            ),
          );
        }
      }

      _messagesBySession[sessionId] = List.of(parsed);
      return parsed;
    } finally {
      _loadingMessages.remove(sessionId);
      _loadedMessages.add(sessionId);
      notifyListeners();
    }
  }

  Future<SessionDiffResponse> getDiff(String sessionId) async {
    final encodedId = Uri.encodeComponent(sessionId);
    final uri = Uri.parse('$_restBase/api/sessions/$encodedId/diff');
    final res = await _http
        .get(uri, headers: _authHeaders)
        .timeout(const Duration(seconds: 8));
    _throwIfBadStatus(res);
    final decoded = jsonDecode(res.body) as Map<String, dynamic>;
    return SessionDiffResponse.fromJson(decoded);
  }

  Future<DirectoryListing> listDirectories({String? path}) async {
    final base = Uri.parse('$_restBase/api/directories');
    final uri = (path != null && path.isNotEmpty)
        ? base.replace(queryParameters: {'path': path})
        : base;
    final res = await _http
        .get(uri, headers: _authHeaders)
        .timeout(const Duration(seconds: 6));
    _throwIfBadStatus(res);
    final decoded = jsonDecode(res.body) as Map<String, dynamic>;
    return DirectoryListing.fromJson(decoded);
  }

  Future<SessionSummary> createSession({
    required AgentKind agent,
    required String cwd,
    String? prompt,
    String? command,
    AccessMode accessMode = AccessMode.autoEdit,
  }) async {
    final uri = Uri.parse('$_restBase/api/sessions');
    final body = <String, dynamic>{
      'agent': agent.wireValue,
      'cwd': cwd,
      'accessMode': accessMode.wireName,
      if (prompt != null && prompt.trim().isNotEmpty) 'prompt': prompt.trim(),
      if (command != null && command.trim().isNotEmpty)
        'command': command.trim(),
    };
    final res = await _http
        .post(uri, headers: _authHeaders, body: jsonEncode(body))
        .timeout(const Duration(seconds: 10));
    _throwIfBadStatus(res);
    final decoded = jsonDecode(res.body) as Map<String, dynamic>;
    final session = SessionSummary.fromJson(
      Map<String, dynamic>.from(decoded['session'] as Map),
    );
    _sessionsById[session.id] = session;
    notifyListeners();
    return session;
  }

  /// Updates the permission / autonomy mode of an active session via REST.
  Future<SessionSummary> setSessionAccessMode(
    String sessionId,
    AccessMode accessMode,
  ) async {
    final previous = _sessionsById[sessionId];
    if (previous != null) {
      _sessionsById[sessionId] = previous.copyWith(accessMode: accessMode);
      notifyListeners();
    }

    final encodedId = Uri.encodeComponent(sessionId);
    final uri = Uri.parse('$_restBase/api/sessions/$encodedId/mode');
    try {
      final res = await _http
          .patch(
            uri,
            headers: _authHeaders,
            body: jsonEncode({'accessMode': accessMode.wireName}),
          )
          .timeout(const Duration(seconds: 6));
      _throwIfBadStatus(res);

      final decoded = jsonDecode(res.body);
      SessionSummary updated;
      if (decoded is Map && decoded['session'] is Map) {
        updated = SessionSummary.fromJson(
          Map<String, dynamic>.from(decoded['session'] as Map),
        );
      } else if (decoded is Map && decoded['id'] is String) {
        updated = SessionSummary.fromJson(Map<String, dynamic>.from(decoded));
      } else if (previous != null) {
        updated = previous.copyWith(accessMode: accessMode);
      } else {
        throw Exception('Unexpected response when updating session mode.');
      }

      _sessionsById[updated.id] = updated;
      notifyListeners();
      return updated;
    } catch (_) {
      if (previous != null) {
        _sessionsById[sessionId] = previous;
        notifyListeners();
      }
      rethrow;
    }
  }

  /// Validates an arbitrary host endpoint + token using `/health` and `/api/sessions`.
  static Future<PairedHost> probeAndValidate({
    required String lanUrl,
    String? tailscaleUrl,
    required String token,
    String? fallbackHostname,
    http.Client? client,
  }) async {
    final httpClient = client ?? http.Client();
    final cleanLan = lanUrl.trim().endsWith('/')
        ? lanUrl.trim().substring(0, lanUrl.trim().length - 1)
        : lanUrl.trim();
    final cleanTs = (tailscaleUrl == null || tailscaleUrl.trim().isEmpty)
        ? null
        : (tailscaleUrl.trim().endsWith('/')
              ? tailscaleUrl.trim().substring(0, tailscaleUrl.trim().length - 1)
              : tailscaleUrl.trim());

    final healthRes = await httpClient
        .get(Uri.parse('$cleanLan/health'))
        .timeout(const Duration(seconds: 4));
    if (healthRes.statusCode < 200 || healthRes.statusCode >= 300) {
      throw Exception('Health check failed (${healthRes.statusCode}).');
    }
    final healthJson = jsonDecode(healthRes.body) as Map<String, dynamic>;
    if (healthJson['ok'] != true) {
      throw Exception('Host returned unhealthy status.');
    }

    final authRes = await httpClient
        .get(
          Uri.parse('$cleanLan/api/sessions'),
          headers: {'Authorization': 'Bearer ${token.trim()}'},
        )
        .timeout(const Duration(seconds: 4));
    if (authRes.statusCode == 401 || authRes.statusCode == 403) {
      throw Exception('Invalid pairing token.');
    }
    if (authRes.statusCode < 200 || authRes.statusCode >= 300) {
      throw Exception('Bridge rejected request (${authRes.statusCode}).');
    }

    return PairedHost(
      v: (healthJson['version'] as num?)?.toInt() ?? 1,
      machineId:
          (healthJson['machineId'] as String?) ??
          'manual-${DateTime.now().millisecondsSinceEpoch}',
      hostname:
          (healthJson['hostname'] as String?) ??
          fallbackHostname ??
          Uri.parse(cleanLan).host,
      lanUrl: cleanLan,
      tailscaleUrl: cleanTs,
      token: token.trim(),
    );
  }

  void _throwIfBadStatus(http.Response res) {
    if (res.statusCode < 200 || res.statusCode >= 300) {
      throw Exception('HTTP ${res.statusCode}: ${res.body}');
    }
  }

  @override
  void dispose() {
    _disposed = true;
    _reconnectTimer?.cancel();
    _pingTimer?.cancel();
    _wsSub?.cancel();
    try {
      _channel?.sink.close();
    } catch (_) {}
    super.dispose();
  }
}
