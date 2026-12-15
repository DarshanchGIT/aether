import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../models/models.dart';
import '../services/fleet_controller.dart';
import '../theme/aether_theme.dart';
import 'agent_brand_icon.dart';
import 'liquid_glass_surface.dart';
import 'specular_pill_button.dart';
import 'status_dot.dart';

/// Smoothly expands/collapses inline Liquid Glass sections when animations are enabled.
class AnimatedGlassSection extends StatelessWidget {
  const AnimatedGlassSection({
    required this.disableAnimations,
    required this.child,
    super.key,
  });

  final bool disableAnimations;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    if (disableAnimations) return child;
    return AnimatedSize(
      duration: const Duration(milliseconds: 240),
      curve: Curves.easeOutCubic,
      alignment: Alignment.topCenter,
      child: AnimatedSwitcher(
        duration: const Duration(milliseconds: 220),
        switchInCurve: Curves.easeOutCubic,
        switchOutCurve: Curves.easeInCubic,
        child: child,
      ),
    );
  }
}

/// Small solid status dot indicating whether at least one laptop is reachable.
class FleetPulseDot extends StatelessWidget {
  const FleetPulseDot({required this.online, super.key});

  final bool online;

  @override
  Widget build(BuildContext context) {
    final p = context.aether;
    return Container(
      width: 7,
      height: 7,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: online ? p.statusLive : p.textSubtle,
      ),
    );
  }
}

/// Slim banner shown when one or more laptops are routed over Tailscale failover.
class TailscaleFailoverBanner extends StatelessWidget {
  const TailscaleFailoverBanner({required this.hostnames, super.key});

  final List<String> hostnames;

