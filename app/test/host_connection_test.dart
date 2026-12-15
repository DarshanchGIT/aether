import 'dart:async';
import 'dart:convert';

import 'package:aether/models/models.dart';
import 'package:aether/services/host_connection.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:stream_channel/stream_channel.dart';
import 'package:web_socket_channel/web_socket_channel.dart';

class _FakeWebSocketSink implements WebSocketSink {
  final List<dynamic> sent = [];
  bool closed = false;

  @override
  void add(dynamic data) => sent.add(data);

  @override
  void addError(Object error, [StackTrace? stackTrace]) {}

  @override
  Future<void> addStream(Stream<dynamic> stream) async {
    await for (final item in stream) {
      sent.add(item);
    }
  }

  @override
  Future<void> close([int? closeCode, String? closeReason]) async {
    closed = true;
  }

  @override
  Future<void> get done => Future.value();
}

class _FakeWebSocketChannel extends StreamChannelMixin<dynamic>
    implements WebSocketChannel {
  final StreamController<dynamic> _incoming = StreamController<dynamic>.broadcast();
  final _FakeWebSocketSink _sink = _FakeWebSocketSink();

  @override
  int? get closeCode => null;

  @override
  String? get closeReason => null;

  @override
  String? get protocol => null;

  @override
  Future<void> get ready => Future.value();

  @override
  WebSocketSink get sink => _sink;

  @override
  Stream<dynamic> get stream => _incoming.stream;

  void dispose() => _incoming.close();
}

