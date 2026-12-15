import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import 'screens/home_shell.dart';
import 'services/fleet_controller.dart';
import 'services/voice_service.dart';
import 'theme/aether_theme.dart';
import 'widgets/aether_splash_overlay.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  LucideIcons.forceCompileTimeTreeShaking();
  unawaited(SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge));
  runApp(const AetherApp());
}

/// Root Aether Android application.
class AetherApp extends StatefulWidget {
  const AetherApp({
    this.fleet,
    this.voice,
    this.showSplash = true,
    super.key,
  });

  final FleetController? fleet;
  final VoiceService? voice;
  final bool showSplash;

  @override
  State<AetherApp> createState() => _AetherAppState();
}

class _AetherAppState extends State<AetherApp> {
  late final FleetController _fleet;
  late final VoiceService _voice;
  late final bool _ownsFleet;
  late final bool _ownsVoice;

  @override
  void initState() {
    super.initState();
    _ownsFleet = widget.fleet == null;
    _ownsVoice = widget.voice == null;
    _fleet = widget.fleet ?? FleetController();
    _voice = widget.voice ?? VoiceService();
    unawaited(_fleet.initialize());
  }

  @override
  void dispose() {
    if (_ownsFleet) _fleet.dispose();
    if (_ownsVoice) _voice.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: _fleet,
      builder: (context, _) {
        final isDark = _fleet.isDarkMode;
        return AnnotatedRegion<SystemUiOverlayStyle>(
          value: isDark
              ? SystemUiOverlayStyle.light.copyWith(
                  statusBarColor: Colors.transparent,
                  systemNavigationBarColor: Colors.transparent,
                )
              : SystemUiOverlayStyle.dark.copyWith(
                  statusBarColor: Colors.transparent,
                  systemNavigationBarColor: Colors.transparent,
                ),
          child: MaterialApp(
            title: 'Aether',
            debugShowCheckedModeBanner: false,
            theme: AetherTheme.light(),
            darkTheme: AetherTheme.dark(),
            themeMode: _fleet.themeMode,
            builder: (context, child) {
              return Stack(
                children: [
                  ?child,
                  if (widget.showSplash)
                    const Positioned.fill(child: AetherSplashOverlay()),
                ],
              );
            },
            home: HomeShell(
              fleet: _fleet,
              voice: _voice,
              showSplash: false,
            ),
          ),
        );
      },
    );
  }
}
