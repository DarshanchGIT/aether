import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../models/models.dart';
import '../services/fleet_controller.dart';
import '../services/voice_service.dart';
import '../theme/aether_theme.dart';
import '../widgets/agent_brand_icon.dart';
import '../widgets/liquid_glass_surface.dart';
import '../widgets/specular_pill_button.dart';

/// Modal sheet for launching a new coding agent or shell session on any paired laptop.
class NewSessionSheet extends StatefulWidget {
  const NewSessionSheet({
    required this.fleet,
    required this.voice,
    required this.onCreated,
    this.initialCwd,
    this.initialMachineId,
    super.key,
  });

  final FleetController fleet;
  final VoiceService voice;
  final ValueChanged<HostSessionRef> onCreated;
  final String? initialCwd;
  final String? initialMachineId;

  @override
  State<NewSessionSheet> createState() => _NewSessionSheetState();
}

class _NewSessionSheetState extends State<NewSessionSheet> {
  late String _selectedHostId;
  AgentKind _selectedAgent = AgentKind.claude;
  late AccessMode _accessMode;
  String _cwd = '~';
  final _promptController = TextEditingController();
  bool _submitting = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _accessMode = widget.fleet.defaultAccessMode;
    final hosts = widget.fleet.hosts;
    final hasInitialHost =
        widget.initialMachineId != null &&
        hosts.any((h) => h.machineId == widget.initialMachineId);
    _selectedHostId = hasInitialHost
        ? widget.initialMachineId!
        : (hosts.isNotEmpty ? hosts.first.machineId : '');
    if (widget.initialCwd != null && widget.initialCwd!.trim().isNotEmpty) {
      _cwd = widget.initialCwd!.trim();
    } else {
      _resolveDefaultCwd();
    }
  }

  Future<void> _resolveDefaultCwd() async {
    if (_selectedHostId.isEmpty) return;
    try {
      final listing = await widget.fleet.listDirectories(_selectedHostId);
      if (mounted) {
        setState(() => _cwd = listing.current);
      }
    } catch (_) {}
  }

  @override
  void dispose() {
    _promptController.dispose();
    super.dispose();
  }

  Future<void> _openDirectoryBrowser() async {
    if (_selectedHostId.isEmpty) return;
    final picked = await showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (context) => _DirectoryBrowserSheet(
        fleet: widget.fleet,
        machineId: _selectedHostId,
        initialPath: _cwd,
      ),
    );
    if (picked != null && mounted) {
      setState(() => _cwd = picked);
    }
  }

  Future<void> _toggleDictate() async {
    if (widget.voice.isListening) {
      await widget.voice.stopListening();
      return;
    }
    final base = _promptController.text.trim();
    await widget.voice.startListening(
      onTranscriptChanged: (partial) {
        if (!mounted) return;
        _promptController.text = base.isEmpty ? partial : '$base $partial';
      },
    );
  }

  Future<void> _submit() async {
    if (_submitting || _selectedHostId.isEmpty) return;
    setState(() {
      _submitting = true;
      _error = null;
    });

    try {
      final text = _promptController.text.trim();
      await widget.fleet.setDefaultAccessMode(_accessMode);
      final session = await widget.fleet.createSession(
        machineId: _selectedHostId,
        agent: _selectedAgent,
        cwd: _cwd,
        prompt: _selectedAgent == AgentKind.pty ? null : text,
        command: _selectedAgent == AgentKind.pty && text.isNotEmpty
            ? text
            : null,
        accessMode: _accessMode,
      );
      if (!mounted) return;
      final host = widget.fleet.hosts.firstWhere(
        (h) => h.machineId == _selectedHostId,
      );
      final ref = HostSessionRef(
        host: host,
        session: session,
        route: widget.fleet.routeForHost(host.machineId),
      );
      Navigator.of(context).pop();
      widget.onCreated(ref);
    } catch (e) {
      if (mounted) {
        setState(() {
          _submitting = false;
          _error = e.toString().replaceFirst('Exception: ', '');
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = context.aether;
    final hosts = widget.fleet.hosts;
    final bottomInset = MediaQuery.viewInsetsOf(context).bottom;

    return Padding(
      padding: EdgeInsets.only(bottom: bottomInset),
      child: LiquidGlassSurface(
        borderRadius: 26,
        padding: EdgeInsets.fromLTRB(
          20,
          14,
          20,
          MediaQuery.paddingOf(context).bottom + 20,
        ),
        child: SingleChildScrollView(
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
              Text(
                'New Session',
                style: AetherTypography.screenTitle(p, size: 24),
              ),
              const SizedBox(height: 16),

              if (hosts.isEmpty)
                Text(
                  'Pair a Linux laptop first to launch remote sessions.',
                  style: AetherTypography.bodyProse(p),
                )
              else ...[
                // Machine selector
                Text('Laptop', style: AetherTypography.metadata(p)),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    for (final h in hosts)
                      QuietGlassPill(
                        selected: h.machineId == _selectedHostId,
                        onTap: () {
                          setState(() => _selectedHostId = h.machineId);
                          _resolveDefaultCwd();
                        },
                        padding: const EdgeInsets.symmetric(
                          horizontal: 13,
                          vertical: 8,
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(
                              LucideIcons.laptop,
                              size: 14,
                              color: h.machineId == _selectedHostId
                                  ? p.textPrimary
                                  : p.textMuted,
                            ),
                            const SizedBox(width: 6),
                            Text(
                              h.hostname,
                              style: AetherTypography.metadata(
                                p,
                                size: 12.5,
                                weight: FontWeight.w500,
                                color: h.machineId == _selectedHostId
                                    ? p.textPrimary
                                    : p.textMuted,
                              ),
                            ),
                          ],
                        ),
                      ),
                  ],
                ),
                const SizedBox(height: 16),

                // Workspace directory browser row
                Text('Workspace', style: AetherTypography.metadata(p)),
                const SizedBox(height: 8),
                GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: _openDirectoryBrowser,
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 14,
                      vertical: 12,
                    ),
                    decoration: BoxDecoration(
                      color: p.codeContainer,
                      borderRadius: BorderRadius.circular(14),
                      border: Border.all(color: p.divider),
                    ),
                    child: Row(
                      children: [
                        Icon(
                          LucideIcons.folderGit2,
                          size: 16,
                          color: p.accent,
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Text(
                            _cwd,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: AetherTypography.code(p, size: 12.5),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Text(
                          'Browse',
                          style: AetherTypography.metadata(
                            p,
                            weight: FontWeight.w500,
                            color: p.accent,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 16),

                // Agent selector
                Text('Agent', style: AetherTypography.metadata(p)),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    for (final agent in AgentKind.values)
                      QuietGlassPill(
                        selected: agent == _selectedAgent,
                        onTap: () => setState(() => _selectedAgent = agent),
                        padding: const EdgeInsets.symmetric(
                          horizontal: 14,
                          vertical: 9,
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            AgentBrandIcon(
                              agent: agent,
                              size: 15,
                              fallbackColor: agent == _selectedAgent
                                  ? p.textPrimary
                                  : p.textMuted,
                            ),
                            const SizedBox(width: 6),
                            Text(
                              agent.displayName,
                              style: AetherTypography.buttonLabel(
                                p,
                                size: 13.5,
                                color: agent == _selectedAgent
                                    ? p.textPrimary
                                    : p.textMuted,
                              ),
                            ),
                          ],
                        ),
                      ),
                  ],
                ),
                if (_selectedAgent != AgentKind.pty) ...[
                  const SizedBox(height: 16),
                  Text('Access mode', style: AetherTypography.metadata(p)),
                  const SizedBox(height: 8),
                  Row(
                    children: [
                      for (var i = 0; i < AccessMode.values.length; i++) ...[
                        if (i > 0) const SizedBox(width: 8),
                        Expanded(
                          child: QuietGlassPill(
                            selected: AccessMode.values[i] == _accessMode,
                            onTap: () => setState(
                              () => _accessMode = AccessMode.values[i],
                            ),
                            padding: const EdgeInsets.symmetric(
                              horizontal: 8,
                              vertical: 9,
                            ),
                            child: Row(
                              mainAxisAlignment: MainAxisAlignment.center,
                              children: [
                                Icon(
                                  _iconForAccessMode(AccessMode.values[i]),
                                  size: 13.5,
                                  color: AccessMode.values[i] == _accessMode
                                      ? p.accent
                                      : p.textMuted,
                                ),
                                const SizedBox(width: 5),
                                Flexible(
                                  child: Text(
                                    AccessMode.values[i].displayName,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: AetherTypography.buttonLabel(
                                      p,
                                      size: 12.5,
                                      color: AccessMode.values[i] == _accessMode
                                          ? p.textPrimary
                                          : p.textMuted,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ],
                    ],
                  ),
                  const SizedBox(height: 8),
                  Text(
                    _accessMode.description,
                    style: AetherTypography.metadata(p, size: 12),
                  ),
                ],
                const SizedBox(height: 16),

                // Prompt / Command input
                Row(
                  children: [
                    Text(
                      _selectedAgent == AgentKind.pty
                          ? 'Initial command (optional)'
                          : 'Prompt',
                      style: AetherTypography.metadata(p),
                    ),
                    const Spacer(),
                    ListenableBuilder(
                      listenable: widget.voice,
                      builder: (context, _) {
                        final listening = widget.voice.isListening;
                        return GestureDetector(
                          onTap: _toggleDictate,
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(
                                listening
                                    ? LucideIcons.micOff
                                    : LucideIcons.mic,
                                size: 13.5,
                                color: p.accent,
                              ),
                              const SizedBox(width: 5),
                              Text(
                                listening ? 'Stop' : 'Dictate',
                                style: AetherTypography.metadata(
                                  p,
                                  weight: FontWeight.w500,
                                  color: p.accent,
                                ),
                              ),
                            ],
                          ),
                        );
                      },
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                Container(
                  decoration: BoxDecoration(
                    color: p.codeContainer,
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(color: p.divider),
                  ),
                  padding: const EdgeInsets.all(12),
                  child: TextField(
                    controller: _promptController,
                    maxLines: 4,
                    minLines: 3,
                    style: _selectedAgent == AgentKind.pty
                        ? AetherTypography.code(p)
                        : AetherTypography.bodyProse(p),
                    decoration: InputDecoration.collapsed(
                      hintText: _selectedAgent == AgentKind.pty
                          ? 'bash'
                          : 'Describe what the agent should work on…',
                      hintStyle: AetherTypography.bodyProse(
                        p,
                      ).copyWith(color: p.textSubtle),
                    ),
                  ),
                ),

                if (_error != null) ...[
                  const SizedBox(height: 10),
                  Text(
                    _error!,
                    style: AetherTypography.metadata(p, color: p.statusError),
                  ),
                ],
                const SizedBox(height: 18),
                SpecularPillButton(
                  label: 'Start ${_selectedAgent.displayName}',
                  icon: LucideIcons.play,
                  expanded: true,
                  loading: _submitting,
                  onPressed: _submitting ? null : _submit,
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
  static IconData _iconForAccessMode(AccessMode mode) => switch (mode) {
    AccessMode.autoEdit => LucideIcons.filePenLine,
    AccessMode.fullAuto => LucideIcons.zap,
    AccessMode.ask => LucideIcons.shieldAlert,
  };
}

class _DirectoryBrowserSheet extends StatefulWidget {
  const _DirectoryBrowserSheet({
    required this.fleet,
    required this.machineId,
    required this.initialPath,
  });

  final FleetController fleet;
  final String machineId;
  final String initialPath;

  @override
  State<_DirectoryBrowserSheet> createState() => _DirectoryBrowserSheetState();
}

class _DirectoryBrowserSheetState extends State<_DirectoryBrowserSheet> {
  DirectoryListing? _listing;
  bool _loading = true;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load(widget.initialPath);
  }

  Future<void> _load(String? path) async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final res = await widget.fleet.listDirectories(
        widget.machineId,
        path: path,
      );
      if (mounted) {
        setState(() {
          _listing = res;
          _loading = false;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _error = e.toString().replaceFirst('Exception: ', '');
          _loading = false;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = context.aether;
    final currentPath = _listing?.current ?? widget.initialPath;

    return FractionallySizedBox(
      heightFactor: 0.78,
      child: LiquidGlassSurface(
        borderRadius: 26,
        padding: EdgeInsets.fromLTRB(
          18,
          16,
          18,
          MediaQuery.paddingOf(context).bottom + 16,
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    'Select Workspace',
                    style: AetherTypography.cardHeading(p).copyWith(fontSize: 18),
                  ),
                ),
                QuietGlassPill(
                  onTap: () => Navigator.of(context).pop(),
                  padding: const EdgeInsets.all(8),
                  child: Icon(
                    LucideIcons.x,
                    size: 16,
                    color: p.secondaryPillText,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            Text(
              currentPath,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: AetherTypography.code(p, size: 12, color: p.textMuted),
            ),
            const SizedBox(height: 12),
            if (_loading)
              Expanded(
                child: Center(
                  child: CircularProgressIndicator(
                    strokeWidth: 2,
                    color: p.accent,
                  ),
                ),
              )
            else if (_error != null)
              Expanded(
                child: Center(
                  child: Text(
                    _error!,
                    style: AetherTypography.metadata(p, color: p.statusError),
                  ),
                ),
              )
            else
              Expanded(
                child: ListView(
                  children: [
                    if (_listing?.parent != null)
                      ListTile(
                        dense: true,
                        leading: Icon(
                          LucideIcons.cornerLeftUp,
                          size: 16,
                          color: p.textMuted,
                        ),
                        title: Text(
                          '..',
                          style: AetherTypography.code(p, size: 13),
                        ),
                        onTap: () => _load(_listing!.parent),
                      ),
                    for (final entry in _listing?.entries ?? <DirectoryEntry>[])
                      ListTile(
                        dense: true,
                        leading: Icon(
                          entry.isGitRepo
                              ? LucideIcons.folderGit2
                              : LucideIcons.folder,
                          size: 17,
                          color: entry.isGitRepo ? p.accent : p.textMuted,
                        ),
                        title: Text(
                          entry.name,
                          style: AetherTypography.bodyProse(
                            p,
                          ).copyWith(fontSize: 14.5),
                        ),
                        trailing: entry.isGitRepo
                            ? Text(
                                'git',
                                style: AetherTypography.code(
                                  p,
                                  size: 11,
                                  color: p.accent,
                                ),
                              )
                            : null,
                        onTap: () => _load(entry.path),
                      ),
                  ],
                ),
              ),
            const SizedBox(height: 12),
            SpecularPillButton(
              label: 'Use This Folder',
              icon: LucideIcons.check,
              expanded: true,
              onPressed: () => Navigator.of(context).pop(currentPath),
            ),
          ],
        ),
      ),
    );
  }
}
