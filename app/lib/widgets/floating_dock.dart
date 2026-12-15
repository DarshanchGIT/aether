import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../models/models.dart';
import '../theme/aether_theme.dart';
import 'liquid_glass_surface.dart';
import 'specular_pill_button.dart';

export '../models/models.dart' show AetherTab;

/// Inset frosted Liquid Glass bottom dock + detached 46x46 specular '+' orb.
class FloatingDock extends StatelessWidget {
  const FloatingDock({
    required this.activeTab,
    required this.onSelectTab,
    required this.onNewSession,
    this.pendingApprovalsCount = 0,
    super.key,
  });

  final AetherTab activeTab;
  final ValueChanged<AetherTab> onSelectTab;
  final VoidCallback onNewSession;
  final int pendingApprovalsCount;

  @override
  Widget build(BuildContext context) {
    final p = context.aether;
    final bottomInset = MediaQuery.paddingOf(context).bottom;

    return Positioned(
      left: 0,
      right: 0,
      bottom: 0,
      child: IgnorePointer(
        ignoring: false,
        child: Container(
          padding: EdgeInsets.fromLTRB(16, 20, 16, bottomInset + 14),
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: [
                p.dockScrimStart,
                p.canvasBase.withValues(alpha: 0.88),
                p.canvasBase,
              ],
              stops: const [0.0, 0.55, 1.0],
            ),
          ),
          child: Row(
            children: [
              Expanded(
                child: LiquidGlassPill(
                  padding: const EdgeInsets.all(5),
                  child: Row(
                    children: [
                      _DockItem(
                        label: 'Home',
                        icon: LucideIcons.house,
                        selected: activeTab == AetherTab.home,
                        badgeCount: pendingApprovalsCount,
                        onTap: () => onSelectTab(AetherTab.home),
                      ),
                      _DockItem(
                        label: 'Sessions',
                        icon: LucideIcons.layers,
                        selected: activeTab == AetherTab.sessions,
                        onTap: () => onSelectTab(AetherTab.sessions),
                      ),
                      _DockItem(
                        label: 'Changes',
                        icon: LucideIcons.fileDiff,
                        selected: activeTab == AetherTab.changes,
                        onTap: () => onSelectTab(AetherTab.changes),
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(width: 10),
              SpecularOrbButton(
                icon: LucideIcons.plus,
                size: 46,
                iconSize: 20,
                semanticLabel: 'New session',
                onPressed: onNewSession,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _DockItem extends StatelessWidget {
  const _DockItem({
    required this.label,
    required this.icon,
    required this.selected,
    required this.onTap,
    this.badgeCount = 0,
  });

  final String label;
  final IconData icon;
  final bool selected;
  final VoidCallback onTap;
  final int badgeCount;

  @override
  Widget build(BuildContext context) {
    final p = context.aether;
    final activeBg = p.isDark
        ? const Color(0x1DFFFFFF)
        : const Color(0x140F172A);
    final foreground = selected ? p.textPrimary : p.textMuted;

    return Expanded(
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: AnimatedContainer(
          duration: MediaQuery.disableAnimationsOf(context)
              ? Duration.zero
              : const Duration(milliseconds: 160),
          curve: Curves.easeOut,
          padding: const EdgeInsets.symmetric(vertical: 9, horizontal: 8),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(9999),
            color: selected ? activeBg : Colors.transparent,
          ),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            mainAxisSize: MainAxisSize.min,
            children: [
              Stack(
                clipBehavior: Clip.none,
                children: [
                  Icon(icon, size: 16, color: foreground),
                  if (badgeCount > 0)
                    Positioned(
                      right: -4,
                      top: -3,
                      child: Container(
                        width: 7,
                        height: 7,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          color: p.statusApproval,
                        ),
                      ),
                    ),
                ],
              ),
              const SizedBox(width: 6),
              Flexible(
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: AetherTypography.buttonLabel(
                    p,
                    size: 13.5,
                    color: foreground,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
