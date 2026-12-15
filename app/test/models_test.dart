import 'dart:convert';

import 'package:aether/models/models.dart';
import 'package:aether/services/fleet_controller.dart';
import 'package:aether/services/host_storage.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('PROTOCOL.md model parsing', () {
    test('PairedHost.fromQrPayload parses valid QR JSON with null tailscaleUrl', () {
      const payload = '''
      {
        "v": 1,
        "machineId": "uuid-v4-123",
        "hostname": "dev-laptop",
        "lanUrl": "http://192.168.1.10:7777/",
        "tailscaleUrl": null,
        "token": "0123456789abcdef"
      }
      ''';

      final host = PairedHost.fromQrPayload(payload);
      expect(host.v, 1);
      expect(host.machineId, 'uuid-v4-123');
      expect(host.hostname, 'dev-laptop');
      expect(host.lanUrl, 'http://192.168.1.10:7777');
      expect(host.tailscaleUrl, isNull);
      expect(host.token, '0123456789abcdef');
    });

    test('PairedHost.fromQrPayload rejects missing token', () {
      const badPayload = '{"v":1,"machineId":"m1","lanUrl":"http://1.2.3.4:7777"}';
      expect(
        () => PairedHost.fromQrPayload(badPayload),
        throwsFormatException,
      );
    });

    test('PairedHost.fromQrPayload parses compact aether://p URI with and without Tailscale', () {
      const withTs =
          'aether://p?i=mac-1&h=dev-laptop&l=192.168.0.127:7777&s=100.64.0.12:7777&t=tok-abc';
      final hostWithTs = PairedHost.fromQrPayload(withTs);
      expect(hostWithTs.machineId, 'mac-1');
      expect(hostWithTs.hostname, 'dev-laptop');
      expect(hostWithTs.lanUrl, 'http://192.168.0.127:7777');
      expect(hostWithTs.tailscaleUrl, 'http://100.64.0.12:7777');
      expect(hostWithTs.token, 'tok-abc');

      const withoutTs =
          'aether://p?i=mac-2&h=gpu-box&l=https://10.0.0.5:8443/&t=tok-xyz';
      final hostWithoutTs = PairedHost.fromQrPayload(withoutTs);
      expect(hostWithoutTs.machineId, 'mac-2');
      expect(hostWithoutTs.hostname, 'gpu-box');
      expect(hostWithoutTs.lanUrl, 'https://10.0.0.5:8443');
      expect(hostWithoutTs.tailscaleUrl, isNull);
      expect(hostWithoutTs.token, 'tok-xyz');

      expect(
        () => PairedHost.fromQrPayload('aether://p?i=mac-1&l=192.168.0.1:7777'),
        throwsFormatException,
      );
    });

    test('PairedHost.paused JSON round-trip, copyWith, and backwards compatibility', () {
      expect(ConnectionRoute.paused.label, 'Paused');

      final legacy = PairedHost.fromJson({
        'machineId': 'm-legacy',
        'hostname': 'legacy-box',
        'lanUrl': 'http://192.168.1.5:7777',
        'token': 'tok-legacy',
      });
      expect(legacy.paused, isFalse);

      final paused = legacy.copyWith(paused: true);
      expect(paused.paused, isTrue);

      final roundTrip = PairedHost.fromJson(paused.toJson());
      expect(roundTrip.paused, isTrue);
      expect(roundTrip.machineId, 'm-legacy');

      final resumed = roundTrip.copyWith(paused: false);
      expect(resumed.paused, isFalse);
      expect(resumed.toJson()['paused'], isFalse);
    });

    test('AccessMode wire serialization and SessionSummary.fromJson', () {
      expect(AccessMode.autoEdit.wireName, 'auto_edit');
      expect(AccessMode.autoEdit.displayName, 'Auto-Edit');
      expect(AccessMode.autoEdit.shortLabel, 'Auto-Edit');
      expect(AccessMode.fullAuto.wireName, 'full_auto');
      expect(AccessMode.fullAuto.displayName, 'Full Auto');
      expect(AccessMode.ask.wireName, 'ask');
      expect(AccessMode.ask.shortLabel, 'Ask');
      expect(AccessMode.fromWire('auto_edit'), AccessMode.autoEdit);
      expect(AccessMode.fromWire('full_auto'), AccessMode.fullAuto);
      expect(AccessMode.fromWire('ask'), AccessMode.ask);
      expect(
        AccessMode.fromWire('unknown', fallback: AccessMode.autoEdit),
        AccessMode.autoEdit,
      );

      final parsed = SessionSummary.fromJson({
        'id': 'claude:mode-test',
        'agent': 'claude',
        'origin': 'cli',
        'title': 'mode test',
        'cwd': '/home/darshan/aether',
        'status': 'idle',
        'updatedAt': '2026-12-15T04:00:00Z',
        'accessMode': 'full_auto',
      });
      expect(parsed.accessMode, AccessMode.fullAuto);
      expect(parsed.toJson()['accessMode'], 'full_auto');

      final defaulted = SessionSummary.fromJson({
        'id': 'claude:default-mode',
        'agent': 'claude',
        'origin': 'cli',
        'title': 'default mode',
        'cwd': '/home/darshan/aether',
        'status': 'idle',
        'updatedAt': '2026-12-15T04:00:00Z',
      });
      expect(defaulted.accessMode, AccessMode.ask);
    });

    test('SessionSummary parses all enums, pendingApproval, and diffStats', () {
      final raw = jsonDecode('''
      {
        "id": "claude:abc",
        "agent": "claude",
        "origin": "app-server",
        "title": "payments-api",
        "cwd": "/home/darshan/payments-api",
        "status": "needs_approval",
        "updatedAt": "2026-12-13T09:00:00Z",
        "lastPreview": "Running cargo test",
        "pendingApproval": {
          "id": "apr-1",
          "sessionId": "claude:abc",
          "agent": "claude",
          "toolName": "Bash",
          "summary": "Run test suite in payments-api",
          "commandOrDetail": "cargo test --workspace --all-targets",
          "cwd": "/home/darshan/payments-api",
          "createdAt": "2026-12-13T09:00:00Z"
        },
        "diffStats": { "files": 3, "added": 45, "deleted": 12 }
      }
      ''') as Map<String, dynamic>;

      final session = SessionSummary.fromJson(raw);
      expect(session.id, 'claude:abc');
      expect(session.agent, AgentKind.claude);
      expect(session.origin, SessionOrigin.appServer);
      expect(session.status, SessionStatus.needsApproval);
      expect(session.pendingApproval, isNotNull);
      expect(session.pendingApproval!.toolName, 'Bash');
      expect(
        session.pendingApproval!.commandOrDetail,
        'cargo test --workspace --all-targets',
      );
      expect(session.diffStats?.files, 3);
      expect(session.diffStats?.added, 45);
      expect(session.diffStats?.deleted, 12);
      expect(session.diffStats?.branch, isNull);
    });

    test('DiffStats parses optional branch backwards-compatibly', () {
      final withBranch = DiffStats.fromJson({
        'files': 4,
        'added': 82,
        'deleted': 19,
        'branch': 'feat/liquid-glass',
      });
      expect(withBranch.files, 4);
      expect(withBranch.added, 82);
      expect(withBranch.deleted, 19);
      expect(withBranch.branch, 'feat/liquid-glass');
      expect(withBranch.toJson()['branch'], 'feat/liquid-glass');

      final withoutBranch = DiffStats.fromJson({
        'files': 1,
        'added': 5,
        'deleted': 0,
      });
      expect(withoutBranch.branch, isNull);
      expect(withoutBranch.toJson().containsKey('branch'), isFalse);
    });

    test('ChatMessage parses toolInput and queued flag', () {
      final raw = jsonDecode('''
      {
        "id": "msg-9",
        "sessionId": "codex:1",
        "role": "tool",
        "text": "Edited server.ts",
        "toolName": "Edit",
        "toolInput": { "file": "src/server.ts", "line": 42 },
        "timestamp": "2026-12-13T09:05:00Z",
        "queued": true
      }
      ''') as Map<String, dynamic>;

      final msg = ChatMessage.fromJson(raw);
      expect(msg.role, ChatRole.tool);
      expect(msg.toolName, 'Edit');
      expect(msg.toolInput?['file'], 'src/server.ts');
      expect(msg.toolInput?['line'], 42);
      expect(msg.queued, isTrue);
    });

    test('SessionDiffResponse parses hunks and line kinds', () {
      final raw = jsonDecode('''
      {
        "branch": "feat/auth",
        "totalAdded": 2,
        "totalDeleted": 1,
        "files": [
          {
            "path": "src/auth.ts",
            "status": "modified",
            "added": 2,
            "deleted": 1,
            "hunks": [
              {
                "header": "@@ -10,3 +10,4 @@",
                "lines": [
                  { "kind": "ctx", "lineNumber": "10", "text": "const ok = true;" },
                  { "kind": "del", "lineNumber": "11", "text": "-return false;" },
                  { "kind": "add", "lineNumber": "11", "text": "+return ok;" }
                ]
              }
            ]
          }
        ]
      }
      ''') as Map<String, dynamic>;

      final diff = SessionDiffResponse.fromJson(raw);
      expect(diff.branch, 'feat/auth');
      expect(diff.files.length, 1);
      expect(diff.files.first.fileName, 'auth.ts');
      expect(diff.files.first.status, DiffFileStatus.modified);
      expect(diff.files.first.hunks.first.lines[1].kind, DiffLineKind.del);
      expect(diff.files.first.hunks.first.lines[2].kind, DiffLineKind.add);
    });

    test('AgentKind.agy uses Gemini display name and preserves wire value', () {
      expect(AgentKind.agy.wireValue, 'agy');
      expect(AgentKind.agy.displayName, 'Gemini');
      expect(AgentKind.fromWire('agy'), AgentKind.agy);
    });

    test('DirectoryListing parses entries and nullable parent', () {
      final raw = jsonDecode('''
      {
        "current": "/home/darshan/src",
        "parent": "/home/darshan",
        "entries": [
          { "name": "aether", "path": "/home/darshan/src/aether", "isGitRepo": true }
        ]
      }
      ''') as Map<String, dynamic>;

      final listing = DirectoryListing.fromJson(raw);
      expect(listing.current, '/home/darshan/src');
      expect(listing.parent, '/home/darshan');
      expect(listing.entries.single.isGitRepo, isTrue);
    });

    test('PinnedProject serializes cleanly and FleetController.togglePinProject sorts pinned first', () async {
      final pinnedAt = DateTime.utc(2026, 12, 13, 8, 30);
      final pin = PinnedProject(
        machineId: 'sample-gpu-node',
        cwd: '/home/darshan/ml/eval-harness',
        projectName: 'eval-harness',
        pinnedAt: pinnedAt,
      );
      expect(pin.key, 'sample-gpu-node|/home/darshan/ml/eval-harness');

      final roundTrip = PinnedProject.fromJson(pin.toJson());
      expect(roundTrip.machineId, pin.machineId);
      expect(roundTrip.cwd, pin.cwd);
      expect(roundTrip.projectName, 'eval-harness');
      expect(roundTrip.pinnedAt, pinnedAt);

      final fallbackNamed = PinnedProject.fromJson({
        'machineId': 'm1',
        'cwd': '/home/darshan/src/my-repo',
      });
      expect(fallbackNamed.projectName, 'my-repo');

      final storage = InMemoryHostStorage();
      final fleet = FleetController(
        storage: storage,
        enableMdns: false,
      );
      await fleet.initialize();
      fleet.toggleSamplePreview(true);
      addTearDown(fleet.dispose);

      // Pin an older project and a zero-session project.
      await fleet.togglePinProject(
        machineId: 'sample-gpu-node',
        cwd: '/home/darshan/ml/eval-harness',
        projectName: 'eval-harness',
      );
      await fleet.togglePinProject(
        machineId: 'sample-dev-laptop',
        cwd: '/home/darshan/src/zero-session-repo',
        projectName: 'zero-session-repo',
      );

      final projects = fleet.recentProjects;
      expect(projects.take(2).every((p) => p.isPinned), isTrue);
      expect(projects.first.cwd, '/home/darshan/src/zero-session-repo');
      expect(projects.first.totalCount, 0);
      expect(projects[1].cwd, '/home/darshan/ml/eval-harness');
      expect(projects.skip(2).every((p) => !p.isPinned), isTrue);

      // Verify persistence across FleetController reload.
      final reloaded = FleetController(storage: storage, enableMdns: false);
      await reloaded.initialize();
      addTearDown(reloaded.dispose);
      expect(
        reloaded.isProjectPinned(
          'sample-gpu-node',
          '/home/darshan/ml/eval-harness',
        ),
        isTrue,
      );
      expect(
        reloaded.recentProjects.any(
          (p) =>
              p.cwd == '/home/darshan/src/zero-session-repo' &&
              p.isPinned &&
              p.totalCount == 0,
        ),
        isTrue,
      );

      // Toggle off removes pin.
      await fleet.togglePinProject(
        machineId: 'sample-gpu-node',
        cwd: '/home/darshan/ml/eval-harness',
      );
      expect(
        fleet.isProjectPinned(
          'sample-gpu-node',
          '/home/darshan/ml/eval-harness',
        ),
        isFalse,
      );
    });
  });
}
