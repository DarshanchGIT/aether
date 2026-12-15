import 'package:aether/models/models.dart';
import 'package:aether/services/notification_service.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('NotificationService.largeIconResourceForAgent', () {
    test('maps every AgentKind to its dedicated notification medallion', () {
      expect(
        NotificationService.largeIconResourceForAgent(AgentKind.claude),
        'ic_notif_agent_claude',
      );
      expect(
        NotificationService.largeIconResourceForAgent(AgentKind.agy),
        'ic_notif_agent_agy',
      );
      expect(
        NotificationService.largeIconResourceForAgent(AgentKind.codex),
        'ic_notif_agent_codex',
      );
      expect(
        NotificationService.largeIconResourceForAgent(AgentKind.pty),
        'ic_notif_agent_pty',
      );
    });

    test('returns a distinct non-empty drawable name for every enum value', () {
      final names = AgentKind.values
          .map(NotificationService.largeIconResourceForAgent)
          .toList();
      expect(names.every((n) => n.startsWith('ic_notif_agent_')), isTrue);
      expect(names.toSet().length, AgentKind.values.length);
    });
  });
}
