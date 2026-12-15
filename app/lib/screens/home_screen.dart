import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../models/models.dart';
import '../services/fleet_controller.dart';
import '../theme/aether_theme.dart';
import '../widgets/agent_brand_icon.dart';
import '../widgets/approval_card.dart';
import '../widgets/fleet_widgets.dart';
import '../widgets/liquid_glass_surface.dart';

/// Callback to navigate to the paginated [SessionsScreen] with optional filters.
typedef OpenSessionsCallback =
    void Function({
      AgentKind? agent,
      String? projectCwd,
      String? projectName,
    });

/// Fleet overview screen (`Home` tab) matching `design_v2.html`:
/// - `Aether` brand header + `N Laptops` pill (toggles Connected Machines drawer)
/// - Compact live agent status strip (`Claude`, `Gemini`, `Codex`)
/// - Optional Tailscale failover banner & Hero Approval Card(s)
/// - `Active now` sessions (active/today capped at 5) + `View all`
/// - `Pinned` & `Projects` grouped by workspace directory
class HomeScreen extends StatefulWidget {
  const HomeScreen({
    required this.fleet,
    required this.onOpenSession,
    required this.onOpenSessions,
    required this.onOpenPairScreen,
    this.onNewSessionInProject,
    super.key,
  });

  final FleetController fleet;
  final ValueChanged<HostSessionRef> onOpenSession;
  final OpenSessionsCallback onOpenSessions;
  final VoidCallback onOpenPairScreen;
  final void Function({String? initialCwd, String? initialMachineId})?
  onNewSessionInProject;

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  bool _machinesExpanded = false;

