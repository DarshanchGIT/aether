import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../models/models.dart';
import '../services/fleet_controller.dart';
import '../theme/aether_theme.dart';
import '../widgets/agent_brand_icon.dart';
import '../widgets/liquid_glass_surface.dart';

/// Per-session Changed Files & Git Diff viewer matching DESIGN.md.
class ChangesScreen extends StatefulWidget {
  const ChangesScreen({
    required this.fleet,
    this.sessionRef,
    super.key,
  });

  final FleetController fleet;
  final HostSessionRef? sessionRef;

  @override
  State<ChangesScreen> createState() => _ChangesScreenState();
}

class _ChangesScreenState extends State<ChangesScreen> {
  SessionDiffResponse? _diff;
  bool _loading = false;
  String? _error;
  int _selectedFileIndex = 0;
  String? _loadedKey;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _maybeLoad();
  }

  @override
  void didUpdateWidget(covariant ChangesScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    _maybeLoad();
  }

  void _maybeLoad({bool force = false}) {
    final ref = widget.sessionRef;
    if (ref == null) {
      _diff = null;
      _loadedKey = null;
      return;
    }
    final key =
        '${ref.host.machineId}:${ref.session.id}:${widget.fleet.previewSampleMode}';
    if (!force && _loadedKey == key) return;
    _loadedKey = key;
    _fetch(ref);
  }

  Future<void> _fetch(HostSessionRef ref) async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final res = await widget.fleet.loadDiff(
        ref.host.machineId,
        ref.session.id,
      );
      if (!mounted) return;
      setState(() {
        _diff = res;
        _selectedFileIndex = 0;
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e.toString().replaceFirst('Exception: ', '');
        _loading = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = context.aether;
    final ref = widget.sessionRef;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 14, 20, 10),
          child: Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Changes',
                      style: AetherTypography.screenTitle(p, size: 28),
                    ),
                    if (ref != null) ...[
                      const SizedBox(height: 3),
                      Row(
                        children: [
                          AgentBrandIcon(agent: ref.session.agent, size: 13),
                          const SizedBox(width: 6),
                          Flexible(
                            child: Text(
                              '${ref.session.title} · ${ref.host.hostname}',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: AetherTypography.metadata(p),
                            ),
                          ),
                        ],
                      ),
                    ],
                  ],
                ),
              ),
              if (ref != null)
                QuietGlassPill(
                  onTap: () => _maybeLoad(force: true),
                  padding: const EdgeInsets.all(9),
                  child: Icon(
                    LucideIcons.refreshCw,
                    size: 16,
                    color: p.secondaryPillText,
                  ),
                ),
            ],
          ),
        ),
        if (ref == null)
          Expanded(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 110),
              child: Center(
                child: LiquidGlassSurface(
                  borderRadius: 24,
                  padding: const EdgeInsets.all(22),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        LucideIcons.fileDiff,
                        size: 28,
                        color: p.textMuted,
                      ),
                      const SizedBox(height: 12),
                      Text(
                        'No session selected',
                        style: AetherTypography.cardHeading(p),
                      ),
                      const SizedBox(height: 6),
                      Text(
                        'Select a session from the fleet list to inspect its working tree diff.',
                        textAlign: TextAlign.center,
                        style: AetherTypography.metadata(p),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          )
        else if (_loading)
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
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 110),
              child: Center(
                child: LiquidGlassSurface(
                  borderRadius: 24,
                  padding: const EdgeInsets.all(20),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        LucideIcons.circleAlert,
                        size: 24,
                        color: p.statusError,
                      ),
                      const SizedBox(height: 10),
                      Text(
                        'Could not load diff',
                        style: AetherTypography.cardHeading(p),
                      ),
                      const SizedBox(height: 6),
                      Text(
                        _error!,
                        textAlign: TextAlign.center,
                        style: AetherTypography.metadata(p),
                      ),
                      const SizedBox(height: 14),
                      QuietGlassPill(
                        onTap: () => _maybeLoad(force: true),
                        child: Text(
                          'Retry',
                          style: AetherTypography.buttonLabel(
                            p,
                            color: p.secondaryPillText,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          )
        else if (_diff == null || _diff!.files.isEmpty)
          Expanded(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 110),
              child: Center(
                child: LiquidGlassSurface(
                  borderRadius: 24,
                  padding: const EdgeInsets.all(22),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        LucideIcons.checkCheck,
                        size: 26,
                        color: p.statusLive,
                      ),
                      const SizedBox(height: 10),
                      Text(
                        'Working tree clean',
                        style: AetherTypography.cardHeading(p),
                      ),
                      const SizedBox(height: 6),
                      Text(
                        'No uncommitted changes in ${ref.session.cwd}.',
                        textAlign: TextAlign.center,
                        style: AetherTypography.metadata(p),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          )
        else
          Expanded(child: _buildDiffContent(p, _diff!)),
      ],
    );
  }

  Widget _buildDiffContent(AetherPalette p, SessionDiffResponse diff) {
    final safeIdx = _selectedFileIndex.clamp(0, diff.files.length - 1);
    final activeFile = diff.files[safeIdx];

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 10),
          child: Row(
            children: [
              Icon(LucideIcons.gitBranch, size: 14, color: p.accent),
              const SizedBox(width: 6),
              Text(
                diff.branch,
                style: AetherTypography.code(p, size: 12, color: p.textPrimary),
              ),
              const SizedBox(width: 12),
              Text(
                '+${diff.totalAdded}',
                style: AetherTypography.code(
                  p,
                  size: 12,
                  color: p.diffAddText,
                ),
              ),
              const SizedBox(width: 6),
              Text(
                '−${diff.totalDeleted}',
                style: AetherTypography.code(
                  p,
                  size: 12,
                  color: p.diffDelText,
                ),
              ),
            ],
          ),
        ),
        SizedBox(
          height: 40,
          child: ListView.separated(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: 16),
            itemCount: diff.files.length,
            separatorBuilder: (_, _) => const SizedBox(width: 8),
            itemBuilder: (context, index) {
              final f = diff.files[index];
              final selected = index == safeIdx;
              return QuietGlassPill(
                selected: selected,
                onTap: () => setState(() => _selectedFileIndex = index),
                padding: const EdgeInsets.symmetric(
                  horizontal: 13,
                  vertical: 8,
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      f.fileName,
                      style: AetherTypography.metadata(
                        p,
                        size: 12.5,
                        weight: FontWeight.w500,
                        color: selected ? p.textPrimary : p.textMuted,
                      ),
                    ),
                    const SizedBox(width: 8),
                    Text(
                      '+${f.added}',
                      style: AetherTypography.code(
                        p,
                        size: 11.5,
                        color: p.diffAddText,
                      ),
                    ),
                    const SizedBox(width: 4),
                    Text(
                      '−${f.deleted}',
                      style: AetherTypography.code(
                        p,
                        size: 11.5,
                        color: p.diffDelText,
                      ),
                    ),
                  ],
                ),
              );
            },
          ),
        ),
        const SizedBox(height: 12),
        Expanded(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 108),
            child: LiquidGlassSurface(
              borderRadius: 24,
              padding: const EdgeInsets.all(14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          activeFile.path,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: AetherTypography.code(
                            p,
                            size: 12,
                            color: p.textMuted,
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Text(
                        activeFile.status.wireValue,
                        style: AetherTypography.metadata(
                          p,
                          size: 11.5,
                          color: p.textSubtle,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  Container(height: 1, color: p.divider),
                  const SizedBox(height: 8),
                  Expanded(
                    child: ListView.builder(
                      itemCount: activeFile.hunks.length,
                      itemBuilder: (context, hunkIdx) {
                        final hunk = activeFile.hunks[hunkIdx];
                        return Padding(
                          padding: const EdgeInsets.only(bottom: 12),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Padding(
                                padding: const EdgeInsets.symmetric(
                                  vertical: 4,
                                ),
                                child: Text(
                                  hunk.header,
                                  style: AetherTypography.code(
                                    p,
                                    size: 11.5,
                                    color: p.accent,
                                  ),
                                ),
                              ),
                              SingleChildScrollView(
                                scrollDirection: Axis.horizontal,
                                child: IntrinsicWidth(
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.stretch,
                                    children: [
                                      for (final line in hunk.lines)
                                        _DiffLineRow(line: line),
                                    ],
                                  ),
                                ),
                              ),
                            ],
                          ),
                        );
                      },
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ],
    );
  }
}

class _DiffLineRow extends StatelessWidget {
  const _DiffLineRow({required this.line});

  final DiffLine line;

  @override
  Widget build(BuildContext context) {
    final p = context.aether;
    final bg = switch (line.kind) {
      DiffLineKind.add => p.diffAddBg,
      DiffLineKind.del => p.diffDelBg,
      DiffLineKind.ctx => Colors.transparent,
    };
    final textColor = switch (line.kind) {
      DiffLineKind.add => p.diffAddText,
      DiffLineKind.del => p.diffDelText,
      DiffLineKind.ctx => p.codeText,
    };

    return Container(
      color: bg,
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1.5),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 34,
            child: Text(
              line.lineNumber,
              style: AetherTypography.code(
                p,
                size: 11.5,
                color: p.textSubtle,
              ),
            ),
          ),
          const SizedBox(width: 8),
          Text(
            line.text,
            style: AetherTypography.code(
              p,
              size: 12,
              color: textColor,
            ),
          ),
        ],
      ),
    );
  }
}