  @override
  Widget build(BuildContext context) {
    final p = context.aether;
    return LiquidGlassSurface(
      borderRadius: 16,
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      child: Row(
        children: [
          Icon(LucideIcons.globe, size: 15, color: p.accent),
          const SizedBox(width: 9),
          Expanded(
            child: Text(
              'Tailscale failover active · ${hostnames.join(', ')}',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: AetherTypography.metadata(
                p,
                size: 12.5,
                color: p.textPrimary,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Inline Liquid Glass drawer listing paired workstations, theme toggle, and `Pair Laptop`.
class ConnectedMachinesDrawer extends StatelessWidget {
  const ConnectedMachinesDrawer({
    required this.fleet,
    required this.onPairTap,
    super.key,
  });

  final FleetController fleet;
  final VoidCallback onPairTap;

  @override
  Widget build(BuildContext context) {
    final p = context.aether;
    final hosts = fleet.hosts;

    return LiquidGlassSurface(
      borderRadius: 24,
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Text(
                'Connected Machines',
                style: AetherTypography.cardHeading(p),
              ),
              const Spacer(),
              QuietGlassPill(
                onTap: fleet.toggleTheme,
                padding: const EdgeInsets.symmetric(
                  horizontal: 11,
                  vertical: 6,
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      fleet.isDarkMode
                          ? LucideIcons.sun
                          : LucideIcons.moon,
                      size: 13.5,
                      color: p.secondaryPillText,
                    ),
                    const SizedBox(width: 6),
                    Text(
                      fleet.isDarkMode ? 'Light' : 'Dark',
                      style: AetherTypography.metadata(
                        p,
                        size: 12,
                        weight: FontWeight.w500,
                        color: p.secondaryPillText,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          if (hosts.isEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 8),
              child: Text(
                'No Linux laptops paired yet.',
                style: AetherTypography.metadata(p),
              ),
            )
          else
            for (var i = 0; i < hosts.length; i++) ...[
              if (i > 0)
                Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 8,
                  ),
                  child: Container(height: 1, color: p.divider),
                ),
              _MachineRow(
                host: hosts[i],
                route: fleet.routeForHost(hosts[i].machineId),
                isSample: fleet.previewSampleMode,
                onTogglePause: () => fleet.toggleHostPaused(hosts[i].machineId),
                onRemove: fleet.previewSampleMode
                    ? null
                    : () => fleet.removeHost(hosts[i].machineId),
              ),
            ],
          const SizedBox(height: 14),
          SpecularPillButton(
            label: 'Pair Laptop',
            icon: LucideIcons.qrCode,
            expanded: true,
            padding: const EdgeInsets.symmetric(
              horizontal: 16,
              vertical: 12,
            ),
            onPressed: onPairTap,
          ),
        ],
      ),
    );
  }
}

class _MachineRow extends StatelessWidget {
  const _MachineRow({
    required this.host,
    required this.route,
    required this.isSample,
    required this.onTogglePause,
    this.onRemove,
  });

  final PairedHost host;
  final ConnectionRoute route;
  final bool isSample;
  final VoidCallback onTogglePause;
  final VoidCallback? onRemove;

  @override
  Widget build(BuildContext context) {
    final p = context.aether;
    final isPaused = route == ConnectionRoute.paused;
    final routeColor = switch (route) {
      ConnectionRoute.lan => p.statusLive,
      ConnectionRoute.tailscale => p.accent,
      ConnectionRoute.paused => p.textSubtle,
      ConnectionRoute.offline => p.textSubtle,
    };
    final activeUrl =
        route == ConnectionRoute.tailscale && host.tailscaleUrl != null
            ? host.tailscaleUrl!
            : host.lanUrl;

    return Row(
      children: [
        Icon(
          LucideIcons.laptop,
          size: 17,
          color: isPaused ? p.textSubtle : p.textMuted,
        ),
        const SizedBox(width: 10),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                host.hostname,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: AetherTypography.cardHeading(p).copyWith(
                  fontSize: 14.5,
                  color: isPaused ? p.textMuted : p.textPrimary,
                ),
              ),
              const SizedBox(height: 2),
              Row(
                children: [
                  Container(
                    width: 6,
                    height: 6,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: routeColor,
                    ),
                  ),
                  const SizedBox(width: 5),
                  if (isPaused)
                    Flexible(
                      child: Text(
                        'Paused · alerts off',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: AetherTypography.metadata(
                          p,
                          size: 11.5,
                          color: p.textMuted,
                        ),
                      ),
                    )
                  else ...[
                    Text(
                      route.label,
                      style: AetherTypography.metadata(
                        p,
                        size: 11.5,
                        weight: FontWeight.w500,
                        color: routeColor,
                      ),
                    ),
                    const SizedBox(width: 4),
                    Flexible(
                      child: Text(
                        '· $activeUrl',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: AetherTypography.metadata(
                          p,
                          size: 11.5,
                          color: p.textSubtle,
                        ),
                      ),
                    ),
                  ],
                ],
              ),
            ],
          ),
        ),
        const SizedBox(width: 8),
        Semantics(
          button: true,
          label: isPaused
              ? 'Resume ${host.hostname}'
              : 'Pause ${host.hostname}',
          child: QuietGlassPill(
            onTap: onTogglePause,
            selected: isPaused,
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  isPaused ? LucideIcons.play : LucideIcons.pause,
                  size: 12,
                  color: isPaused ? p.accent : p.secondaryPillText,
                ),
                const SizedBox(width: 5),
                Text(
                  isPaused ? 'Resume' : 'Pause',
                  style: AetherTypography.metadata(
                    p,
                    size: 11.5,
                    weight: isPaused ? FontWeight.w600 : FontWeight.w500,
                    color: isPaused ? p.accent : p.secondaryPillText,
                  ),
                ),
              ],
            ),
          ),
        ),
        if (onRemove != null && !isSample) ...[
          const SizedBox(width: 4),
          IconButton(
            onPressed: onRemove,
            icon: Icon(LucideIcons.trash2, size: 15, color: p.textSubtle),
            visualDensity: VisualDensity.compact,
            constraints: const BoxConstraints(minWidth: 32, minHeight: 32),
            padding: EdgeInsets.zero,
            tooltip: 'Unpair laptop',
          ),
        ],
      ],
    );
  }
}

/// Centered Liquid Glass onboarding card shown when zero Linux laptops are paired.
class EmptyFleetCard extends StatelessWidget {
  const EmptyFleetCard({
    required this.onPairLaptop,
    required this.onEnableSample,
    super.key,
  });

  final VoidCallback onPairLaptop;
  final VoidCallback onEnableSample;