  @override
  Widget build(BuildContext context) {
    final p = context.aether;
    final fleet = widget.fleet;
    final hosts = fleet.hosts;
    final sessions = fleet.allSessions;
    final approvals = fleet.pendingApprovals;
    final allProjects = fleet.recentProjects;
    final pinnedCount = allProjects.where((proj) => proj.isPinned).length;
    final projects = allProjects
        .take(math.max(6, pinnedCount))
        .toList(growable: false);
    final pinnedProjects = projects
        .where((pr) => pr.isPinned)
        .toList(growable: false);
    final unpinnedProjects = projects
        .where((pr) => !pr.isPinned)
        .toList(growable: false);
    final hasAnyRealOrSample = hosts.isNotEmpty;
    final disableAnimations = MediaQuery.disableAnimationsOf(context);

    final now = DateTime.now().toUtc();
    final activeToday = sessions
        .where(
          (item) =>
              item.session.status == SessionStatus.needsApproval ||
              item.session.status == SessionStatus.running ||
              now.difference(item.session.updatedAt.toUtc()).inHours < 24,
        )
        .take(5)
        .toList(growable: false);
    final fallbackRecent = activeToday.isEmpty
        ? sessions.take(3).toList(growable: false)
        : const <HostSessionRef>[];

    return RefreshIndicator(
      color: p.accent,
      backgroundColor: p.glassStart,
      onRefresh: fleet.refreshAll,
      child: CustomScrollView(
        physics: const AlwaysScrollableScrollPhysics(),
        slivers: [
          // Brand Header
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(20, 14, 20, 12),
              child: Row(
                children: [
                  ClipRRect(
                    borderRadius: BorderRadius.circular(7),
                    child: Image.asset(
                      'assets/brand/aether_logo.png',
                      width: 26,
                      height: 26,
                      fit: BoxFit.cover,
                      filterQuality: FilterQuality.medium,
                      excludeFromSemantics: true,
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      'Aether',
                      style: AetherTypography.screenTitle(p, size: 26),
                    ),
                  ),
                  QuietGlassPill(
                    onTap: () {
                      setState(() => _machinesExpanded = !_machinesExpanded);
                    },
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 8,
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        if (fleet.allHostsPaused)
                          Icon(
                            LucideIcons.pause,
                            size: 12,
                            color: p.textMuted,
                          )
                        else
                          FleetPulseDot(
                            online: fleet.onlineHostCount > 0,
                          ),
                        const SizedBox(width: 7),
                        Text(
                          fleet.previewSampleMode
                              ? 'Sample · 2 Laptops'
                              : '${hosts.length} ${hosts.length == 1 ? 'Laptop' : 'Laptops'}',
                          style: AetherTypography.metadata(
                            p,
                            size: 12.5,
                            weight: FontWeight.w500,
                            color: fleet.allHostsPaused
                                ? p.textMuted
                                : p.textPrimary,
                          ),
                        ),
                        if (fleet.allHostsPaused) ...[
                          const SizedBox(width: 5),
                          Text(
                            '· Paused',
                            style: AetherTypography.metadata(
                              p,
                              size: 12,
                              weight: FontWeight.w500,
                              color: p.textMuted,
                            ),
                          ),
                        ],
                        const SizedBox(width: 5),
                        Icon(
                          _machinesExpanded
                              ? LucideIcons.chevronUp
                              : LucideIcons.chevronDown,
                          size: 14,
                          color: p.textMuted,
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),

          // Connected Machines inline Liquid Glass drawer
          SliverToBoxAdapter(
            child: AnimatedGlassSection(
              disableAnimations: disableAnimations,
              child: _machinesExpanded
                  ? Padding(
                      key: const ValueKey('home-machines-open'),
                      padding: const EdgeInsets.fromLTRB(16, 0, 16, 14),
                      child: ConnectedMachinesDrawer(
                        fleet: fleet,
                        onPairTap: () {
                          setState(() => _machinesExpanded = false);
                          widget.onOpenPairScreen();
                        },
                      ),
                    )
                  : const SizedBox.shrink(key: ValueKey('home-machines-closed')),
            ),
          ),

          if (!hasAnyRealOrSample)
            SliverFillRemaining(
              hasScrollBody: false,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(20, 12, 20, 110),
                child: Center(
                  child: EmptyFleetCard(
                    onPairLaptop: widget.onOpenPairScreen,
                    onEnableSample: () => fleet.toggleSamplePreview(true),
                  ),
                ),
              ),
            )
          else ...[
            // Compact Live Agent Status Strip
            SliverToBoxAdapter(
              child: SizedBox(
                height: 38,
                child: ListView.separated(
                  scrollDirection: Axis.horizontal,
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  itemCount: 3,
                  separatorBuilder: (_, _) => const SizedBox(width: 8),
                  itemBuilder: (context, index) {
                    const agents = [
                      AgentKind.claude,
                      AgentKind.agy,
                      AgentKind.codex,
                    ];
                    final agent = agents[index];
                    return _AgentStatusChip(
                      agent: agent,
                      sessions: sessions,
                      onTap: () => widget.onOpenSessions(agent: agent),
                    );
                  },
                ),
              ),
            ),
            const SliverToBoxAdapter(child: SizedBox(height: 14)),

            // Slim Tailscale Failover banner
            if (fleet.hasAnyTailscaleRoute)
              SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(16, 0, 16, 14),
                  child: TailscaleFailoverBanner(
                    hostnames: fleet.tailscaleHostnames,
                  ),
                ),
              ),

            // Hero Approval Card(s)
            SliverToBoxAdapter(
              child: AnimatedGlassSection(
                disableAnimations: disableAnimations,
                child: approvals.isEmpty
                    ? const SizedBox.shrink(key: ValueKey('home-no-approvals'))
                    : Padding(
                        key: ValueKey(
                          approvals
                              .map((a) => a.session.pendingApproval!.id)
                              .join(','),
                        ),
                        padding: const EdgeInsets.fromLTRB(16, 0, 16, 18),
                        child: Column(
                          children: [
                            for (var i = 0; i < approvals.length; i++) ...[
                              if (i > 0) const SizedBox(height: 12),
                              ApprovalCard(
                                approval:
                                    approvals[i].session.pendingApproval!,
                                hostname: approvals[i].host.hostname,
                                busy: fleet.isApprovalBusy(
                                  approvals[i].host.machineId,
                                  approvals[i].session.pendingApproval!.id,
                                ),
                                onInspect: () =>
                                    widget.onOpenSession(approvals[i]),
                                onDecline: () => fleet.decideApproval(
                                  approvals[i].host.machineId,
                                  approvals[i].session.pendingApproval!,
                                  allow: false,
                                ),
                                onAllow: () => fleet.decideApproval(
                                  approvals[i].host.machineId,
                                  approvals[i].session.pendingApproval!,
                                  allow: true,
                                ),
                                onAllowSession: () => fleet.decideApproval(
                                  approvals[i].host.machineId,
                                  approvals[i].session.pendingApproval!,
                                  allow: true,
                                  allowSession: true,
                                ),
                              ),
                            ],
                          ],
                        ),
                      ),
              ),
            ),

            // Active now header
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(20, 2, 20, 6),
                child: Row(
                  children: [
                    Text(
                      'Active now',
                      style: AetherTypography.metadata(
                        p,
                        size: 12.5,
                        weight: FontWeight.w500,
                        color: p.textMuted,
                      ),
                    ),
                    const Spacer(),
                    if (fleet.previewSampleMode) ...[
                      GestureDetector(
                        onTap: () => fleet.toggleSamplePreview(false),
                        child: Text(
                          'Exit Sample',
                          style: AetherTypography.metadata(
                            p,
                            size: 12.5,
                            weight: FontWeight.w500,
                            color: p.textMuted,
                          ),
                        ),
                      ),
                      const SizedBox(width: 14),
                    ],
                    GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onTap: () => widget.onOpenSessions(),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(vertical: 2),
                        child: Text(
                          'View all',
                          style: AetherTypography.metadata(
                            p,
                            size: 12.5,
                            weight: FontWeight.w500,
                            color: p.accent,
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),

            // Active now rows or calm quiet notice (+ recent fallback if any)
            if (activeToday.isEmpty)
              SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(20, 6, 20, 8),
                  child: Row(
                    children: [
                      Icon(
                        LucideIcons.circleCheck,
                        size: 14,
                        color: p.textSubtle,
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          'All quiet — no agents running right now',
                          style: AetherTypography.metadata(
                            p,
                            size: 13,
                            color: p.textMuted,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),

            if (activeToday.isNotEmpty || fallbackRecent.isNotEmpty)
              SliverPadding(
                padding: const EdgeInsets.symmetric(horizontal: 12),
                sliver: SliverList.separated(
                  itemCount: activeToday.isNotEmpty
                      ? activeToday.length
                      : fallbackRecent.length,
                  separatorBuilder: (_, _) => Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 8),
                    child: Container(height: 1, color: p.divider),
                  ),
                  itemBuilder: (context, index) {
                    final list =
                        activeToday.isNotEmpty ? activeToday : fallbackRecent;
                    final item = list[index];
                    return SessionRow(
                      item: item,
                      showPreview: false,
                      onTap: () => widget.onOpenSession(item),
                    );
                  },
                ),
              ),

            // Pinned & Projects sections
            if (pinnedProjects.isNotEmpty) ...[
              _buildSectionHeader(p, 'Pinned'),
              _buildProjectGrid(
                pinnedProjects,
                isLastSection: unpinnedProjects.isEmpty,
              ),
            ],
            if (unpinnedProjects.isNotEmpty) ...[
              _buildSectionHeader(p, 'Projects'),
              _buildProjectGrid(
                unpinnedProjects,
                isLastSection: true,
              ),
            ],
            if (pinnedProjects.isEmpty && unpinnedProjects.isEmpty)
              const SliverToBoxAdapter(child: SizedBox(height: 116)),
          ],
        ],
      ),
    );
  }

  Widget _buildSectionHeader(AetherPalette p, String title) {
    return SliverToBoxAdapter(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 20, 20, 6),
        child: Text(
          title,
          style: AetherTypography.metadata(
            p,
            size: 12.5,
            weight: FontWeight.w500,
            color: p.textMuted,
          ),
        ),
      ),
    );
  }

  Widget _buildProjectGrid(
    List<ProjectGroup> items, {
    required bool isLastSection,
  }) {
    final fleet = widget.fleet;
    return SliverPadding(
      padding: EdgeInsets.fromLTRB(16, 4, 16, isLastSection ? 116 : 0),
      sliver: SliverGrid(
        gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
          crossAxisCount: 2,
          crossAxisSpacing: 10,
          mainAxisSpacing: 10,
          mainAxisExtent: 132,
        ),
        delegate: SliverChildBuilderDelegate(
          (context, index) {
            final proj = items[index];
            return _ProjectCard(
              project: proj,
              onTap: () => widget.onOpenSessions(
                projectCwd: proj.cwd,
                projectName: proj.projectName,
              ),
              onTogglePin: () => fleet.togglePinProject(
                machineId: proj.host.machineId,
                cwd: proj.cwd,
                projectName: proj.projectName,
              ),
              onNewSession: widget.onNewSessionInProject == null
                  ? null
                  : () => widget.onNewSessionInProject!(
                      initialCwd: proj.cwd,
                      initialMachineId: proj.host.machineId,
                    ),
            );
          },
          childCount: items.length,
        ),
      ),
    );
  }
}

class _AgentStatusChip extends StatelessWidget {
  const _AgentStatusChip({
    required this.agent,
    required this.sessions,
    required this.onTap,
  });

