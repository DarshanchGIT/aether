import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../models/models.dart';
import '../theme/aether_theme.dart';

/// Brand icon for supported coding agents and local terminal sessions.
class AgentBrandIcon extends StatelessWidget {
  const AgentBrandIcon({
    required this.agent,
    this.size = 15,
    this.fallbackColor,
    this.semanticLabel,
    super.key,
  });

  final AgentKind agent;
  final double size;
  final Color? fallbackColor;
  final String? semanticLabel;

  @override
  Widget build(BuildContext context) {
    final assetPath = switch (agent) {
      AgentKind.claude => 'assets/icons/claude.png',
      AgentKind.agy => 'assets/icons/gemini.png',
      AgentKind.codex => 'assets/icons/codex.png',
      AgentKind.pty => null,
    };

    final Widget glyph = assetPath != null
        ? Image.asset(
            assetPath,
            width: size,
            height: size,
            fit: BoxFit.contain,
            filterQuality: FilterQuality.medium,
            excludeFromSemantics: true,
          )
        : ExcludeSemantics(
            child: Icon(
              LucideIcons.terminal,
              size: size * 0.92,
              color: fallbackColor ?? context.aether.textMuted,
            ),
          );

    if (semanticLabel == null) {
      return glyph;
    }

    return Semantics(
      image: true,
      label: semanticLabel,
      child: glyph,
    );
  }
}
