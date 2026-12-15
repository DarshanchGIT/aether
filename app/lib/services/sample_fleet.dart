import '../models/models.dart';

/// Sample multi-laptop workspace used when the user enables
/// "Preview Sample Workspace" before pairing a physical laptop.
abstract final class SampleFleet {
  static final PairedHost laptopPrimary = PairedHost(
    machineId: 'sample-dev-laptop',
    hostname: 'dev-laptop',
    lanUrl: 'http://192.168.1.10:7777',
    tailscaleUrl: 'http://100.64.0.10:7777',
    token: 'sample-token-1',
  );

  static final PairedHost laptopSecondary = PairedHost(
    machineId: 'sample-gpu-node',
    hostname: 'gpu-workstation',
    lanUrl: 'http://192.168.1.24:7777',
    tailscaleUrl: 'http://100.64.0.24:7777',
    token: 'sample-token-2',
  );

  static List<PairedHost> get hosts => [laptopPrimary, laptopSecondary];

  static Map<String, ConnectionRoute> get routes => {
    laptopPrimary.machineId: ConnectionRoute.lan,
    laptopSecondary.machineId: ConnectionRoute.tailscale,
  };

  static List<SessionSummary> initialSessionsFor(String machineId) {
    final now = DateTime.now().toUtc();
    if (machineId == laptopPrimary.machineId) {
      return [
        SessionSummary(
          id: 'claude:payments-retry',
          agent: AgentKind.claude,
          origin: SessionOrigin.vscode,
          title: 'payments-api · idempotency retry',
          cwd: '/home/darshan/src/payments-api',
          status: SessionStatus.needsApproval,
          updatedAt: now.subtract(const Duration(minutes: 2)),
          lastPreview: 'Run integration test suite against local Postgres',
          pendingApproval: ApprovalRequest(
            id: 'apr-sample-1',
            sessionId: 'claude:payments-retry',
            agent: AgentKind.claude,
            toolName: 'Bash',
            summary: 'Run idempotency & retry integration suite',
            commandOrDetail:
                'DATABASE_URL=postgres://postgres@localhost:5432/payments_test cargo test --package payments-worker --test idempotency_retry -- --nocapture',
            cwd: '/home/darshan/src/payments-api',
            createdAt: now.subtract(const Duration(minutes: 2)),
          ),
          diffStats: const DiffStats(
            files: 2,
            added: 43,
            deleted: 11,
            branch: 'feat/idempotency-jitter',
          ),
        ),
        SessionSummary(
          id: 'agy:aether-bridge',
          agent: AgentKind.agy,
          origin: SessionOrigin.acp,
          title: 'aether-bridge · mDNS advertiser',
          cwd: '/home/darshan/src/aether/bridge',
          status: SessionStatus.running,
          updatedAt: now.subtract(const Duration(minutes: 7)),
          lastPreview: 'Verifying TXT record propagation across wlan0',
          diffStats: const DiffStats(
            files: 1,
            added: 18,
            deleted: 4,
            branch: 'main',
          ),
        ),
        SessionSummary(
          id: 'pty:dev-logs',
          agent: AgentKind.pty,
          origin: SessionOrigin.pty,
          title: 'systemd · bridge journal',
          cwd: '/home/darshan',
          status: SessionStatus.idle,
          updatedAt: now.subtract(const Duration(minutes: 34)),
          lastPreview: 'journalctl --user -u aether-bridge -f',
        ),
      ];
    }

    return [
      SessionSummary(
        id: 'codex:eval-harness',
        agent: AgentKind.codex,
        origin: SessionOrigin.appServer,
        title: 'eval-harness · batch tokenizer',
        cwd: '/home/darshan/ml/eval-harness',
        status: SessionStatus.idle,
        updatedAt: now.subtract(const Duration(minutes: 19)),
        lastPreview: 'Benchmarked 4-bit KV cache throughput (+14.2%)',
        diffStats: const DiffStats(
          files: 1,
          added: 27,
          deleted: 9,
          branch: 'feat/kv-cache',
        ),
      ),
    ];
  }

