import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../models/models.dart';
import '../services/fleet_controller.dart';
import '../services/voice_service.dart';
import '../theme/aether_theme.dart';
import '../widgets/aether_splash_overlay.dart';
import '../widgets/floating_dock.dart';
import '../widgets/liquid_glass_surface.dart';
import '../widgets/specular_pill_button.dart';
import 'changes_screen.dart';
import 'home_screen.dart';
import 'new_session_sheet.dart';
import 'pair_host_screen.dart';
import 'session_chat_screen.dart';
import 'sessions_screen.dart';

/// Root navigation shell hosting the atmospheric canvas, active tab, and [FloatingDock].
class HomeShell extends StatefulWidget {
  const HomeShell({
    required this.fleet,
    required this.voice,
    this.showSplash = false,
    super.key,
  });

  final FleetController fleet;
  final VoiceService voice;
  final bool showSplash;

  @override
  State<HomeShell> createState() => _HomeShellState();
}

@immutable
class _ShellNavState {
  const _ShellNavState({
    required this.tab,
    this.agentFilter,
    this.projectCwd,
    this.projectName,
  });

  final AetherTab tab;
  final AgentKind? agentFilter;
  final String? projectCwd;
  final String? projectName;

  @override
  bool operator ==(Object other) =>
      other is _ShellNavState &&
      other.tab == tab &&
      other.agentFilter == agentFilter &&
      other.projectCwd == projectCwd &&
      other.projectName == projectName;

  @override
  int get hashCode => Object.hash(tab, agentFilter, projectCwd, projectName);
}

class _HomeShellState extends State<HomeShell> {
  static const int _maxBackStackDepth = 20;

  AetherTab _activeTab = AetherTab.home;
  AgentKind? _sessionsAgentFilter;
  String? _sessionsProjectCwd;
  String? _sessionsProjectName;
  final List<_ShellNavState> _backStack = [];

  _ShellNavState get _currentNavState => _ShellNavState(
    tab: _activeTab,
    agentFilter: _sessionsAgentFilter,
    projectCwd: _sessionsProjectCwd,
    projectName: _sessionsProjectName,
  );

  void _pushHistory() {
    final current = _currentNavState;
    if (_backStack.isNotEmpty && _backStack.last == current) {
      return;
    }
    _backStack.add(current);
    if (_backStack.length > _maxBackStackDepth) {
      _backStack.removeAt(0);
    }
  }

  void _handleBack() {
    setState(() {
      if (_backStack.isNotEmpty) {
        final previous = _backStack.removeLast();
        _activeTab = previous.tab;
        _sessionsAgentFilter = previous.agentFilter;
        _sessionsProjectCwd = previous.projectCwd;
        _sessionsProjectName = previous.projectName;
      } else if (_activeTab != AetherTab.home) {
        _activeTab = AetherTab.home;
      }
    });
  }

  void _openSession(HostSessionRef ref) {
    widget.fleet.selectSession(ref.host.machineId, ref.session.id);
    setState(() {
      _pushHistory();
      _activeTab = AetherTab.chat;
    });
  }

  void _openSessions({
    AgentKind? agent,
    String? projectCwd,
    String? projectName,
  }) {
    setState(() {
      _pushHistory();
      _sessionsAgentFilter = agent;
      _sessionsProjectCwd = projectCwd;
      _sessionsProjectName = projectName;
      _activeTab = AetherTab.sessions;
    });
  }

  void _selectDockTab(AetherTab tab) {
    if (tab == _activeTab) return;
    setState(() {
      if (tab == AetherTab.home) {
        _backStack.clear();
      } else {
        _pushHistory();
      }
      _activeTab = tab;
    });
  }

  Future<void> _openPairScreen() async {
    await Navigator.of(context).push<PairedHost>(
      MaterialPageRoute(
        builder: (_) => PairHostScreen(fleet: widget.fleet),
      ),
    );
  }

