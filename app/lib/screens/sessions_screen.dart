import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../models/models.dart';
import '../services/fleet_controller.dart';
import '../theme/aether_theme.dart';
import '../widgets/agent_brand_icon.dart';
import '../widgets/fleet_widgets.dart';
import '../widgets/liquid_glass_surface.dart';

/// Paginated, filterable fleet sessions screen (`Sessions` tab):
/// - `Sessions` header + tabular `Showing N of M` count
/// - Horizontally scrollable Agent Filter Pill Bar (`All`, `Claude`, `Gemini`, `Codex`, `Shell`)
/// - Optional Project Filter Chip (`Folder: <name>` + `×` clear + `+ New here`)
/// - 10-per-page on-demand pagination with scroll-near-bottom auto-load + footer CTA
class SessionsScreen extends StatefulWidget {
  const SessionsScreen({
    required this.fleet,
    required this.onOpenSession,
    required this.onOpenPairScreen,
    this.initialAgentFilter,
    this.initialProjectCwd,
    this.initialProjectName,
    this.onFilterChanged,
    this.onNewSessionInProject,
    super.key,
  });

  final FleetController fleet;
  final ValueChanged<HostSessionRef> onOpenSession;
  final VoidCallback onOpenPairScreen;
  final AgentKind? initialAgentFilter;
  final String? initialProjectCwd;
  final String? initialProjectName;
  final void Function(AgentKind? agent, String? cwd, String? projectName)?
  onFilterChanged;
  final void Function({String? initialCwd, String? initialMachineId})?
  onNewSessionInProject;

  @override
  State<SessionsScreen> createState() => _SessionsScreenState();
}

class _SessionsScreenState extends State<SessionsScreen> {
  static const int _pageSize = 10;

  late final ScrollController _scrollController;
  AgentKind? _agentFilter;
  String? _projectCwd;
  String? _projectName;
  int _visibleCount = _pageSize;

  @override
  void initState() {
    super.initState();
    _agentFilter = widget.initialAgentFilter;
    _projectCwd = widget.initialProjectCwd;
    _projectName = widget.initialProjectName;
    _scrollController = ScrollController()..addListener(_onScroll);
  }

