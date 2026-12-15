import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';

import '../models/models.dart';

/// Handles Android local notifications when an agent requests tool approval.
class NotificationService {
  NotificationService({FlutterLocalNotificationsPlugin? plugin})
    : _plugin = plugin ?? FlutterLocalNotificationsPlugin();

  static const String _channelId = 'aether_approvals_v2';
  static const String _channelName = 'Agent Approvals';
  static const String _channelDescription =
      'Instant alerts when a coding agent requests tool execution approval.';

  /// Returns the Android drawable resource name for [agent]'s notification medallion.
  static String largeIconResourceForAgent(AgentKind agent) => switch (agent) {
    AgentKind.claude => 'ic_notif_agent_claude',
    AgentKind.agy => 'ic_notif_agent_agy',
    AgentKind.codex => 'ic_notif_agent_codex',
    AgentKind.pty => 'ic_notif_agent_pty',
  };

  final FlutterLocalNotificationsPlugin _plugin;
  bool _initialized = false;
  void Function(String? payload)? _onTap;

  Future<void> initialize({void Function(String? payload)? onTap}) async {
    _onTap = onTap;
    if (_initialized) return;

    try {
      const androidSettings = AndroidInitializationSettings('ic_stat_aether');
      const settings = InitializationSettings(android: androidSettings);
      await _plugin.initialize(
        settings,
        onDidReceiveNotificationResponse: (response) {
          _onTap?.call(response.payload);
        },
      );

      if (defaultTargetPlatform == TargetPlatform.android) {
        final androidPlugin = _plugin
            .resolvePlatformSpecificImplementation<
              AndroidFlutterLocalNotificationsPlugin
            >();
        await androidPlugin?.requestNotificationsPermission();
      }
      _initialized = true;
    } on MissingPluginException {
      // Safe no-op in widget/unit test environments.
    } on PlatformException {
      // Safe no-op if notification channel cannot be registered.
    } catch (_) {
      // Do not fail fleet startup on notification initialization issues.
    }
  }

  Future<void> showApprovalNotification({
    required PairedHost host,
    required ApprovalRequest approval,
  }) async {
    if (!_initialized) {
      await initialize(onTap: _onTap);
    }
    try {
      final id = approval.id.hashCode & 0x7fffffff;
      final title =
          '${approval.agent.displayName} · ${host.hostname} needs approval';
      final body = approval.summary.isNotEmpty
          ? approval.summary
          : '${approval.toolName}: ${approval.commandOrDetail}';
      final androidDetails = AndroidNotificationDetails(
        _channelId,
        _channelName,
        channelDescription: _channelDescription,
        icon: 'ic_stat_aether',
        largeIcon: DrawableResourceAndroidBitmap(
          largeIconResourceForAgent(approval.agent),
        ),
        subText: approval.agent.displayName,
        color: const Color(0xFF93C5FD),
        importance: Importance.high,
        priority: Priority.high,
        styleInformation: BigTextStyleInformation(body),
      );
      final details = NotificationDetails(android: androidDetails);

      await _plugin.show(
        id,
        title,
        body,
        details,
        payload: '${host.machineId}|${approval.sessionId}',
      );
    } on MissingPluginException {
      // Safe no-op in tests.
    } on PlatformException {
      // Ignore notification delivery errors.
    } catch (_) {}
  }
}