  static List<ChatMessage> messagesFor(String sessionId) {
    final now = DateTime.now().toUtc();
    if (sessionId == 'claude:payments-retry') {
      return [
        ChatMessage(
          id: 'm1',
          sessionId: sessionId,
          role: ChatRole.user,
          text:
              'Add exponential jitter to the Stripe webhook retry worker and make sure duplicate keys return the cached receipt.',
          timestamp: now.subtract(const Duration(minutes: 9)),
        ),
        ChatMessage(
          id: 'm2',
          sessionId: sessionId,
          role: ChatRole.assistant,
          text:
              'I inspected the webhook dispatcher in `src/retry_worker.rs`. Right now retries use fixed 5s backoff and re-insert into `webhook_events` without checking the existing idempotency key.',
          timestamp: now.subtract(const Duration(minutes: 7)),
        ),
        ChatMessage(
          id: 'm3',
          sessionId: sessionId,
          role: ChatRole.tool,
          text: 'Updated retry backoff and idempotency upsert.',
          toolName: 'Edit',
          toolInput: {
            'file_path': 'src/retry_worker.rs',
            'summary': 'Added decorrelated jitter + ON CONFLICT DO NOTHING receipt lookup',
          },
          timestamp: now.subtract(const Duration(minutes: 4)),
        ),
        ChatMessage(
          id: 'm4',
          sessionId: sessionId,
          role: ChatRole.assistant,
          text:
              'The worker now computes full-jitter exponential backoff capped at 90 seconds and returns the stored `receipt_id` when the idempotency key already settled. I am ready to run the integration suite to verify concurrent replays.',
          timestamp: now.subtract(const Duration(minutes: 2)),
        ),
      ];
    }

    if (sessionId == 'agy:aether-bridge') {
      return [
        ChatMessage(
          id: 'm10',
          sessionId: sessionId,
          role: ChatRole.user,
          text: 'Advertise _aether._tcp with machineId and version=1 TXT records.',
          timestamp: now.subtract(const Duration(minutes: 11)),
        ),
        ChatMessage(
          id: 'm11',
          sessionId: sessionId,
          role: ChatRole.assistant,
          text:
              'Wired `bonjour-service` to publish `_aether._tcp` on port 7777 and re-announce whenever network interfaces change.',
          timestamp: now.subtract(const Duration(minutes: 7)),
        ),
      ];
    }

    return [
      ChatMessage(
        id: 'm20',
        sessionId: sessionId,
        role: ChatRole.assistant,
        text: 'Session attached. Ready for your next instruction.',
        timestamp: now.subtract(const Duration(minutes: 15)),
      ),
    ];
  }

  static SessionDiffResponse diffFor(String sessionId) {
    return const SessionDiffResponse(
      branch: 'feat/idempotency-jitter',
      totalAdded: 43,
      totalDeleted: 11,
      files: [
        FileDiff(
          path: 'src/retry_worker.rs',
          status: DiffFileStatus.modified,
          added: 34,
          deleted: 9,
          hunks: [
            DiffHunk(
              header: '@@ -41,9 +41,14 @@ pub async fn schedule_retry(',
              lines: [
                DiffLine(
                  kind: DiffLineKind.ctx,
                  lineNumber: '41',
                  text: '    let attempt = job.attempt.min(8);',
                ),
                DiffLine(
                  kind: DiffLineKind.del,
                  lineNumber: '42',
                  text: '-   let delay = Duration::from_secs(5);',
                ),
                DiffLine(
                  kind: DiffLineKind.add,
                  lineNumber: '42',
                  text:
                      '+   let base = 2_u64.pow(attempt).min(90);',
                ),
                DiffLine(
                  kind: DiffLineKind.add,
                  lineNumber: '43',
                  text:
                      '+   let jitter_ms = fastrand::u64(0..=base * 400);',
                ),
                DiffLine(
                  kind: DiffLineKind.add,
                  lineNumber: '44',
                  text:
                      '+   let delay = Duration::from_secs(base) + Duration::from_millis(jitter_ms);',
                ),
                DiffLine(
                  kind: DiffLineKind.ctx,
                  lineNumber: '45',
                  text: '    pool.enqueue_after(job.id, delay).await?;',
                ),
              ],
            ),
          ],
        ),
        FileDiff(
          path: 'tests/idempotency_retry.rs',
          status: DiffFileStatus.added,
          added: 9,
          deleted: 2,
          hunks: [
            DiffHunk(
              header: '@@ -1,4 +1,11 @@',
              lines: [
                DiffLine(
                  kind: DiffLineKind.add,
                  lineNumber: '1',
                  text: '+ #[tokio::test]',
                ),
                DiffLine(
                  kind: DiffLineKind.add,
                  lineNumber: '2',
                  text: '+ async fn duplicate_key_returns_cached_receipt() {',
                ),
                DiffLine(
                  kind: DiffLineKind.add,
                  lineNumber: '3',
                  text: '+     let receipt = worker.dispatch_once("evt_123").await.unwrap();',
                ),
                DiffLine(
                  kind: DiffLineKind.add,
                  lineNumber: '4',
                  text: '+     let replay = worker.dispatch_once("evt_123").await.unwrap();',
                ),
                DiffLine(
                  kind: DiffLineKind.add,
                  lineNumber: '5',
                  text: '+     assert_eq!(receipt.id, replay.id);',
                ),
                DiffLine(
                  kind: DiffLineKind.add,
                  lineNumber: '6',
                  text: '+ }',
                ),
              ],
            ),
          ],
        ),
      ],
    );
  }

  static const String samplePtyOutput =
      'dev@linux-laptop:~/src/aether\$ systemctl --user status aether-bridge\n'
      '● aether-bridge.service - Aether Local Host Bridge\n'
      '   Loaded: loaded (/home/darshan/.config/systemd/user/aether-bridge.service)\n'
      '   Active: active (running) since Sun 2026-12-13 08:12:41 UTC\n'
      '   mDNS: advertising _aether._tcp on :7777 (machineId=8b2c...41f)\n';
}