  @override
  void didUpdateWidget(covariant SessionsScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.initialAgentFilter != widget.initialAgentFilter ||
        oldWidget.initialProjectCwd != widget.initialProjectCwd ||
        oldWidget.initialProjectName != widget.initialProjectName) {
      setState(() {
        _agentFilter = widget.initialAgentFilter;
        _projectCwd = widget.initialProjectCwd;
        _projectName = widget.initialProjectName;
        _visibleCount = _pageSize;
      });
    }
  }

  @override
  void dispose() {
    _scrollController
      ..removeListener(_onScroll)
      ..dispose();
    super.dispose();
  }

  void _onScroll() {
    if (!_scrollController.hasClients) return;
    final pos = _scrollController.position;
    if (pos.maxScrollExtent - pos.pixels <= 180) {
      _loadNextPage();
    }
  }

  void _setAgentFilter(AgentKind? agent) {
    setState(() {
      _agentFilter = agent;
      _visibleCount = _pageSize;
    });
    widget.onFilterChanged?.call(_agentFilter, _projectCwd, _projectName);
  }

  void _clearProjectFilter() {
    setState(() {
      _projectCwd = null;
      _projectName = null;
      _visibleCount = _pageSize;
    });
    widget.onFilterChanged?.call(_agentFilter, _projectCwd, _projectName);
  }

  List<HostSessionRef> _filteredSessions() {
    return widget.fleet.allSessions
        .where((item) {
          if (_agentFilter != null && item.session.agent != _agentFilter) {
            return false;
          }
          if (_projectCwd != null && item.session.cwd.trim() != _projectCwd) {
            return false;
          }
          return true;
        })
        .toList(growable: false);
  }

  void _loadNextPage() {
    final filtered = _filteredSessions();
    final hasLocalMore = _visibleCount < filtered.length;
    final hasRemoteMore = widget.fleet.hasMoreRemoteSessions;
    if (!hasLocalMore && !hasRemoteMore) return;

    if (hasLocalMore) {
      setState(() => _visibleCount += _pageSize);
    }
    if (hasRemoteMore && !widget.fleet.isLoadingMoreSessions) {
      widget.fleet.loadMoreSessions(agent: _agentFilter, cwd: _projectCwd);
    }
  }

  String _resolvedProjectLabel(List<HostSessionRef> filtered) {
    if (_projectName != null && _projectName!.isNotEmpty) {
      return _projectName!;
    }
    final cwd = _projectCwd ?? '';
    final segments = cwd.split('/').where((s) => s.isNotEmpty).toList();
    return segments.isEmpty ? cwd : segments.last;
  }

  String? _resolveProjectMachineId(List<HostSessionRef> filtered) {
    if (filtered.isNotEmpty) return filtered.first.host.machineId;
    final cwd = _projectCwd?.trim();
    if (cwd != null && cwd.isNotEmpty) {
      for (final proj in widget.fleet.recentProjects) {
        if (proj.cwd == cwd) return proj.host.machineId;
      }
      for (final pin in widget.fleet.pinnedProjects) {
        if (pin.cwd == cwd) return pin.machineId;
      }
    }
    return widget.fleet.activeSession?.host.machineId ??
        (widget.fleet.hosts.isNotEmpty
            ? widget.fleet.hosts.first.machineId
            : null);
  }

  @override
  Widget build(BuildContext context) {
    final p = context.aether;
    final fleet = widget.fleet;
    final hosts = fleet.hosts;
    final hasAnyRealOrSample = hosts.isNotEmpty;
    final filtered = _filteredSessions();
    final visible = filtered.take(_visibleCount).toList(growable: false);

    final isUnfiltered = _agentFilter == null && _projectCwd == null;
    final totalCount = isUnfiltered
        ? math.max(filtered.length, fleet.totalSessionCount)
        : filtered.length;
    final remaining = math.max(0, totalCount - visible.length);
    final hasMore =
        visible.length < filtered.length || fleet.hasMoreRemoteSessions;

    return RefreshIndicator(
      color: p.accent,
      backgroundColor: p.glassStart,
      onRefresh: fleet.refreshAll,
      child: CustomScrollView(
        controller: _scrollController,
        physics: const AlwaysScrollableScrollPhysics(),
        slivers: [
          // Header: Sessions + Showing N of M
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(20, 14, 20, 12),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.baseline,
                textBaseline: TextBaseline.alphabetic,
                children: [
                  Expanded(
                    child: Text(
                      'Sessions',
                      style: AetherTypography.screenTitle(p, size: 28),
                    ),
                  ),
                  if (hasAnyRealOrSample)
                    Text(
                      'Showing ${visible.length} of $totalCount',
                      style: AetherTypography.metadata(
                        p,
                        size: 12.5,
                        weight: FontWeight.w500,
                        color: p.textMuted,
                      ).copyWith(
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                ],
              ),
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
            // Agent Filter Pill Bar
            SliverToBoxAdapter(
              child: SizedBox(
                height: 38,
                child: ListView(
                  scrollDirection: Axis.horizontal,
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  children: [
                    _AgentFilterPill(
                      label: 'All',
                      selected: _agentFilter == null,
                      onTap: () => _setAgentFilter(null),
                    ),
                    for (final agent in AgentKind.values) ...[
                      const SizedBox(width: 8),
                      _AgentFilterPill(
                        label: agent.displayName,
                        agent: agent,
                        selected: _agentFilter == agent,
                        onTap: () => _setAgentFilter(agent),
                      ),
                    ],
                  ],
                ),
              ),
            ),

            // Optional Project Filter Chip + Pin / Unpin + '+ New here'
            if (_projectCwd != null && _projectCwd!.isNotEmpty)
              SliverToBoxAdapter(
                child: Builder(
                  builder: (context) {
                    final projectMachineId = _resolveProjectMachineId(filtered);
                    final projectLabel = _resolvedProjectLabel(filtered);
                    final isPinned =
                        projectMachineId != null &&
                        fleet.isProjectPinned(projectMachineId, _projectCwd!);
                    return Padding(
                      padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
                      child: Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          ConstrainedBox(
                            constraints: const BoxConstraints(maxWidth: 210),
                            child: QuietGlassPill(
                              onTap: _clearProjectFilter,
                              padding: const EdgeInsets.symmetric(
                                horizontal: 12,
                                vertical: 7,
                              ),
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Icon(
                                    LucideIcons.folder,
                                    size: 13.5,
                                    color: p.textMuted,
                                  ),
                                  const SizedBox(width: 6),
                                  Flexible(
                                    child: Text(
                                      'Folder: $projectLabel',
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: AetherTypography.metadata(
                                        p,
                                        size: 12,
                                        weight: FontWeight.w500,
                                        color: p.textPrimary,
                                      ),
                                    ),
                                  ),
                                  const SizedBox(width: 6),
                                  Icon(
                                    LucideIcons.x,
                                    size: 13,
                                    color: p.textMuted,
                                  ),
                                ],
                              ),
                            ),
                          ),
                          if (projectMachineId != null)
                            QuietGlassPill(
                              selected: isPinned,
                              onTap: () {
                                HapticFeedback.selectionClick();
                                fleet.togglePinProject(
                                  machineId: projectMachineId,
                                  cwd: _projectCwd!,
                                  projectName: projectLabel,
                                );
                              },
                              padding: const EdgeInsets.symmetric(
                                horizontal: 11,
                                vertical: 7,
                              ),
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Icon(
                                    isPinned
                                        ? LucideIcons.pinOff
                                        : LucideIcons.pin,
                                    size: 13,
                                    color: isPinned ? p.accent : p.textMuted,
                                  ),
                                  const SizedBox(width: 5),
                                  Text(
                                    isPinned ? 'Unpin' : 'Pin',
                                    style: AetherTypography.metadata(
                                      p,
                                      size: 12,
                                      weight: FontWeight.w500,
                                      color: isPinned
                                          ? p.accent
                                          : p.textPrimary,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          if (widget.onNewSessionInProject != null)
                            QuietGlassPill(
                              onTap: () {
                                widget.onNewSessionInProject!(
                                  initialCwd: _projectCwd,
                                  initialMachineId: projectMachineId,
                                );
                              },
                              padding: const EdgeInsets.symmetric(
                                horizontal: 12,
                                vertical: 7,
                              ),
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Icon(
                                    LucideIcons.plus,
                                    size: 13,
                                    color: p.accent,
                                  ),
                                  const SizedBox(width: 4),
                                  Text(
                                    'New here',
                                    style: AetherTypography.metadata(
                                      p,
                                      size: 12,
                                      weight: FontWeight.w500,
                                      color: p.accent,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                        ],
                      ),
                    );
                  },
                ),
              ),

            const SliverToBoxAdapter(child: SizedBox(height: 10)),

            // Session rows or empty filter state
            if (visible.isEmpty)
              SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(16, 20, 16, 120),
                  child: LiquidGlassSurface(
                    borderRadius: 24,
                    padding: const EdgeInsets.all(22),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          _agentFilter != null || _projectCwd != null
                              ? 'No sessions match this filter'
                              : 'No active sessions',
                          style: AetherTypography.cardHeading(p),
                        ),
                        const SizedBox(height: 6),
                        Text(
                          _agentFilter != null || _projectCwd != null
                              ? 'Clear a filter or start a new session with the + button below.'
                              : 'Start a Claude, Gemini, Codex, or shell session using the + button below.',
                          style: AetherTypography.metadata(p, size: 13),
                        ),
                      ],
                    ),
                  ),
                ),
              )
            else ...[
              SliverPadding(
                padding: const EdgeInsets.symmetric(horizontal: 12),
                sliver: SliverList.separated(
                  itemCount: visible.length,
                  separatorBuilder: (_, _) => Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 8),
                    child: Container(height: 1, color: p.divider),
                  ),
                  itemBuilder: (context, index) {
                    final item = visible[index];
                    return SessionRow(
                      item: item,
                      onTap: () => widget.onOpenSession(item),
                    );
                  },
                ),
              ),

              // Pagination footer
              SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(16, 16, 16, 118),
                  child: Center(
                    child: fleet.isLoadingMoreSessions
                        ? SizedBox(
                            width: 20,
                            height: 20,
                            child: CircularProgressIndicator(
                              strokeWidth: 2,
                              color: p.accent,
                            ),
                          )
                        : hasMore
                        ? QuietGlassPill(
                            onTap: _loadNextPage,
                            padding: const EdgeInsets.symmetric(
                              horizontal: 18,
                              vertical: 10,
                            ),
                            child: Text(
                              remaining > 0
                                  ? 'Load 10 more ($remaining remaining)'
                                  : 'Load 10 more',
                              style: AetherTypography.metadata(
                                p,
                                size: 12.5,
                                weight: FontWeight.w500,
                                color: p.secondaryPillText,
                              ).copyWith(
                                fontFeatures: const [
                                  FontFeature.tabularFigures(),
                                ],
                              ),
                            ),
                          )
                        : Text(
                            'All ${filtered.length} ${filtered.length == 1 ? 'session' : 'sessions'} loaded',
                            style: AetherTypography.metadata(
                              p,
                              size: 12,
                              color: p.textSubtle,
                            ).copyWith(
                              fontFeatures: const [
                                FontFeature.tabularFigures(),
                              ],
                            ),
                          ),
                  ),
                ),
              ),
            ],
          ],
        ],
      ),
    );
  }
}

class _AgentFilterPill extends StatelessWidget {
  const _AgentFilterPill({
    required this.label,
    required this.selected,
    required this.onTap,
    this.agent,
  });

  final String label;
  final AgentKind? agent;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final p = context.aether;
    return QuietGlassPill(
      selected: selected,
      onTap: onTap,
      padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 8),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (agent != null) ...[
            AgentBrandIcon(
              agent: agent!,
              size: 14,
              fallbackColor: selected ? p.textPrimary : p.textMuted,
            ),
            const SizedBox(width: 6),
          ],
          Text(
            label,
            style: AetherTypography.metadata(
              p,
              size: 12.5,
              weight: FontWeight.w500,
              color: selected ? p.textPrimary : p.textMuted,
            ),
          ),
        ],
      ),
    );
  }
}