void main() {
  group('HostConnection', () {
    test('falls back to Tailscale when LAN health check fails', () async {
      final host = const PairedHost(
        machineId: 'm-1',
        hostname: 'workstation',
        lanUrl: 'http://192.168.1.99:7777',
        tailscaleUrl: 'http://100.64.0.10:7777',
        token: 'secret',
      );

      final fakeWs = _FakeWebSocketChannel();
      final client = MockClient((request) async {
        if (request.url.toString() == 'http://192.168.1.99:7777/health') {
          return http.Response('unreachable', 503);
        }
        if (request.url.toString() == 'http://100.64.0.10:7777/health') {
          return http.Response(
            jsonEncode({
              'ok': true,
              'machineId': 'm-1',
              'hostname': 'workstation',
              'version': 1,
            }),
            200,
          );
        }
        if (request.url.toString() == 'http://100.64.0.10:7777/api/sessions') {
          expect(request.headers['Authorization'], 'Bearer secret');
          return http.Response(jsonEncode({'sessions': []}), 200);
        }
        return http.Response('not found', 404);
      });

      final conn = HostConnection(
        host: host,
        httpClient: client,
        webSocketFactory: (_) => fakeWs,
      );

      await conn.connect();
      expect(conn.route, ConnectionRoute.tailscale);
      expect(conn.activeBaseUrl, 'http://100.64.0.10:7777');

      conn.dispose();
      fakeWs.dispose();
    });

    test('handles WS snapshot, delta streaming, and approval lifecycle', () {
      final host = const PairedHost(
        machineId: 'm-2',
        hostname: 'thinkpad',
        lanUrl: 'http://192.168.1.10:7777',
        token: 'tok',
      );

      final approvalsSeen = <ApprovalRequest>[];
      final conn = HostConnection(
        host: host,
        onApprovalRequested: (_, apr) => approvalsSeen.add(apr),
      );

      conn.handleServerEvent({
        'type': 'sessions.snapshot',
        'sessions': [
          {
            'id': 'claude:s1',
            'agent': 'claude',
            'origin': 'vscode',
            'title': 'aether',
            'cwd': '/home/darshan/aether',
            'status': 'running',
            'updatedAt': '2026-12-13T09:00:00Z',
          },
        ],
      });
      expect(conn.sessions.length, 1);

      conn.handleServerEvent({
        'type': 'message.delta',
        'sessionId': 'claude:s1',
        'messageId': 'm1',
        'delta': 'Hello ',
      });
      conn.handleServerEvent({
        'type': 'message.delta',
        'sessionId': 'claude:s1',
        'messageId': 'm1',
        'delta': 'world',
      });
      expect(conn.messagesFor('claude:s1').single.text, 'Hello world');

      conn.handleServerEvent({
        'type': 'approval.requested',
        'approval': {
          'id': 'apr-42',
          'sessionId': 'claude:s1',
          'agent': 'claude',
          'toolName': 'Bash',
          'summary': 'Run tests',
          'commandOrDetail': 'flutter test',
          'cwd': '/home/darshan/aether',
          'createdAt': '2026-12-13T09:01:00Z',
        },
      });
      expect(approvalsSeen.length, 1);
      expect(conn.sessions.single.status, SessionStatus.needsApproval);

      conn.handleServerEvent({
        'type': 'approval.resolved',
        'approvalId': 'apr-42',
        'sessionId': 'claude:s1',
        'decision': 'allow',
      });
      expect(conn.sessions.single.status, SessionStatus.running);
      expect(conn.sessions.single.pendingApproval, isNull);

      conn.dispose();
    });

    test('sendPrompt appends optimistic user message and dedupes server echo', () async {
      final host = const PairedHost(
        machineId: 'm-3',
        hostname: 'dev-laptop',
        lanUrl: 'http://192.168.1.10:7777',
        token: 'tok',
      );
      final fakeWs = _FakeWebSocketChannel();
      final client = MockClient((request) async {
        if (request.url.path == '/health') {
          return http.Response(
            jsonEncode({
              'ok': true,
              'machineId': 'm-3',
              'hostname': 'dev-laptop',
              'version': 1,
            }),
            200,
          );
        }
        if (request.url.path == '/api/sessions') {
          return http.Response(
            jsonEncode({
              'sessions': [
                {
                  'id': 'claude:s1',
                  'agent': 'claude',
                  'origin': 'cli',
                  'title': 'aether',
                  'cwd': '/home/darshan/aether',
                  'status': 'idle',
                  'updatedAt': '2026-12-13T09:00:00Z',
                },
              ],
              'total': 1,
              'hasMore': false,
            }),
            200,
          );
        }
        return http.Response('not found', 404);
      });

      final conn = HostConnection(
        host: host,
        httpClient: client,
        webSocketFactory: (_) => fakeWs,
      );
      await conn.connect();

      conn.sendPrompt('claude:s1', '  Add pagination tests  ');

      // Optimistic message & running status applied in 0ms.
      final msgsAfterSend = conn.messagesFor('claude:s1');
      expect(msgsAfterSend, hasLength(1));
      expect(msgsAfterSend.single.id, startsWith('local-user:'));
      expect(msgsAfterSend.single.role, ChatRole.user);
      expect(msgsAfterSend.single.text, 'Add pagination tests');
      expect(conn.sessions.single.status, SessionStatus.running);
      expect(fakeWs._sink.sent, hasLength(1));

      // Server echoes the persisted user message -> replaces optimistic entry in place.
      conn.handleServerEvent({
        'type': 'message.append',
        'sessionId': 'claude:s1',
        'message': {
          'id': 'srv-user-99',
          'sessionId': 'claude:s1',
          'role': 'user',
          'text': 'Add pagination tests',
          'timestamp': '2026-12-13T09:01:00Z',
        },
      });

      final msgsAfterEcho = conn.messagesFor('claude:s1');
      expect(msgsAfterEcho, hasLength(1));
      expect(msgsAfterEcho.single.id, 'srv-user-99');
      expect(msgsAfterEcho.single.text, 'Add pagination tests');

      conn.dispose();
      fakeWs.dispose();
    });

    test('sendPrompt sets lastError when offline and skips optimistic append', () {
      final host = const PairedHost(
        machineId: 'm-offline',
        hostname: 'offline-box',
        lanUrl: 'http://192.168.1.99:7777',
        token: 'tok',
      );
      final conn = HostConnection(host: host);

      conn.sendPrompt('claude:s1', 'Hello?');
      expect(conn.messagesFor('claude:s1'), isEmpty);
      expect(conn.lastError, 'Laptop is offline — prompt could not be sent.');

      conn.dispose();
    });

    test('fetchSessions pagination merges pages and getMessages tracks loading', () async {
      final host = const PairedHost(
        machineId: 'm-page',
        hostname: 'page-box',
        lanUrl: 'http://192.168.1.20:7777',
        token: 'tok',
      );
      final client = MockClient((request) async {
        if (request.url.path == '/api/sessions') {
          final offset = int.tryParse(request.url.queryParameters['offset'] ?? '0') ?? 0;
          if (offset == 0) {
            return http.Response(
              jsonEncode({
                'sessions': [
                  {
                    'id': 'claude:1',
                    'agent': 'claude',
                    'origin': 'cli',
                    'title': 'session-1',
                    'cwd': '/home/darshan/p1',
                    'status': 'idle',
                    'updatedAt': '2026-12-13T10:00:00Z',
                  },
                ],
                'total': 2,
                'hasMore': true,
              }),
              200,
            );
          }
          return http.Response(
            jsonEncode({
              'sessions': [
                {
                  'id': 'agy:2',
                  'agent': 'agy',
                  'origin': 'acp',
                  'title': 'session-2',
                  'cwd': '/home/darshan/p2',
                  'status': 'idle',
                  'updatedAt': '2026-12-13T09:00:00Z',
                },
              ],
              'total': 2,
              'hasMore': false,
            }),
            200,
          );
        }
        if (request.url.path == '/api/sessions/claude%3A1/messages') {
          return http.Response(jsonEncode({'messages': []}), 200);
        }
        return http.Response('not found', 404);
      });

      final conn = HostConnection(host: host, httpClient: client);
      final page1 = await conn.fetchSessions(limit: 1);
      expect(page1.sessions, hasLength(1));
      expect(conn.totalSessions, 2);
      expect(conn.hasMoreSessions, isTrue);

      final page2 = await conn.fetchSessions(limit: 1, offset: 1, append: true);
      expect(page2.sessions, hasLength(1));
      expect(conn.sessions, hasLength(2));
      expect(conn.hasMoreSessions, isFalse);

      expect(conn.hasLoadedMessages('claude:1'), isFalse);
      await conn.getMessages('claude:1');
      expect(conn.isLoadingMessages('claude:1'), isFalse);
      expect(conn.hasLoadedMessages('claude:1'), isTrue);

      conn.dispose();
    });

    test('createSession, setSessionAccessMode, and decideApproval(allowSession) send expected payloads', () async {
      final host = const PairedHost(
        machineId: 'm-mode',
        hostname: 'mode-box',
        lanUrl: 'http://192.168.1.50:7777',
        token: 'tok',
      );
      final fakeWs = _FakeWebSocketChannel();
      Map<String, dynamic>? capturedCreateBody;
      Map<String, dynamic>? capturedPatchBody;

      final client = MockClient((request) async {
        if (request.url.path == '/health') {
          return http.Response(
            jsonEncode({
              'ok': true,
              'machineId': 'm-mode',
              'hostname': 'mode-box',
              'version': 1,
            }),
            200,
          );
        }
        if (request.url.path == '/api/sessions' && request.method == 'GET') {
          return http.Response(
            jsonEncode({'sessions': [], 'total': 0, 'hasMore': false}),
            200,
          );
        }
        if (request.url.path == '/api/sessions' && request.method == 'POST') {
          capturedCreateBody = jsonDecode(request.body) as Map<String, dynamic>;
          return http.Response(
            jsonEncode({
              'session': {
                'id': 'claude:new-1',
                'agent': 'claude',
                'origin': 'cli',
                'title': 'new session',
                'cwd': '/home/darshan/aether',
                'status': 'running',
                'accessMode': capturedCreateBody!['accessMode'],
                'updatedAt': '2026-12-15T04:10:00Z',
              },
            }),
            201,
          );
        }
        if (request.url.path == '/api/sessions/claude%3Anew-1/mode' &&
            request.method == 'PATCH') {
          capturedPatchBody = jsonDecode(request.body) as Map<String, dynamic>;
          return http.Response(
            jsonEncode({
              'session': {
                'id': 'claude:new-1',
                'agent': 'claude',
                'origin': 'cli',
                'title': 'new session',
                'cwd': '/home/darshan/aether',
                'status': 'running',
                'accessMode': capturedPatchBody!['accessMode'],
                'updatedAt': '2026-12-15T04:11:00Z',
              },
            }),
            200,
          );
        }
        return http.Response('not found', 404);
      });

      final conn = HostConnection(
        host: host,
        httpClient: client,
        webSocketFactory: (_) => fakeWs,
      );
      await conn.connect();

      final created = await conn.createSession(
        agent: AgentKind.claude,
        cwd: '/home/darshan/aether',
        prompt: 'Fix lints',
        accessMode: AccessMode.ask,
      );
      expect(capturedCreateBody?['accessMode'], 'ask');
      expect(created.accessMode, AccessMode.ask);

      final patched = await conn.setSessionAccessMode(
        'claude:new-1',
        AccessMode.autoEdit,
      );
      expect(capturedPatchBody?['accessMode'], 'auto_edit');
      expect(patched.accessMode, AccessMode.autoEdit);
      expect(conn.sessions.single.accessMode, AccessMode.autoEdit);

      final approval = ApprovalRequest(
        id: 'apr-99',
        sessionId: 'claude:new-1',
        agent: AgentKind.claude,
        toolName: 'Bash',
        summary: 'Run tests',
        commandOrDetail: 'flutter test',
        cwd: '/home/darshan/aether',
        createdAt: DateTime.utc(2026, 12, 15, 4, 12),
      );
      conn.decideApproval(approval, allow: true, allowSession: true);

      final wsPayload =
          jsonDecode(fakeWs._sink.sent.last as String) as Map<String, dynamic>;
      expect(wsPayload['type'], 'approval.decide');
      expect(wsPayload['approvalId'], 'apr-99');
      expect(wsPayload['decision'], 'allow_session');
      expect(conn.sessions.single.accessMode, AccessMode.fullAuto);

      conn.dispose();
      fakeWs.dispose();
    });

    test('pause() closes WS, clears pending approvals, suppresses alerts, and ignores LAN updates until connect()', () async {
      final host = const PairedHost(
        machineId: 'm-pause',
        hostname: 'pause-box',
        lanUrl: 'http://192.168.1.60:7777',
        token: 'tok',
      );
      var activeWs = _FakeWebSocketChannel();
      var healthCalls = 0;

      final client = MockClient((request) async {
        if (request.url.path == '/health') {
          healthCalls++;
          return http.Response(
            jsonEncode({
              'ok': true,
              'machineId': 'm-pause',
              'hostname': 'pause-box',
              'version': 1,
            }),
            200,
          );
        }
        if (request.url.path == '/api/sessions') {
          return http.Response(
            jsonEncode({
              'sessions': [
                {
                  'id': 'claude:s-pause',
                  'agent': 'claude',
                  'origin': 'cli',
                  'title': 'pause-repo',
                  'cwd': '/home/darshan/pause-repo',
                  'status': 'needs_approval',
                  'updatedAt': '2026-12-15T10:00:00Z',
                  'pendingApproval': {
                    'id': 'apr-1',
                    'sessionId': 'claude:s-pause',
                    'agent': 'claude',
                    'toolName': 'Bash',
                    'summary': 'Run tests',
                    'commandOrDetail': 'flutter test',
                    'cwd': '/home/darshan/pause-repo',
                    'createdAt': '2026-12-15T10:00:00Z',
                  },
                },
              ],
              'total': 1,
              'hasMore': false,
            }),
            200,
          );
        }
        return http.Response('not found', 404);
      });

      final approvalsSeen = <ApprovalRequest>[];
      final conn = HostConnection(
        host: host,
        httpClient: client,
        webSocketFactory: (_) {
          activeWs = _FakeWebSocketChannel();
          return activeWs;
        },
        onApprovalRequested: (_, apr) => approvalsSeen.add(apr),
      );

      await conn.connect();
      expect(conn.isPaused, isFalse);
      expect(conn.isConnected, isTrue);
      expect(conn.route, ConnectionRoute.lan);
      expect(conn.sessions.single.pendingApproval, isNotNull);
      final initialHealthCalls = healthCalls;

      await conn.pause();
      expect(conn.isPaused, isTrue);
      expect(conn.isConnected, isFalse);
      expect(conn.route, ConnectionRoute.paused);
      expect(conn.lastError, isNull);
      expect(activeWs._sink.closed, isTrue);
      expect(conn.sessions.single.pendingApproval, isNull);
      expect(conn.sessions.single.status, SessionStatus.idle);

      // Guard: approvals NEVER fire while paused.
      conn.handleServerEvent({
        'type': 'approval.requested',
        'approval': {
          'id': 'apr-while-paused',
          'sessionId': 'claude:s-pause',
          'agent': 'claude',
          'toolName': 'Bash',
          'summary': 'Should not notify',
          'commandOrDetail': 'echo nope',
          'cwd': '/home/darshan/pause-repo',
          'createdAt': '2026-12-15T10:01:00Z',
        },
      });
      expect(approvalsSeen, isEmpty);

      // Updating LAN URL via mDNS keeps the host paused until user resumes.
      conn.updateHost(host.copyWith(lanUrl: 'http://192.168.1.61:7777'));
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(conn.isPaused, isTrue);
      expect(conn.route, ConnectionRoute.paused);
      expect(conn.host.lanUrl, 'http://192.168.1.61:7777');
      expect(healthCalls, initialHealthCalls);

      // Resuming via connect() clears paused flag and reconnects.
      await conn.connect();
      expect(conn.isPaused, isFalse);
      expect(conn.isConnected, isTrue);
      expect(conn.route, ConnectionRoute.lan);
      expect(healthCalls, greaterThan(initialHealthCalls));

      conn.dispose();
      activeWs.dispose();
    });
  });
}
