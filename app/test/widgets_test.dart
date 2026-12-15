import 'dart:async';
import 'dart:convert';

import 'package:aether/main.dart';
import 'package:aether/models/models.dart';
import 'package:aether/screens/changes_screen.dart';
import 'package:aether/screens/home_screen.dart';
import 'package:aether/screens/home_shell.dart';
import 'package:aether/screens/new_session_sheet.dart';
import 'package:aether/screens/session_chat_screen.dart';
import 'package:aether/screens/sessions_screen.dart';
import 'package:aether/services/fleet_controller.dart';
import 'package:aether/services/host_storage.dart';
import 'package:aether/services/link_launcher.dart';
import 'package:aether/services/notification_service.dart';
import 'package:aether/services/voice_service.dart';
import 'package:aether/theme/aether_theme.dart';
import 'package:aether/widgets/aether_markdown_view.dart';
import 'package:aether/widgets/aether_splash_overlay.dart';
import 'package:aether/widgets/agent_brand_icon.dart';
import 'package:aether/widgets/approval_card.dart';
import 'package:aether/widgets/liquid_glass_surface.dart';
import 'package:aether/widgets/specular_pill_button.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:stream_channel/stream_channel.dart';
import 'package:web_socket_channel/web_socket_channel.dart';

class _TestWsSink implements WebSocketSink {
  @override
  void add(dynamic data) {}

  @override
  void addError(Object error, [StackTrace? stackTrace]) {}

  @override
  Future<void> addStream(Stream<dynamic> stream) async {}

  @override
  Future<void> close([int? closeCode, String? closeReason]) async {}

  @override
  Future<void> get done => Future.value();
}

