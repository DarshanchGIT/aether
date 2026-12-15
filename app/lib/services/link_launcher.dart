import 'package:flutter/services.dart';

/// Opens external URLs via Android's native `ACTION_VIEW` intent bridge.
abstract final class AetherLinkLauncher {
  static const MethodChannel _channel = MethodChannel(
    'dev.aether.aether/links',
  );

  /// Optional test hook invoked instead of the platform [MethodChannel].
  static Future<bool> Function(String url)? debugOnOpenUrl;

  /// Launches [url] in the system handler, returning `false` on failure.
  static Future<bool> open(String url) async {
    final trimmed = url.trim();
    if (trimmed.isEmpty) return false;

    final hook = debugOnOpenUrl;
    if (hook != null) {
      return hook(trimmed);
    }

    try {
      final opened = await _channel.invokeMethod<bool>('openUrl', {
        'url': trimmed,
      });
      return opened ?? false;
    } on MissingPluginException {
      return false;
    } on PlatformException {
      return false;
    } catch (_) {
      return false;
    }
  }
}