  final AgentKind agent;
  final List<HostSessionRef> sessions;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final p = context.aether;
    final matching = sessions
        .where((s) => s.session.agent == agent)
        .toList(growable: false);
    final runningCount = matching
        .where((s) => s.session.status == SessionStatus.running)
        .length;
    final waitingCount = matching
        .where((s) => s.session.status == SessionStatus.needsApproval)
        .length;

    final String statusLabel;
    if (waitingCount > 0 && runningCount == 0) {
      statusLabel = '$waitingCount waiting';
    } else if (runningCount > 0) {
      statusLabel = '$runningCount running';
    } else {
      statusLabel = 'standby';
    }

    final isActive = runningCount > 0 || waitingCount > 0;
    final Color? dotColor = waitingCount > 0
        ? p.statusApproval
        : (runningCount > 0 ? p.statusLive : null);

    return QuietGlassPill(
      onTap: onTap,
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          AgentBrandIcon(agent: agent, size: 13),
          const SizedBox(width: 6),
          Text(
            '${agent.displayName} · $statusLabel',
            style: AetherTypography.metadata(
              p,
              size: 12,
              weight: FontWeight.w500,
              color: isActive ? p.textPrimary : p.textMuted,
            ),
          ),
          if (dotColor != null) ...[
            const SizedBox(width: 6),
            Container(
              width: 6,
              height: 6,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: dotColor,
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _ProjectCard extends StatelessWidget {
  const _ProjectCard({
    required this.project,
    required this.onTap,
    required this.onTogglePin,
    this.onNewSession,
  });

  final ProjectGroup project;
  final VoidCallback onTap;
  final VoidCallback onTogglePin;
  final VoidCallback? onNewSession;

  @override
  Widget build(BuildContext context) {
    final p = context.aether;
    final branchLabel =
        (project.branch != null && project.branch!.isNotEmpty)
            ? project.branch!
            : 'repo';
    final pinnedGradient = project.isPinned
        ? LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: p.isDark
                ? const [Color(0x288AB4FF), Color(0xCC161B26)]
                : const [Color(0x201D4ED8), Color(0xEBFFFFFF)],
          )
        : null;

    return InkWell(
      onTap: onTap,
      onLongPress: () {
        HapticFeedback.lightImpact();
        onTogglePin();
      },
      borderRadius: BorderRadius.circular(20),
      child: LiquidGlassSurface(
        borderRadius: 20,
        padding: const EdgeInsets.all(14),
        fillGradient: pinnedGradient,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Row(
              children: [
                Icon(LucideIcons.folder, size: 15, color: p.textMuted),
                if (project.isPinned) ...[
                  const SizedBox(width: 4),
                  GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: () {
                      HapticFeedback.selectionClick();
                      onTogglePin();
                    },
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 3,
                        vertical: 2,
                      ),
                      child: Icon(
                        LucideIcons.pin,
                        size: 12.5,
                        color: p.accent,
                      ),
                    ),
                  ),
                ],
                const Spacer(),
                for (var i = 0; i < project.agents.length && i < 3; i++) ...[
                  if (i > 0) const SizedBox(width: 4),
                  AgentBrandIcon(agent: project.agents[i], size: 14),
                ],
                if (onNewSession != null) ...[
                  if (project.agents.isNotEmpty) const SizedBox(width: 6),
                  GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: onNewSession,
                    child: Padding(
                      padding: const EdgeInsets.all(2),
                      child: Icon(
                        LucideIcons.plus,
                        size: 13,
                        color: p.accent,
                      ),
                    ),
                  ),
                ],
              ],
            ),
            Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  project.projectName,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: AetherTypography.cardHeading(p).copyWith(
                    fontSize: 14.5,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  project.shortPath,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: AetherTypography.metadata(
                    p,
                    size: 11.5,
                    color: p.textSubtle,
                  ),
                ),
              ],
            ),
            Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Container(height: 1, color: p.divider),
                const SizedBox(height: 7),
                Row(
                  children: [
                    Expanded(
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            LucideIcons.gitBranch,
                            size: 11.5,
                            color: p.textMuted,
                          ),
                          const SizedBox(width: 4),
                          Flexible(
                            child: Text(
                              branchLabel,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: AetherTypography.metadata(
                                p,
                                size: 11.5,
                                color: p.textMuted,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 6),
                    if (project.addedLines > 0)
                      Text(
                        '+${project.addedLines}',
                        style: AetherTypography.code(
                          p,
                          size: 11,
                          color: p.diffAddText,
                        ).copyWith(height: 1.2),
                      )
                    else
                      Text(
                        '${project.totalCount} ${project.totalCount == 1 ? 'chat' : 'chats'}',
                        style: AetherTypography.metadata(
                          p,
                          size: 11.5,
                          color: p.textSubtle,
                        ),
                      ),
                  ],
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