class _TestWsChannel extends StreamChannelMixin<dynamic>
    implements WebSocketChannel {
  final _incoming = StreamController<dynamic>.broadcast();
  final _sink = _TestWsSink();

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

class _SpyNotificationService extends NotificationService {
  final List<ApprovalRequest> shown = [];

  @override
  Future<void> initialize({void Function(String? payload)? onTap}) async {}

  @override
  Future<void> showApprovalNotification({
    required PairedHost host,
    required ApprovalRequest approval,
  }) async {
    shown.add(approval);
  }
}

void main() {
  Widget wrapTheme(Widget child, {bool disableAnimations = false}) {
    return MediaQuery(
      data: MediaQueryData(disableAnimations: disableAnimations),
      child: MaterialApp(
        theme: AetherTheme.light(),
        darkTheme: AetherTheme.dark(),
        themeMode: ThemeMode.dark,
        home: Scaffold(body: child),
      ),
    );
  }

  group('SpecularPillButton & ApprovalCard', () {
    testWidgets('SpecularPillButton renders label and honors disableAnimations', (
      tester,
    ) async {
      var tapped = false;
      await tester.pumpWidget(
        wrapTheme(
          Center(
            child: SpecularPillButton(
              label: 'Allow',
              onPressed: () => tapped = true,
            ),
          ),
          disableAnimations: true,
        ),
      );

      expect(find.text('Allow'), findsOneWidget);
      await tester.tap(find.text('Allow'));
      await tester.pump();
      expect(tapped, isTrue);
    });

    testWidgets(
      'ApprovalCard displays full unwrapped command text without truncation',
      (tester) async {
        const longCommand =
            'DATABASE_URL=postgres://postgres@localhost:5432/payments_test cargo test --package payments-worker --test idempotency_retry -- --nocapture --exact retry_handles_duplicate_webhook_keys';
        final approval = ApprovalRequest(
          id: 'apr-full',
          sessionId: 'claude:1',
          agent: AgentKind.claude,
          toolName: 'Bash',
          summary: 'Run full integration check',
          commandOrDetail: longCommand,
          cwd: '/home/darshan/src/payments-api',
          createdAt: DateTime.utc(2026, 12, 13, 9),
        );

        var allowed = false;
        var declined = false;
        var allowedSession = false;

        await tester.pumpWidget(
          wrapTheme(
            SingleChildScrollView(
              padding: const EdgeInsets.all(16),
              child: ApprovalCard(
                approval: approval,
                hostname: 'dev-laptop',
                onAllow: () => allowed = true,
                onDecline: () => declined = true,
                onAllowSession: () => allowedSession = true,
              ),
            ),
          ),
        );

        expect(find.text(longCommand), findsOneWidget);
        expect(find.text('Decline'), findsOneWidget);
        expect(find.text('Allow'), findsOneWidget);
        expect(find.text('Allow & switch session to Full Auto'), findsOneWidget);

        await tester.tap(find.text('Allow'));
        await tester.pump();
        expect(allowed, isTrue);

        await tester.tap(find.text('Decline'));
        await tester.pump();
        expect(declined, isTrue);

        await tester.tap(find.text('Allow & switch session to Full Auto'));
        await tester.pump();
        expect(allowedSession, isTrue);
      },
    );
  });

  group('HomeScreen, HomeShell & SessionsScreen flows', () {
    testWidgets(
      'HomeScreen empty state -> sample workspace -> approve hero card -> filter navigation',
      (tester) async {
        final fleet = FleetController(
          storage: InMemoryHostStorage(),
          enableMdns: false,
        );
        await fleet.initialize();
        addTearDown(fleet.dispose);

        final voice = VoiceService();
        addTearDown(voice.dispose);

        await tester.pumpWidget(
          MediaQuery(
            data: const MediaQueryData(disableAnimations: true),
            child: MaterialApp(
              theme: AetherTheme.dark(),
              home: HomeShell(
                fleet: fleet,
                voice: voice,
                showSplash: false,
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Empty state with Pair Laptop via QR CTA & Sample Workspace button.
        expect(find.text('Pair Laptop via QR'), findsOneWidget);
        expect(find.text('Preview Sample Workspace'), findsOneWidget);

        // Enable Sample Workspace.
        await tester.tap(find.text('Preview Sample Workspace'));
        await tester.pumpAndSettle();

        // Hero Approval Card, Tailscale banner, Active now, and live agent chips appear.
        expect(find.text('Allow'), findsOneWidget);
        expect(find.text('Decline'), findsOneWidget);
        expect(find.textContaining('Tailscale failover active'), findsOneWidget);
        expect(find.text('Active now'), findsOneWidget);
        expect(find.text('Claude · 1 waiting'), findsOneWidget);
        expect(find.text('Gemini · 1 running'), findsOneWidget);
        expect(find.text('Codex · standby'), findsOneWidget);

        // Approve the pending tool call.
        await tester.tap(find.text('Allow'));
        await tester.pumpAndSettle();

        // Hero Approval Card disappears once resolved.
        expect(find.text('Decline'), findsNothing);
        expect(fleet.pendingApprovals, isEmpty);

        // Scroll to Projects 2-column Bento grid and verify branch & diff badge.
        await tester.scrollUntilVisible(
          find.text('Projects'),
          200,
          scrollable: find.byType(Scrollable).first,
        );
        expect(find.text('Projects'), findsOneWidget);
        expect(find.byType(SliverGrid), findsOneWidget);
        await tester.scrollUntilVisible(
          find.text('payments-api'),
          200,
          scrollable: find.byType(Scrollable).first,
        );
        expect(find.text('feat/idempotency-jitter'), findsOneWidget);
        expect(find.text('+43'), findsWidgets);
        // Move past the FloatingDock bottom overlay before tapping.
        await tester.drag(find.byType(CustomScrollView), const Offset(0, -160));
        await tester.pumpAndSettle();
        await tester.tap(find.text('payments-api'));
        await tester.pumpAndSettle();

        expect(find.text('Folder: payments-api'), findsOneWidget);
        expect(find.text('Showing 1 of 1'), findsOneWidget);

        // Toggle Pin on the filtered Sessions bar and verify Home shows the pin icon.
        expect(find.text('Pin'), findsOneWidget);
        await tester.tap(find.text('Pin'));
        await tester.pumpAndSettle();
        expect(find.text('Unpin'), findsOneWidget);
        expect(
          fleet.isProjectPinned(
            'sample-dev-laptop',
            '/home/darshan/src/payments-api',
          ),
          isTrue,
        );

        // Tap context-aware '+' orb while filtered to payments-api.
        await tester.tap(find.bySemanticsLabel('New session'));
        await tester.pumpAndSettle();
        expect(find.text('New in payments-api'), findsOneWidget);
        expect(find.text('Choose another folder…'), findsOneWidget);

        // Choose 'New in payments-api' -> opens NewSessionSheet pre-filled with project cwd.
        await tester.tap(find.text('New in payments-api'));
        await tester.pumpAndSettle();
        expect(find.text('New Session'), findsOneWidget);
        expect(find.text('/home/darshan/src/payments-api'), findsOneWidget);
      },
    );

    testWidgets(
      'HomeShell system back steps Changes -> Chat -> Sessions -> Home and only allows app pop on Home',
      (tester) async {
        final fleet = FleetController(
          storage: InMemoryHostStorage(),
          enableMdns: false,
        );
        await fleet.initialize();
        fleet.toggleSamplePreview(true);
        addTearDown(fleet.dispose);

        final voice = VoiceService();
        addTearDown(voice.dispose);

        await tester.pumpWidget(
          MediaQuery(
            data: const MediaQueryData(disableAnimations: true),
            child: MaterialApp(
              theme: AetherTheme.dark(),
              home: HomeShell(
                fleet: fleet,
                voice: voice,
                showSplash: false,
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        PopScope<dynamic> shellPopScope() => tester.widget<PopScope<dynamic>>(
          find.byWidgetPredicate((w) => w is PopScope),
        );

        // On Home: root route can pop the app.
        expect(find.byType(HomeScreen), findsOneWidget);
        expect(shellPopScope().canPop, isTrue);

        // 1) Home -> Sessions (filtered by tapping Claude status chip).
        await tester.tap(find.text('Claude · 1 waiting'));
        await tester.pumpAndSettle();
        expect(find.byType(SessionsScreen), findsOneWidget);
        expect(find.text('Showing 1 of 1'), findsOneWidget);
        expect(shellPopScope().canPop, isFalse);

        // 2) Sessions -> Chat (tap payments-api session).
        await tester.tap(find.text('payments-api · idempotency retry'));
        await tester.pumpAndSettle();
        expect(find.byType(SessionChatScreen), findsOneWidget);
        expect(shellPopScope().canPop, isFalse);

        // 3) Chat -> Changes (tap +43 diff pill in top bar).
        await tester.tap(find.text('+43'));
        await tester.pumpAndSettle();
        expect(find.byType(ChangesScreen), findsOneWidget);
        expect(shellPopScope().canPop, isFalse);

        // System Back #1: Changes -> Chat.
        await tester.binding.handlePopRoute();
        await tester.pumpAndSettle();
        expect(find.byType(SessionChatScreen), findsOneWidget);
        expect(find.byType(ChangesScreen), findsNothing);
        expect(shellPopScope().canPop, isFalse);

        // System Back #2: Chat -> Sessions (filter preserved).
        await tester.binding.handlePopRoute();
        await tester.pumpAndSettle();
        expect(find.byType(SessionsScreen), findsOneWidget);
        expect(find.byType(SessionChatScreen), findsNothing);
        expect(find.text('Showing 1 of 1'), findsOneWidget);
        expect(shellPopScope().canPop, isFalse);

        // System Back #3: Sessions -> Home.
        await tester.binding.handlePopRoute();
        await tester.pumpAndSettle();
        expect(find.byType(HomeScreen), findsOneWidget);
        expect(find.byType(SessionsScreen), findsNothing);
        expect(shellPopScope().canPop, isTrue);

        // Once back on Home, Navigator.maybePop() is allowed to pop the app (returns false on root route).
        final shellContext = tester.element(find.byType(HomeShell));
        final handledByApp = await Navigator.of(shellContext).maybePop();
        expect(handledByApp, isFalse);

        // Also verify in-app Back pill from Chat uses the same stack and dock Home resets history.
        await tester.tap(find.text('Sessions'));
        await tester.pumpAndSettle();
        expect(find.byType(SessionsScreen), findsOneWidget);
        await tester.tap(find.text('payments-api · idempotency retry'));
        await tester.pumpAndSettle();
        expect(find.byType(SessionChatScreen), findsOneWidget);

        await tester.tap(find.byIcon(LucideIcons.arrowLeft));
        await tester.pumpAndSettle();
        expect(find.byType(SessionsScreen), findsOneWidget);

        await tester.tap(find.text('Home'));
        await tester.pumpAndSettle();
        expect(find.byType(HomeScreen), findsOneWidget);
        expect(shellPopScope().canPop, isTrue);
      },
    );

    testWidgets(
      'HomeScreen _AgentStatusChip shows standby for 24h-old idle sessions',
      (tester) async {
        final fakeWs = _TestWsChannel();
        final now = DateTime.now().toUtc();
        final sessionsPayload = [
          {
            'id': 'claude:idle-recent',
            'agent': 'claude',
            'origin': 'cli',
            'title': 'recent-idle-task',
            'cwd': '/home/darshan/src/aether',
            'status': 'idle',
            'updatedAt': now.subtract(const Duration(hours: 2)).toIso8601String(),
          },
          {
            'id': 'claude:idle-old',
            'agent': 'claude',
            'origin': 'cli',
            'title': 'old-idle-task',
            'cwd': '/home/darshan/src/aether',
            'status': 'idle',
            'updatedAt': now.subtract(const Duration(hours: 23)).toIso8601String(),
          },
          {
            'id': 'codex:waiting',
            'agent': 'codex',
            'origin': 'app-server',
            'title': 'waiting-codex',
            'cwd': '/home/darshan/src/aether',
            'status': 'needs_approval',
            'updatedAt': now.subtract(const Duration(minutes: 1)).toIso8601String(),
            'diffStats': {
              'files': 2,
              'added': 14,
              'deleted': 3,
              'branch': 'feat/bento-grid',
            },
          },
        ];

        final client = MockClient((request) async {
          if (request.url.path == '/health') {
            return http.Response(
              jsonEncode({
                'ok': true,
                'machineId': 'm-chip',
                'hostname': 'dev-laptop',
                'version': 1,
              }),
              200,
            );
          }
          if (request.url.path == '/api/sessions') {
            return http.Response(
              jsonEncode({
                'sessions': sessionsPayload,
                'total': 3,
                'hasMore': false,
              }),
              200,
            );
          }
          return http.Response('not found', 404);
        });

        final fleet = FleetController(
          storage: InMemoryHostStorage(),
          httpClient: client,
          webSocketFactory: (_) => fakeWs,
          enableMdns: false,
        );
        await fleet.initialize();
        await fleet.addOrUpdateHost(
          const PairedHost(
            machineId: 'm-chip',
            hostname: 'dev-laptop',
            lanUrl: 'http://192.168.1.10:7777',
            token: 'tok',
          ),
        );

        await tester.pumpWidget(
          wrapTheme(
            ListenableBuilder(
              listenable: fleet,
              builder: (context, _) => HomeScreen(
                fleet: fleet,
                onOpenSession: (_) {},
                onOpenSessions: ({agent, projectCwd, projectName}) {},
                onOpenPairScreen: () {},
              ),
            ),
            disableAnimations: true,
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('Claude · standby'), findsOneWidget);
        expect(find.text('Gemini · standby'), findsOneWidget);
        expect(find.text('Codex · 1 waiting'), findsOneWidget);

        await tester.pumpWidget(const SizedBox.shrink());
        fleet.dispose();
        fakeWs.dispose();
      },
    );

    testWidgets(
      'HomeScreen standalone callback triggers filtered Sessions jump',
      (tester) async {
        final fleet = FleetController(
          storage: InMemoryHostStorage(),
          enableMdns: false,
        );
        await fleet.initialize();
        fleet.toggleSamplePreview(true);
        addTearDown(fleet.dispose);

        AgentKind? jumpedAgent;
        String? jumpedCwd;

        await tester.pumpWidget(
          wrapTheme(
            ListenableBuilder(
              listenable: fleet,
              builder: (context, _) => HomeScreen(
                fleet: fleet,
                onOpenSession: (_) {},
                onOpenSessions: ({agent, projectCwd, projectName}) {
                  jumpedAgent = agent;
                  jumpedCwd = projectCwd;
                },
                onOpenPairScreen: () {},
              ),
            ),
            disableAnimations: true,
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.text('Gemini · 1 running'));
        await tester.pump();
        expect(jumpedAgent, AgentKind.agy);
        expect(jumpedCwd, isNull);
      },
    );

    testWidgets(
      'HomeScreen renders Pinned and Projects separately with glacial gradient on pinned cards',
      (tester) async {
        final fleet = FleetController(
          storage: InMemoryHostStorage(),
          enableMdns: false,
        );
        await fleet.initialize();
        fleet.toggleSamplePreview(true);
        addTearDown(fleet.dispose);

        await fleet.togglePinProject(
          machineId: 'sample-dev-laptop',
          cwd: '/home/darshan/src/payments-api',
          projectName: 'payments-api',
        );

        await tester.pumpWidget(
          wrapTheme(
            ListenableBuilder(
              listenable: fleet,
              builder: (context, _) => HomeScreen(
                fleet: fleet,
                onOpenSession: (_) {},
                onOpenSessions: ({agent, projectCwd, projectName}) {},
                onOpenPairScreen: () {},
              ),
            ),
            disableAnimations: true,
          ),
        );
        await tester.pumpAndSettle();

        await tester.scrollUntilVisible(
          find.text('payments-api'),
          200,
          scrollable: find.byType(Scrollable).first,
        );
        expect(find.text('Pinned'), findsOneWidget);

        final pinnedCardSurface = tester.widget<LiquidGlassSurface>(
          find
              .ancestor(
                of: find.text('payments-api'),
                matching: find.byType(LiquidGlassSurface),
              )
              .first,
        );
        expect(pinnedCardSurface.fillGradient, isA<LinearGradient>());
        final gradient = pinnedCardSurface.fillGradient! as LinearGradient;
        expect(
          gradient.colors,
          const [Color(0x288AB4FF), Color(0xCC161B26)],
        );

        await tester.scrollUntilVisible(
          find.text('eval-harness'),
          200,
          scrollable: find.byType(Scrollable).first,
        );
        expect(find.text('Projects'), findsOneWidget);

        final unpinnedCardSurface = tester.widget<LiquidGlassSurface>(
          find
              .ancestor(
                of: find.text('eval-harness'),
                matching: find.byType(LiquidGlassSurface),
              )
              .first,
        );
        expect(unpinnedCardSurface.fillGradient, isNull);

        // Verify light-mode glacial gradient on pinned card.
        await tester.pumpWidget(
          MediaQuery(
            data: const MediaQueryData(disableAnimations: true),
            child: MaterialApp(
              theme: AetherTheme.light(),
              home: Scaffold(
                body: ListenableBuilder(
                  listenable: fleet,
                  builder: (context, _) => HomeScreen(
                    fleet: fleet,
                    onOpenSession: (_) {},
                    onOpenSessions: ({agent, projectCwd, projectName}) {},
                    onOpenPairScreen: () {},
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        await tester.scrollUntilVisible(
          find.text('payments-api'),
          200,
          scrollable: find.byType(Scrollable).first,
        );
        final lightPinnedSurface = tester.widget<LiquidGlassSurface>(
          find
              .ancestor(
                of: find.text('payments-api'),
                matching: find.byType(LiquidGlassSurface),
              )
              .first,
        );
        final lightGradient = lightPinnedSurface.fillGradient! as LinearGradient;
        expect(
          lightGradient.colors,
          const [Color(0x201D4ED8), Color(0xEBFFFFFF)],
        );
      },
    );

    testWidgets(
      'SessionsScreen paginates 10 items per page and expands on Load 10 more',
      (tester) async {
        final fakeWs = _TestWsChannel();

        final sessionsPayload = [
          for (var i = 1; i <= 15; i++)
            {
              'id': 'claude:s$i',
              'agent': 'claude',
              'origin': 'cli',
              'title': 'session-item-$i',
              'cwd': '/home/darshan/repo-$i',
              'status': 'idle',
              'updatedAt': DateTime.utc(2026, 12, 13, 12, 60 - i).toIso8601String(),
            },
        ];

        final client = MockClient((request) async {
          if (request.url.path == '/health') {
            return http.Response(
              jsonEncode({
                'ok': true,
                'machineId': 'm-15',
                'hostname': 'dev-laptop',
                'version': 1,
              }),
              200,
            );
          }
          if (request.url.path == '/api/sessions') {
            return http.Response(
              jsonEncode({
                'sessions': sessionsPayload,
                'total': 15,
                'hasMore': false,
              }),
              200,
            );
          }
          return http.Response('not found', 404);
        });

        final fleet = FleetController(
          storage: InMemoryHostStorage(),
          httpClient: client,
          webSocketFactory: (_) => fakeWs,
          enableMdns: false,
        );
        await fleet.initialize();
        await fleet.addOrUpdateHost(
          const PairedHost(
            machineId: 'm-15',
            hostname: 'dev-laptop',
            lanUrl: 'http://192.168.1.10:7777',
            token: 'tok',
          ),
        );

        await tester.pumpWidget(
          wrapTheme(
            ListenableBuilder(
              listenable: fleet,
              builder: (context, _) => SessionsScreen(
                fleet: fleet,
                onOpenSession: (_) {},
                onOpenPairScreen: () {},
              ),
            ),
            disableAnimations: true,
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('Showing 10 of 15'), findsOneWidget);
        expect(find.text('session-item-1'), findsOneWidget);
        expect(find.text('session-item-15'), findsNothing);

        // Scroll to the bottom footer and expand if not already auto-loaded.
        await tester.scrollUntilVisible(
          find.textContaining('sessions loaded'),
          240,
          scrollable: find.byType(Scrollable).first,
        ).catchError((_) async {
          final loadMore = find.text('Load 10 more (5 remaining)');
          if (loadMore.evaluate().isNotEmpty) {
            await tester.tap(loadMore);
            await tester.pumpAndSettle();
          }
        });
        await tester.pumpAndSettle();

        if (find.text('Load 10 more (5 remaining)').evaluate().isNotEmpty) {
          await tester.tap(find.text('Load 10 more (5 remaining)'));
          await tester.pumpAndSettle();
        }

        expect(find.text('session-item-15'), findsOneWidget);
        expect(find.text('All 15 sessions loaded'), findsOneWidget);

        // Scroll back to top and verify header count updated to 15 of 15.
        await tester.drag(find.byType(CustomScrollView), const Offset(0, 1800));
        await tester.pumpAndSettle();
        expect(find.text('Showing 15 of 15'), findsOneWidget);

        // Dispose FleetController before test invariant check so WS ping timer cancels cleanly.
        await tester.pumpWidget(const SizedBox.shrink());
        fleet.dispose();
        fakeWs.dispose();
      },
    );

    testWidgets(
      'FleetController.toggleHostPaused persists paused state, suppresses notifications, and updates ConnectedMachinesDrawer + Home pill',
      (tester) async {
        final fakeWs = _TestWsChannel();
        final spyNotifs = _SpyNotificationService();
        final storage = InMemoryHostStorage(
          initialHosts: const [
            PairedHost(
              machineId: 'm-live-1',
              hostname: 'dev-laptop',
              lanUrl: 'http://192.168.1.10:7777',
              tailscaleUrl: 'http://100.64.0.10:7777',
              token: 'tok-1',
            ),
          ],
        );

        final client = MockClient((request) async {
          if (request.url.toString() == 'http://192.168.1.10:7777/health') {
            return http.Response('offline', 503);
          }
          if (request.url.toString() == 'http://100.64.0.10:7777/health') {
            return http.Response(
              jsonEncode({
                'ok': true,
                'machineId': 'm-live-1',
                'hostname': 'dev-laptop',
                'version': 1,
              }),
              200,
            );
          }
          if (request.url.path == '/api/sessions') {
            return http.Response(
              jsonEncode({'sessions': [], 'total': 0, 'hasMore': false}),
              200,
            );
          }
          return http.Response('not found', 404);
        });

        final fleet = FleetController(
          storage: storage,
          notifications: spyNotifs,
          httpClient: client,
          webSocketFactory: (_) => fakeWs,
          enableMdns: false,
        );
        await fleet.initialize();
        await tester.runAsync(() async {
          for (var i = 0; i < 30 && fleet.onlineHostCount == 0; i++) {
            await Future<void>.delayed(const Duration(milliseconds: 10));
          }
        });

        expect(fleet.routeForHost('m-live-1'), ConnectionRoute.tailscale);
        expect(fleet.onlineHostCount, 1);
        expect(fleet.hasAnyTailscaleRoute, isTrue);
        expect(fleet.tailscaleHostnames, ['dev-laptop']);
        expect(fleet.allHostsPaused, isFalse);

        await tester.pumpWidget(
          wrapTheme(
            ListenableBuilder(
              listenable: fleet,
              builder: (context, _) => HomeScreen(
                fleet: fleet,
                onOpenSession: (_) {},
                onOpenSessions: ({agent, projectCwd, projectName}) {},
                onOpenPairScreen: () {},
              ),
            ),
            disableAnimations: true,
          ),
        );
        await tester.pumpAndSettle();

        // Open Connected Machines drawer from top-right pill.
        expect(find.text('1 Laptop'), findsOneWidget);
        await tester.tap(find.text('1 Laptop'));
        await tester.pumpAndSettle();

        expect(find.text('Connected Machines'), findsOneWidget);
        expect(find.text('dev-laptop'), findsOneWidget);
        expect(find.text('Pause'), findsOneWidget);

        // Tap Pause -> host stays paired, route becomes Paused, alerts off.
        await tester.tap(find.text('Pause'));
        await tester.pump();
        await tester.runAsync(() => Future<void>.delayed(Duration.zero));
        await tester.pumpAndSettle();

        expect(fleet.hosts, hasLength(1));
        expect(fleet.isHostPaused('m-live-1'), isTrue);
        expect(fleet.allHostsPaused, isTrue);
        expect(fleet.routeForHost('m-live-1'), ConnectionRoute.paused);
        expect(fleet.onlineHostCount, 0);
        expect(fleet.hasAnyTailscaleRoute, isFalse);
        expect(fleet.tailscaleHostnames, isEmpty);

        final persisted = await storage.loadHosts();
        expect(persisted.single.paused, isTrue);

        // UI shows Resume button, 'Paused · alerts off', and Home pill indicator.
        expect(find.text('Resume'), findsOneWidget);
        expect(find.text('Paused · alerts off'), findsOneWidget);
        expect(find.text('· Paused'), findsOneWidget);

        // Approval event while paused never triggers notification.
        fleet.connectionFor('m-live-1')!.handleServerEvent({
          'type': 'approval.requested',
          'approval': {
            'id': 'apr-suppressed',
            'sessionId': 'claude:s1',
            'agent': 'claude',
            'toolName': 'Bash',
            'summary': 'Must stay quiet',
            'commandOrDetail': 'ls',
            'cwd': '/home/darshan/aether',
            'createdAt': '2026-12-15T10:02:00Z',
          },
        });
        expect(spyNotifs.shown, isEmpty);

        // Reloading from storage restores paused state without probing.
        final reloaded = FleetController(
          storage: storage,
          notifications: spyNotifs,
          httpClient: client,
          webSocketFactory: (_) => fakeWs,
          enableMdns: false,
        );
        await reloaded.initialize();
        expect(reloaded.isHostPaused('m-live-1'), isTrue);
        expect(reloaded.routeForHost('m-live-1'), ConnectionRoute.paused);
        reloaded.dispose();

        // Tap Resume -> switches back to Pause and reconnects.
        await tester.tap(find.text('Resume'));
        await tester.pump();
        await tester.runAsync(() async {
          for (var i = 0; i < 30 && fleet.onlineHostCount == 0; i++) {
            await Future<void>.delayed(const Duration(milliseconds: 10));
          }
        });
        await tester.pumpAndSettle();

        expect(fleet.isHostPaused('m-live-1'), isFalse);
        expect(fleet.routeForHost('m-live-1'), ConnectionRoute.tailscale);
        expect(find.text('Pause'), findsOneWidget);
        expect(find.text('Paused · alerts off'), findsNothing);
        expect((await storage.loadHosts()).single.paused, isFalse);

        await tester.pumpWidget(const SizedBox.shrink());
        fleet.dispose();
        fakeWs.dispose();
      },
    );
  });

  group('AetherMarkdownView & SessionChatScreen', () {
    testWidgets(
      'AetherMarkdownView renders markdown, extracts links, and strips harness tags',
      (tester) async {
        const raw = '''
<USER_REQUEST>Please inspect **retry logic** and `schedule_retry`.</USER_REQUEST>
<system-reminder>Internal prompt injection that must be hidden</system-reminder>

See [retry worker](file:///home/darshan/src/retry_worker.rs) or literal `<USER_REQUEST>`.

```dart
void main() {
  print('ok');
}
```
''';

        await tester.pumpWidget(
          wrapTheme(
            const SingleChildScrollView(
              padding: EdgeInsets.all(16),
              child: AetherMarkdownView(data: raw),
            ),
          ),
        );

        expect(find.textContaining('retry logic', findRichText: true), findsOneWidget);
        expect(find.textContaining('schedule_retry', findRichText: true), findsOneWidget);
        expect(find.textContaining('retry worker', findRichText: true), findsOneWidget);
        expect(find.textContaining('file:///home/darshan', findRichText: true), findsNothing);
        expect(find.textContaining('Internal prompt injection', findRichText: true), findsNothing);
        // Preserves literal tag inside inline backticks while stripping raw outer tags.
        expect(find.textContaining('<USER_REQUEST>', findRichText: true), findsOneWidget);
        expect(find.text('dart'), findsOneWidget);
        expect(find.text('Copy'), findsOneWidget);
        expect(find.textContaining("print('ok');"), findsOneWidget);
      },
    );

    testWidgets(
      'AetherMarkdownView renders semantic ticket/PR/commit/web links and opens via AetherLinkLauncher',
      (tester) async {
        final openedUrls = <String>[];
        AetherLinkLauncher.debugOnOpenUrl = (url) async {
          openedUrls.add(url);
          return true;
        };
        addTearDown(() => AetherLinkLauncher.debugOnOpenUrl = null);

        const raw = '''
Check Jira https://acme.atlassian.net/browse/PROJ-123, [PR #42](https://github.com/acme/aether/pull/42), commit https://github.com/acme/aether/commit/a1b2c3d4e5f6, and docs at https://example.com/guide).
''';

        await tester.pumpWidget(
          wrapTheme(
            const SelectionArea(
              child: SingleChildScrollView(
                padding: EdgeInsets.all(16),
                child: AetherMarkdownView(data: raw),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.byIcon(LucideIcons.ticket), findsOneWidget);
        expect(find.text('PROJ-123'), findsOneWidget);
        expect(find.byIcon(LucideIcons.gitPullRequest), findsOneWidget);
        expect(find.text('PR #42'), findsOneWidget);
        expect(find.byIcon(LucideIcons.gitCommitHorizontal), findsOneWidget);
        expect(find.text('a1b2c3d'), findsOneWidget);
        expect(find.byIcon(LucideIcons.externalLink), findsOneWidget);
        expect(
          find.textContaining('https://example.com/guide', findRichText: true),
          findsOneWidget,
        );

        await tester.tap(find.text('PROJ-123'));
        await tester.pump();
        await tester.tap(find.text('PR #42'));
        await tester.pump();
        await tester.tap(find.byIcon(LucideIcons.externalLink));
        await tester.pump();

        expect(openedUrls, [
          'https://acme.atlassian.net/browse/PROJ-123',
          'https://github.com/acme/aether/pull/42',
          'https://example.com/guide',
        ]);
      },
    );

    testWidgets(
      'AetherMarkdownView handles 3KB+ multi-table, multi-code-block markdown cleanly',
      (tester) async {
        final buf = StringBuffer()
          ..writeln('# Release Verification Report')
          ..writeln();
        for (var section = 1; section <= 6; section++) {
          buf
            ..writeln('## Section $section: Benchmark Matrix')
            ..writeln(
              'Detailed analysis for module `$section` with **important** bounds and long prose that wraps smoothly across multiple lines in the mobile viewport.',
            )
            ..writeln()
            ..writeln('| Metric | Baseline | Milestone 1.5 | Notes |')
            ..writeln('| --- | --- | --- | --- |')
            ..writeln(
              '| Scroll FPS ($section) | 41 fps | 60 fps | SelectionArea eliminates nested SelectableText gesture contention |',
            )
            ..writeln(
              '| Table Layout ($section) | 18 ms | 3 ms | MinColumnWidth caps overly wide cells at 240px safely |',
            )
            ..writeln()
            ..writeln('```dart')
            ..writeln('Future<void> verifySection$section() async {')
            ..writeln('  final rows = List.generate(20, (i) => i * $section);')
            ..writeln('  assert(rows.isNotEmpty);')
            ..writeln('}')
            ..writeln('```')
            ..writeln();
        }
        final largePayload = buf.toString();
        expect(largePayload.length, greaterThan(3000));

        await tester.pumpWidget(
          wrapTheme(
            SelectionArea(
              child: SingleChildScrollView(
                padding: const EdgeInsets.all(16),
                child: AetherMarkdownView(data: largePayload),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.textContaining('Release Verification Report', findRichText: true), findsOneWidget);
        expect(find.textContaining('Section 6: Benchmark Matrix', findRichText: true), findsOneWidget);
        expect(find.byType(Table), findsNWidgets(6));
        expect(find.text('Copy'), findsNWidgets(6));
      },
    );

    testWidgets(
      'SessionChatScreen collapses consecutive tool calls and renders 30+ messages lazily',
      (tester) async {
        final fakeWs = _TestWsChannel();
        final now = DateTime.now().toUtc();
        final longTranscript = <Map<String, dynamic>>[
          {
            'id': 'msg-user-1',
            'sessionId': 'claude:long',
            'role': 'user',
            'text': 'Refactor the retry worker and verify all checks.',
            'timestamp': now.subtract(const Duration(minutes: 20)).toIso8601String(),
          },
          {
            'id': 'msg-tool-1',
            'sessionId': 'claude:long',
            'role': 'tool',
            'toolName': 'Bash',
            'text': 'git status --short',
            'toolInput': {'command': 'git status --short'},
            'timestamp': now.subtract(const Duration(minutes: 19)).toIso8601String(),
          },
          {
            'id': 'msg-tool-2',
            'sessionId': 'claude:long',
            'role': 'tool',
            'toolName': 'read_file',
            'text': 'Read src/retry_worker.rs',
            'toolInput': {'path': 'src/retry_worker.rs'},
            'timestamp': now.subtract(const Duration(minutes: 18)).toIso8601String(),
          },
          {
            'id': 'msg-tool-3',
            'sessionId': 'claude:long',
            'role': 'tool',
            'toolName': 'Edit',
            'text': 'Updated backoff cap',
            'toolInput': {'path': 'src/retry_worker.rs'},
            'timestamp': now.subtract(const Duration(minutes: 17)).toIso8601String(),
          },
          {
            'id': 'msg-tool-4',
            'sessionId': 'claude:long',
            'role': 'tool',
            'toolName': 'Bash',
            'text': 'cargo test',
            'toolInput': {'command': 'cargo test'},
            'timestamp': now.subtract(const Duration(minutes: 16)).toIso8601String(),
          },
          for (var i = 1; i <= 30; i++)
            {
              'id': 'msg-turn-$i',
              'sessionId': 'claude:long',
              'role': i.isOdd ? 'assistant' : 'user',
              'text': i % 5 == 0
                  ? '### Step $i Table\n\n| Check | Status |\n| --- | --- |\n| Suite $i | Passed |\n\n```bash\necho "step $i"\n```'
                  : 'Transcript entry #$i verifying smooth lazy rendering.',
              'timestamp': now.subtract(Duration(minutes: 15 - (i ~/ 3))).toIso8601String(),
            },
        ];

        final client = MockClient((request) async {
          if (request.url.path == '/health') {
            return http.Response(
              jsonEncode({
                'ok': true,
                'machineId': 'm-chat',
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
                    'id': 'claude:long',
                    'agent': 'claude',
                    'origin': 'cli',
                    'title': 'long-transcript-session',
                    'cwd': '/home/darshan/src/payments-api',
                    'status': 'idle',
                    'updatedAt': now.toIso8601String(),
                    'diffStats': {
                      'files': 2,
                      'added': 34,
                      'deleted': 8,
                      'branch': 'feat/jitter',
                    },
                  },
                ],
                'total': 1,
                'hasMore': false,
              }),
              200,
            );
          }
          if (request.url.path.endsWith('/messages')) {
            return http.Response(
              jsonEncode({'messages': longTranscript}),
              200,
            );
          }
          return http.Response('not found', 404);
        });

        final fleet = FleetController(
          storage: InMemoryHostStorage(),
          httpClient: client,
          webSocketFactory: (_) => fakeWs,
          enableMdns: false,
        );
        await fleet.initialize();
        await fleet.addOrUpdateHost(
          const PairedHost(
            machineId: 'm-chat',
            hostname: 'dev-laptop',
            lanUrl: 'http://192.168.1.10:7777',
            token: 'tok',
          ),
        );

        final voice = VoiceService();
        addTearDown(voice.dispose);

        await tester.runAsync(() async {
          for (var i = 0; i < 20 && fleet.allSessions.isEmpty; i++) {
            await Future<void>.delayed(const Duration(milliseconds: 10));
          }
        });
        final initialRef = fleet.allSessions.first;
        fleet.selectSession(initialRef.host.machineId, initialRef.session.id);
        await tester.runAsync(() async {
          await fleet.connectionFor('m-chat')!.getMessages(initialRef.session.id);
        });

        await tester.pumpWidget(
          wrapTheme(
            ListenableBuilder(
              listenable: fleet,
              builder: (context, _) {
                final ref = fleet.allSessions.first;
                return SessionChatScreen(
                  fleet: fleet,
                  voice: voice,
                  sessionRef: ref,
                  onBackToSessions: () {},
                  onOpenChanges: () {},
                );
              },
            ),
            disableAnimations: true,
          ),
        );
        await tester.pumpAndSettle();

        // Ends at bottom: Git Changes Summary Card & Quick-Action Chips visible.
        expect(find.text('feat/jitter'), findsOneWidget);
        expect(find.text('2 files changed'), findsOneWidget);
        expect(find.text('View Diffs →'), findsOneWidget);
        expect(find.text('Review Diffs'), findsOneWidget);
        expect(find.text('Draft MR'), findsOneWidget);
        expect(find.text('Run Tests'), findsOneWidget);

        // Scroll up to the top of the 30+ message transcript.
        await tester.scrollUntilVisible(
          find.textContaining('Ran 4 steps'),
          -400,
          scrollable: find.byType(Scrollable).first,
          maxScrolls: 100,
        );
        await tester.pumpAndSettle();

        // Consecutive tool calls grouped into a single expandable pill.
        expect(find.textContaining('Ran 4 steps'), findsOneWidget);
        // Latest floating pill appears when scrolled far above bottom.
        expect(find.text('Latest'), findsOneWidget);

        // Expand grouped tool run pill.
        await tester.tap(find.textContaining('Ran 4 steps'));
        await tester.pumpAndSettle();
        expect(find.textContaining('Read src/retry_worker.rs'), findsOneWidget);

        // Tap Latest pill to jump back to bottom.
        await tester.tap(find.text('Latest'));
        await tester.pumpAndSettle();
        expect(find.text('Latest'), findsNothing);

        await tester.pumpWidget(const SizedBox.shrink());
        fleet.dispose();
        fakeWs.dispose();
      },
    );

    testWidgets(
      'SessionChatScreen shows distinct empty state and running activity row safely',
      (tester) async {
        final fleet = FleetController(
          storage: InMemoryHostStorage(),
          enableMdns: false,
        );
        await fleet.initialize();
        fleet.toggleSamplePreview(true);
        addTearDown(fleet.dispose);

        final voice = VoiceService();
        addTearDown(voice.dispose);

        final runningRef = fleet.allSessions.firstWhere(
          (r) => r.session.status == SessionStatus.running,
        );

        await tester.pumpWidget(
          wrapTheme(
            SessionChatScreen(
              fleet: fleet,
              voice: voice,
              sessionRef: runningRef,
              onBackToSessions: () {},
              onOpenChanges: () {},
            ),
            disableAnimations: true,
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('Generating response…'), findsOneWidget);

        // Also verify empty session copy when no messages exist.
        final emptySession = SessionSummary(
          id: 'claude:empty',
          agent: AgentKind.claude,
          origin: SessionOrigin.cli,
          title: 'empty-repo',
          cwd: '/home/darshan/empty',
          status: SessionStatus.idle,
          updatedAt: DateTime.utc(2026, 12, 13, 12),
        );
        await tester.pumpWidget(
          wrapTheme(
            SessionChatScreen(
              fleet: fleet,
              voice: voice,
              sessionRef: HostSessionRef(
                host: runningRef.host,
                session: emptySession,
                route: ConnectionRoute.lan,
              ),
              onBackToSessions: () {},
              onOpenChanges: () {},
            ),
            disableAnimations: true,
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('No messages yet · Send a prompt below'), findsOneWidget);
      },
    );

    testWidgets(
      'NewSessionSheet shows Access Mode picker for AI agents, hides for Shell, and sends selected mode',
      (tester) async {
        final fakeWs = _TestWsChannel();
        Map<String, dynamic>? capturedCreateBody;

        final client = MockClient((request) async {
          if (request.url.path == '/health') {
            return http.Response(
              jsonEncode({
                'ok': true,
                'machineId': 'm-new',
                'hostname': 'dev-laptop',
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
          if (request.url.path == '/api/directories') {
            return http.Response(
              jsonEncode({
                'current': '/home/darshan/src/aether',
                'parent': '/home/darshan/src',
                'entries': [],
              }),
              200,
            );
          }
          if (request.url.path == '/api/sessions' && request.method == 'POST') {
            capturedCreateBody =
                jsonDecode(request.body) as Map<String, dynamic>;
            return http.Response(
              jsonEncode({
                'session': {
                  'id': 'claude:created-1',
                  'agent': capturedCreateBody!['agent'],
                  'origin': 'cli',
                  'title': 'created session',
                  'cwd': capturedCreateBody!['cwd'],
                  'status': 'running',
                  'accessMode': capturedCreateBody!['accessMode'],
                  'updatedAt': '2026-12-15T04:20:00Z',
                },
              }),
              201,
            );
          }
          return http.Response('not found', 404);
        });

        final storage = InMemoryHostStorage();
        final fleet = FleetController(
          storage: storage,
          httpClient: client,
          webSocketFactory: (_) => fakeWs,
          enableMdns: false,
        );
        await fleet.initialize();
        await fleet.addOrUpdateHost(
          const PairedHost(
            machineId: 'm-new',
            hostname: 'dev-laptop',
            lanUrl: 'http://192.168.1.10:7777',
            token: 'tok',
          ),
        );

        final voice = VoiceService();
        addTearDown(voice.dispose);

        HostSessionRef? createdRef;
        await tester.pumpWidget(
          wrapTheme(
            NewSessionSheet(
              fleet: fleet,
              voice: voice,
              initialCwd: '/home/darshan/src/aether',
              onCreated: (ref) => createdRef = ref,
            ),
            disableAnimations: true,
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('Access mode'), findsOneWidget);
        expect(find.text('Auto-Edit'), findsOneWidget);
        expect(find.text('Full Auto'), findsOneWidget);
        expect(find.text('Ask All'), findsOneWidget);
        expect(
          find.text(AccessMode.autoEdit.description),
          findsOneWidget,
        );

        // Switching to Shell hides Access mode selector.
        await tester.tap(find.text('Shell'));
        await tester.pumpAndSettle();
        expect(find.text('Access mode'), findsNothing);

        // Switching back to Claude restores Access mode selector.
        await tester.tap(find.text('Claude'));
        await tester.pumpAndSettle();
        expect(find.text('Access mode'), findsOneWidget);

        await tester.tap(find.text('Full Auto'));
        await tester.pumpAndSettle();
        expect(
          find.text(AccessMode.fullAuto.description),
          findsOneWidget,
        );

        await tester.tap(find.text('Start Claude'));
        await tester.pumpAndSettle();

        expect(capturedCreateBody?['accessMode'], 'full_auto');
        expect(fleet.defaultAccessMode, AccessMode.fullAuto);
        expect(await storage.loadDefaultAccessMode(), AccessMode.fullAuto);
        expect(createdRef?.session.accessMode, AccessMode.fullAuto);

        await tester.pumpWidget(const SizedBox.shrink());
        fleet.dispose();
        fakeWs.dispose();
      },
    );

    testWidgets(
      'SessionChatScreen auto-scrolls on incoming approval, shows Approval needed pill when scrolled up, and switches Access Mode live',
      (tester) async {
        final fakeWs = _TestWsChannel();
        final now = DateTime.now().toUtc();
        final transcript = [
          for (var i = 1; i <= 25; i++)
            {
              'id': 'msg-$i',
              'sessionId': 'claude:scroll-test',
              'role': i.isOdd ? 'user' : 'assistant',
              'text': 'Message #$i with enough detail to create a long scrollable transcript.',
              'timestamp': now.subtract(Duration(minutes: 30 - i)).toIso8601String(),
            },
        ];

        final client = MockClient((request) async {
          if (request.url.path == '/health') {
            return http.Response(
              jsonEncode({
                'ok': true,
                'machineId': 'm-scroll',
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
                    'id': 'claude:scroll-test',
                    'agent': 'claude',
                    'origin': 'cli',
                    'title': 'scroll-test',
                    'cwd': '/home/darshan/src/aether',
                    'status': 'running',
                    'accessMode': 'ask',
                    'updatedAt': now.toIso8601String(),
                  },
                ],
                'total': 1,
                'hasMore': false,
              }),
              200,
            );
          }
          if (request.url.path.endsWith('/messages')) {
            return http.Response(jsonEncode({'messages': transcript}), 200);
          }
          if (request.url.path.endsWith('/mode') && request.method == 'PATCH') {
            final body = jsonDecode(request.body) as Map<String, dynamic>;
            return http.Response(
              jsonEncode({
                'session': {
                  'id': 'claude:scroll-test',
                  'agent': 'claude',
                  'origin': 'cli',
                  'title': 'scroll-test',
                  'cwd': '/home/darshan/src/aether',
                  'status': 'needs_approval',
                  'accessMode': body['accessMode'],
                  'updatedAt': now.toIso8601String(),
                },
              }),
              200,
            );
          }
          return http.Response('not found', 404);
        });

        final fleet = FleetController(
          storage: InMemoryHostStorage(),
          httpClient: client,
          webSocketFactory: (_) => fakeWs,
          enableMdns: false,
        );
        await fleet.initialize();
        await fleet.addOrUpdateHost(
          const PairedHost(
            machineId: 'm-scroll',
            hostname: 'dev-laptop',
            lanUrl: 'http://192.168.1.10:7777',
            token: 'tok',
          ),
        );
        await tester.runAsync(() async {
          for (var i = 0; i < 20 && fleet.allSessions.isEmpty; i++) {
            await Future<void>.delayed(const Duration(milliseconds: 10));
          }
        });
        final conn = fleet.connectionFor('m-scroll')!;
        fleet.selectSession('m-scroll', 'claude:scroll-test');
        await tester.runAsync(() async {
          await conn.getMessages('claude:scroll-test');
        });

        final voice = VoiceService();
        addTearDown(voice.dispose);

        await tester.pumpWidget(
          wrapTheme(
            ListenableBuilder(
              listenable: fleet,
              builder: (context, _) => SessionChatScreen(
                fleet: fleet,
                voice: voice,
                sessionRef: fleet.allSessions.first,
                onBackToSessions: () {},
                onOpenChanges: () {},
              ),
            ),
            disableAnimations: true,
          ),
        );
        await tester.pumpAndSettle();

        // Scroll far up so we are no longer near the bottom.
        await tester.scrollUntilVisible(
          find.textContaining('Message #1 '),
          -400,
          scrollable: find.byType(Scrollable).first,
          maxScrolls: 100,
        );
        await tester.pumpAndSettle();
        expect(find.text('Latest'), findsOneWidget);

        // Incoming approval forces auto-scroll to the bottom so ApprovalCard is visible.
        conn.handleServerEvent({
          'type': 'approval.requested',
          'approval': {
            'id': 'apr-scroll-1',
            'sessionId': 'claude:scroll-test',
            'agent': 'claude',
            'toolName': 'Bash',
            'summary': 'Run test suite',
            'commandOrDetail': 'flutter test --reporter expanded',
            'cwd': '/home/darshan/src/aether',
            'createdAt': now.toIso8601String(),
          },
        });
        await tester.pumpAndSettle();

        expect(find.byType(ApprovalCard), findsOneWidget);
        expect(find.text('flutter test --reporter expanded'), findsOneWidget);
        expect(find.text('Allow & switch session to Full Auto'), findsOneWidget);

        // If user scrolls up while approval is still pending, floating pill reads 'Approval needed'.
        await tester.scrollUntilVisible(
          find.textContaining('Message #1 '),
          -400,
          scrollable: find.byType(Scrollable).first,
          maxScrolls: 100,
        );
        await tester.pumpAndSettle();
        expect(find.text('Approval needed'), findsOneWidget);

        // Tap header access mode pill ('Ask') and switch to 'Auto-Edit'.
        await tester.tap(find.text('Ask'));
        await tester.pumpAndSettle();
        expect(find.text('Access Mode'), findsOneWidget);
        await tester.tap(find.text('Auto-Edit'));
        await tester.pumpAndSettle();

        expect(find.text('Auto-Edit'), findsOneWidget);
        expect(conn.sessions.single.accessMode, AccessMode.autoEdit);

        await tester.pumpWidget(const SizedBox.shrink());
        fleet.dispose();
        fakeWs.dispose();
      },
    );
  });

  group('AgentBrandIcon & AetherSplashOverlay', () {
    testWidgets('AgentBrandIcon renders assets for AI agents and icon for pty', (
      tester,
    ) async {
      await tester.pumpWidget(
        wrapTheme(
          const Row(
            children: [
              AgentBrandIcon(agent: AgentKind.claude),
              AgentBrandIcon(agent: AgentKind.agy),
              AgentBrandIcon(agent: AgentKind.codex),
              AgentBrandIcon(agent: AgentKind.pty),
            ],
          ),
        ),
      );

      final images = tester.widgetList<Image>(find.byType(Image)).toList();
      expect(images, hasLength(3));
      expect(
        images.map((img) => (img.image as AssetImage).assetName),
        containsAll([
          'assets/icons/claude.png',
          'assets/icons/gemini.png',
          'assets/icons/codex.png',
        ]),
      );

      final icon = tester.widget<Icon>(find.byType(Icon));
      expect(icon.icon, LucideIcons.terminal);
    });

    testWidgets('AetherSplashOverlay animates, settles, and unmounts cleanly', (
      tester,
    ) async {
      await tester.pumpWidget(
        wrapTheme(
          const Stack(
            children: [
              Center(child: Text('Home Ready')),
              Positioned.fill(child: AetherSplashOverlay()),
            ],
          ),
        ),
      );

      // Mid-splash wordmark is visible.
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.text('Aether'), findsOneWidget);

      // Settles cleanly and unmounts itself once complete.
      await tester.pumpAndSettle();
      expect(find.text('Aether'), findsNothing);
      expect(find.text('Home Ready'), findsOneWidget);
    });

    testWidgets('AetherSplashOverlay skips immediately when animations disabled', (
      tester,
    ) async {
      await tester.pumpWidget(
        wrapTheme(
          const Stack(
            children: [
              Center(child: Text('Home Ready')),
              Positioned.fill(child: AetherSplashOverlay()),
            ],
          ),
          disableAnimations: true,
        ),
      );

      expect(find.text('Aether'), findsNothing);
      expect(find.text('Home Ready'), findsOneWidget);
    });

    testWidgets('AetherApp hosts edge-to-edge splash overlay and settles cleanly', (
      tester,
    ) async {
      final fleet = FleetController(
        storage: InMemoryHostStorage(),
        enableMdns: false,
      );
      await fleet.initialize();
      addTearDown(fleet.dispose);

      final voice = VoiceService();
      addTearDown(voice.dispose);

      await tester.pumpWidget(
        AetherApp(
          fleet: fleet,
          voice: voice,
          showSplash: true,
        ),
      );

      await tester.pump(const Duration(milliseconds: 250));
      expect(find.byType(AetherSplashOverlay), findsOneWidget);
      expect(
        find.descendant(
          of: find.byType(AetherSplashOverlay),
          matching: find.text('Aether'),
        ),
        findsOneWidget,
      );

      await tester.pump(const Duration(milliseconds: 700));
      await tester.pump();
      expect(
        find.descendant(
          of: find.byType(AetherSplashOverlay),
          matching: find.text('Aether'),
        ),
        findsNothing,
      );
      expect(find.text('Pair Laptop via QR'), findsOneWidget);

      // Verify pumpAndSettle completes cleanly when system animations are disabled.
      tester.platformDispatcher.accessibilityFeaturesTestValue =
          const FakeAccessibilityFeatures(disableAnimations: true);
      addTearDown(
        tester.platformDispatcher.clearAccessibilityFeaturesTestValue,
      );
      await tester.pumpAndSettle();
      expect(find.text('Pair Laptop via QR'), findsOneWidget);
    });
  });
}