  Future<void> _openNewSessionSheet({
    String? initialCwd,
    String? initialMachineId,
  }) async {
    if (widget.fleet.hosts.isEmpty) {
      await _openPairScreen();
      return;
    }
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => NewSessionSheet(
        fleet: widget.fleet,
        voice: widget.voice,
        initialCwd: initialCwd,
        initialMachineId: initialMachineId,
        onCreated: _openSession,
      ),
    );
  }

  Future<void> _handleFloatingNewSession() async {
    if (widget.fleet.hosts.isEmpty) {
      await _openPairScreen();
      return;
    }

    if (_activeTab == AetherTab.sessions &&
        _sessionsProjectCwd != null &&
        _sessionsProjectCwd!.trim().isNotEmpty) {
      final cwd = _sessionsProjectCwd!.trim();
      final name = (_sessionsProjectName != null &&
              _sessionsProjectName!.trim().isNotEmpty)
          ? _sessionsProjectName!.trim()
          : _extractProjectName(cwd);
      await _showContextNewSessionPrompt(
        cwd: cwd,
        projectName: name,
        machineId: _resolveMachineIdForCwd(cwd),
      );
      return;
    }

    final activeSession = widget.fleet.activeSession;
    if (_activeTab == AetherTab.changes &&
        activeSession != null &&
        activeSession.session.cwd.trim().isNotEmpty) {
      final cwd = activeSession.session.cwd.trim();
      await _showContextNewSessionPrompt(
        cwd: cwd,
        projectName: _extractProjectName(cwd),
        machineId: activeSession.host.machineId,
      );
      return;
    }

    await _openNewSessionSheet();
  }

  Future<void> _showContextNewSessionPrompt({
    required String cwd,
    required String projectName,
    String? machineId,
  }) async {
    final shortCwd = _shortenHomePath(cwd);
    await showModalBottomSheet<void>(
      context: context,
      backgroundColor: Colors.transparent,
      builder: (sheetContext) {
        final p = sheetContext.aether;
        return LiquidGlassSurface(
          borderRadius: 26,
          padding: EdgeInsets.fromLTRB(
            20,
            14,
            20,
            MediaQuery.paddingOf(sheetContext).bottom + 20,
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Center(
                child: Container(
                  width: 38,
                  height: 4,
                  decoration: BoxDecoration(
                    color: p.divider,
                    borderRadius: BorderRadius.circular(9999),
                  ),
                ),
              ),
              const SizedBox(height: 16),
              Row(
                children: [
                  Icon(LucideIcons.folder, size: 14, color: p.textMuted),
                  const SizedBox(width: 7),
                  Expanded(
                    child: Text(
                      shortCwd,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: AetherTypography.code(
                        p,
                        size: 12,
                        color: p.textMuted,
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 14),
              SpecularPillButton(
                label: 'New in $projectName',
                icon: LucideIcons.folder,
                expanded: true,
                onPressed: () {
                  Navigator.of(sheetContext).pop();
                  _openNewSessionSheet(
                    initialCwd: cwd,
                    initialMachineId: machineId,
                  );
                },
              ),
              const SizedBox(height: 10),
              QuietGlassPill(
                onTap: () {
                  Navigator.of(sheetContext).pop();
                  _openNewSessionSheet();
                },
                padding: const EdgeInsets.symmetric(
                  horizontal: 18,
                  vertical: 13,
                ),
                child: SizedBox(
                  width: double.infinity,
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Icon(
                        LucideIcons.folderSearch,
                        size: 16,
                        color: p.secondaryPillText,
                      ),
                      const SizedBox(width: 8),
                      Text(
                        'Choose another folder…',
                        style: AetherTypography.buttonLabel(
                          p,
                          color: p.secondaryPillText,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  String? _resolveMachineIdForCwd(String cwd) {
    for (final item in widget.fleet.allSessions) {
      if (item.session.cwd.trim() == cwd) {
        return item.host.machineId;
      }
    }
    for (final pin in widget.fleet.pinnedProjects) {
      if (pin.cwd == cwd) return pin.machineId;
    }
    return widget.fleet.activeSession?.host.machineId ??
        (widget.fleet.hosts.isNotEmpty
            ? widget.fleet.hosts.first.machineId
            : null);
  }

  static String _extractProjectName(String cwd) {
    final segments = cwd.split('/').where((s) => s.isNotEmpty).toList();
    return segments.isEmpty ? cwd : segments.last;
  }

  static String _shortenHomePath(String cwd) {
    if (!cwd.startsWith('/home/')) return cwd;
    final parts = cwd.split('/');
    if (parts.length == 3) return '~';
    if (parts.length > 3) return '~/${parts.sublist(3).join('/')}';
    return cwd;
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: widget.fleet,
      builder: (context, _) {
        final activeSession = widget.fleet.activeSession;
        final pendingCount = widget.fleet.pendingApprovals.length;
        final showDock = _activeTab != AetherTab.chat;
        final disableAnimations = MediaQuery.disableAnimationsOf(context);

        final canPopApp = _activeTab == AetherTab.home && _backStack.isEmpty;

        return PopScope(
          canPop: canPopApp,
          onPopInvokedWithResult: (didPop, _) {
            if (didPop) return;
            _handleBack();
          },
          child: Scaffold(
          resizeToAvoidBottomInset: _activeTab == AetherTab.chat,
          body: Stack(
            children: [
              Positioned.fill(
                child: AetherCanvasBackground(
                  child: SafeArea(
                    bottom: false,
                    child: Stack(
                      children: [
                        Positioned.fill(
                          child: AnimatedSwitcher(
                            duration: disableAnimations
                                ? Duration.zero
                                : const Duration(milliseconds: 210),
                            switchInCurve: Curves.easeOutCubic,
                            switchOutCurve: Curves.easeInCubic,
                            transitionBuilder: (child, animation) {
                              if (disableAnimations) return child;
                              final slide = Tween<Offset>(
                                begin: const Offset(0, 0.015),
                                end: Offset.zero,
                              ).animate(animation);
                              return FadeTransition(
                                opacity: animation,
                                child: SlideTransition(
                                  position: slide,
                                  child: child,
                                ),
                              );
                            },
                            child: KeyedSubtree(
                              key: ValueKey(_activeTab),
                              child: switch (_activeTab) {
                                AetherTab.home => HomeScreen(
                                  fleet: widget.fleet,
                                  onOpenSession: _openSession,
                                  onOpenSessions: _openSessions,
                                  onOpenPairScreen: _openPairScreen,
                                  onNewSessionInProject: ({
                                    initialCwd,
                                    initialMachineId,
                                  }) => _openNewSessionSheet(
                                    initialCwd: initialCwd,
                                    initialMachineId: initialMachineId,
                                  ),
                                ),
                                AetherTab.sessions => SessionsScreen(
                                  fleet: widget.fleet,
                                  initialAgentFilter: _sessionsAgentFilter,
                                  initialProjectCwd: _sessionsProjectCwd,
                                  initialProjectName: _sessionsProjectName,
                                  onFilterChanged: (agent, cwd, name) {
                                    setState(() {
                                      _sessionsAgentFilter = agent;
                                      _sessionsProjectCwd = cwd;
                                      _sessionsProjectName = name;
                                    });
                                  },
                                  onNewSessionInProject: ({
                                    initialCwd,
                                    initialMachineId,
                                  }) => _openNewSessionSheet(
                                    initialCwd: initialCwd,
                                    initialMachineId: initialMachineId,
                                  ),
                                  onOpenSession: _openSession,
                                  onOpenPairScreen: _openPairScreen,
                                ),
                                AetherTab.changes => ChangesScreen(
                                  fleet: widget.fleet,
                                  sessionRef: activeSession,
                                ),
                                AetherTab.chat => SessionChatScreen(
                                  fleet: widget.fleet,
                                  voice: widget.voice,
                                  sessionRef: activeSession,
                                  onBackToSessions: _handleBack,
                                  onOpenChanges: () => setState(() {
                                    _pushHistory();
                                    _activeTab = AetherTab.changes;
                                  }),
                                ),
                              },
                            ),
                          ),
                        ),
                        if (showDock)
                          FloatingDock(
                            activeTab: _activeTab,
                            pendingApprovalsCount: pendingCount,
                            onSelectTab: _selectDockTab,
                            onNewSession: _handleFloatingNewSession,
                          ),
                      ],
                    ),
                  ),
                ),
              ),
              if (widget.showSplash)
                const Positioned.fill(child: AetherSplashOverlay()),
            ],
          ),
        ),
        );
      },
    );
  }
}