  @override
  Widget build(BuildContext context) {
    final p = context.aether;
    return LiquidGlassSurface(
      borderRadius: 26,
      padding: const EdgeInsets.all(24),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          DecoratedBox(
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(13),
              boxShadow: [
                BoxShadow(
                  color: p.shadowColor,
                  offset: const Offset(0, 6),
                  blurRadius: 14,
                  spreadRadius: -3,
                ),
              ],
            ),
            child: ClipRRect(
              borderRadius: BorderRadius.circular(13),
              child: Image.asset(
                'assets/brand/aether_logo.png',
                width: 52,
                height: 52,
                fit: BoxFit.cover,
                filterQuality: FilterQuality.medium,
                excludeFromSemantics: true,
              ),
            ),
          ),
          const SizedBox(height: 18),
          Text(
            'Steer local coding agents',
            style: AetherTypography.screenTitle(p, size: 22),
          ),
          const SizedBox(height: 8),
          Text(
            'Connect directly over Wi-Fi or Tailscale to approve tool calls, follow diffs, and queue prompts across your Linux laptops.',
            style: AetherTypography.bodyProse(
              p,
            ).copyWith(color: p.textMuted, fontSize: 14.5),
          ),
          const SizedBox(height: 14),
          Wrap(
            spacing: 8,
            runSpacing: 6,
            children: [
              for (final agent in const [
                AgentKind.claude,
                AgentKind.agy,
                AgentKind.codex,
              ])
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 6,
                  ),
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(9999),
                    color: p.secondaryPillFill,
                    border: Border.all(color: p.divider),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      AgentBrandIcon(agent: agent, size: 13),
                      const SizedBox(width: 6),
                      Text(
                        agent.displayName,
                        style: AetherTypography.metadata(
                          p,
                          size: 12,
                          weight: FontWeight.w500,
                          color: p.secondaryPillText,
                        ),
                      ),
                    ],
                  ),
                ),
            ],
          ),
          const SizedBox(height: 20),
          SpecularPillButton(
            label: 'Pair Laptop via QR',
            icon: LucideIcons.qrCode,
            expanded: true,
            onPressed: onPairLaptop,
          ),
          const SizedBox(height: 10),
          SizedBox(
            width: double.infinity,
            child: QuietGlassPill(
              onTap: onEnableSample,
              padding: const EdgeInsets.symmetric(vertical: 12),
              child: Center(
                child: Text(
                  'Preview Sample Workspace',
                  style: AetherTypography.buttonLabel(
                    p,
                    color: p.secondaryPillText,
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Airy session row shared between [HomeScreen] and [SessionsScreen].
class SessionRow extends StatelessWidget {
  const SessionRow({
    required this.item,
    required this.onTap,
    this.showPreview = true,
    super.key,
  });

  final HostSessionRef item;
  final VoidCallback onTap;
  final bool showPreview;

  @override
  Widget build(BuildContext context) {
    final p = context.aether;
    final s = item.session;
    final diff = s.diffStats;

    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(18),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 14),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.only(top: 5),
              child: StatusDot(status: s.status),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          s.title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: AetherTypography.cardHeading(p),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Text(
                        _formatRelative(s.updatedAt),
                        style: AetherTypography.metadata(
                          p,
                          size: 12,
                          color: p.textSubtle,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 4),
                  Row(
                    children: [
                      Expanded(
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            AgentBrandIcon(agent: s.agent, size: 14),
                            const SizedBox(width: 5),
                            Flexible(
                              child: Text(
                                '${s.agent.displayName} · ${item.host.hostname}',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: AetherTypography.metadata(p),
                              ),
                            ),
                          ],
                        ),
                      ),
                      if (diff != null && (diff.added > 0 || diff.deleted > 0))
                        Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(
                              '+${diff.added}',
                              style: AetherTypography.code(
                                p,
                                size: 11.5,
                                color: p.diffAddText,
                              ),
                            ),
                            const SizedBox(width: 5),
                            Text(
                              '−${diff.deleted}',
                              style: AetherTypography.code(
                                p,
                                size: 11.5,
                                color: p.diffDelText,
                              ),
                            ),
                          ],
                        ),
                    ],
                  ),
                  if (showPreview &&
                      s.lastPreview != null &&
                      s.lastPreview!.isNotEmpty) ...[
                    const SizedBox(height: 5),
                    Text(
                      s.lastPreview!,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: AetherTypography.metadata(
                        p,
                        size: 13,
                        color: p.textSubtle,
                      ),
                    ),
                  ],
                ],
              ),
            ),
            const SizedBox(width: 6),
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Icon(
                LucideIcons.chevronRight,
                size: 16,
                color: p.textSubtle,
              ),
            ),
          ],
        ),
      ),
    );
  }

  static String _formatRelative(DateTime timestamp) {
    final diff = DateTime.now().toUtc().difference(timestamp.toUtc());
    if (diff.inSeconds < 60) return 'now';
    if (diff.inMinutes < 60) return '${diff.inMinutes}m';
    if (diff.inHours < 24) return '${diff.inHours}h';
    return '${diff.inDays}d';
  }
}
