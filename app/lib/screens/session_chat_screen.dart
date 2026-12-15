import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../models/models.dart';
import '../services/fleet_controller.dart';
import '../services/voice_service.dart';
import '../theme/aether_theme.dart';
import '../widgets/aether_markdown_view.dart';
import '../widgets/agent_brand_icon.dart';
import '../widgets/approval_card.dart';
import '../widgets/liquid_glass_surface.dart';
import '../widgets/specular_pill_button.dart';
import '../widgets/status_dot.dart';

/// Active session steering screen:
/// - Floating glass top bar (Back pill, centered Project + `Agent · Host`, `+N` diff pill, Terminal toggle)
/// - Open unboxed Markdown assistant prose, collapsible tool disclosures, inline ApprovalCard
/// - Live "Thinking / Working" activity indicator while session is running
/// - Raw monospace PTY terminal view with quick action keys (`Ctrl+C`, `Esc`, `y`, `n`)
/// - Floating bottom Liquid Glass composer pill with Mic voice dictation overlay & specular Send CTA
class SessionChatScreen extends StatefulWidget {
  const SessionChatScreen({
    required this.fleet,
    required this.voice,
    required this.onBackToSessions,
    required this.onOpenChanges,
    this.sessionRef,
    super.key,
  });

  final FleetController fleet;
  final VoiceService voice;
  final HostSessionRef? sessionRef;
  final VoidCallback onBackToSessions;
  final VoidCallback onOpenChanges;

  @override
  State<SessionChatScreen> createState() => _SessionChatScreenState();
}

class _SessionChatScreenState extends State<SessionChatScreen> {
  final _inputController = TextEditingController();
  final _scrollController = ScrollController();
  bool _terminalMode = false;
  bool _showLatestPill = false;
  String? _lastSessionKey;
  int _lastMessageCount = 0;
  int _lastTailLength = 0;
  String? _lastApprovalId;
  bool _lastShowLiveActivity = false;
  bool _pendingInitialJump = true;
  Timer? _settledScrollTimer;

  @override
  void initState() {
    super.initState();
    _scrollController.addListener(_onScrollChanged);
    final ref = widget.sessionRef;
    if (ref != null) {
      _lastSessionKey = '${ref.host.machineId}:${ref.session.id}';
      _terminalMode = ref.session.agent == AgentKind.pty;
    }
    _scheduleScrollToBottom(jump: true);
  }

  @override
  void didUpdateWidget(covariant SessionChatScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    final ref = widget.sessionRef;
    final key = ref == null ? null : '${ref.host.machineId}:${ref.session.id}';
    if (key != _lastSessionKey) {
      _lastSessionKey = key;
      _terminalMode = ref?.session.agent == AgentKind.pty;
      _showLatestPill = false;
      _lastMessageCount = 0;
      _lastTailLength = 0;
      _lastApprovalId = null;
      _lastShowLiveActivity = false;
      _pendingInitialJump = true;
      _settledScrollTimer?.cancel();
      _scheduleScrollToBottom(jump: true);
    }
  }

  @override
  void dispose() {
    _settledScrollTimer?.cancel();
    _scrollController.removeListener(_onScrollChanged);
    _inputController.dispose();
    _scrollController.dispose();
    super.dispose();
  }

  void _onScrollChanged() {
    if (!_scrollController.hasClients) return;
    final pos = _scrollController.position;
    if (!pos.hasContentDimensions) return;
    final shouldShow = (pos.maxScrollExtent - pos.pixels) > 160;
    if (shouldShow != _showLatestPill && mounted) {
      setState(() => _showLatestPill = shouldShow);
    }
  }

  void _syncScrollWithMessages(
    List<ChatMessage> messages,
    bool showLiveActivity,
    ApprovalRequest? pendingApproval,
  ) {
    final tailLen = messages.isEmpty ? 0 : messages.last.text.length;
    final countChanged = messages.length != _lastMessageCount;
    final tailChanged = tailLen != _lastTailLength;
    final approvalAppeared =
        pendingApproval != null && pendingApproval.id != _lastApprovalId;
    final activityAppeared = showLiveActivity && !_lastShowLiveActivity;

    if (!countChanged &&
        !tailChanged &&
        !approvalAppeared &&
        !activityAppeared &&
        !_pendingInitialJump) {
      _lastApprovalId = pendingApproval?.id;
      _lastShowLiveActivity = showLiveActivity;
      return;
    }
    _lastMessageCount = messages.length;
    _lastTailLength = tailLen;
    _lastApprovalId = pendingApproval?.id;
    _lastShowLiveActivity = showLiveActivity;

    if (_pendingInitialJump) {
      _pendingInitialJump = false;
      _scheduleScrollToBottom(jump: true, ensureSettled: approvalAppeared);
      return;
    }

    if (approvalAppeared) {
      _scheduleScrollToBottom(jump: false, ensureSettled: true);
      return;
    }

    if ((activityAppeared || countChanged || tailChanged) && _isNearBottom()) {
      _scheduleScrollToBottom(jump: false);
    }
  }

  bool _isNearBottom() {
    if (!_scrollController.hasClients) return true;
    final pos = _scrollController.position;
    return pos.maxScrollExtent - pos.pixels < 140;
  }

  void _scheduleScrollToBottom({
    required bool jump,
    bool ensureSettled = false,
  }) {
    _settledScrollTimer?.cancel();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_scrollController.hasClients) return;
      final target = _scrollController.position.maxScrollExtent;
      final disableAnim = MediaQuery.disableAnimationsOf(context);
      if (jump || disableAnim) {
        _scrollController.jumpTo(target);
      } else {
        _scrollController.animateTo(
          target,
          duration: const Duration(milliseconds: 220),
          curve: Curves.easeOutCubic,
        );
      }
      if (_showLatestPill) {
        setState(() => _showLatestPill = false);
      }
    });

    if (ensureSettled) {
      _settledScrollTimer = Timer(const Duration(milliseconds: 260), () {
        if (!mounted || !_scrollController.hasClients) return;
        final pos = _scrollController.position;
        if (pos.maxScrollExtent - pos.pixels > 4) {
          final disableAnim = MediaQuery.disableAnimationsOf(context);
          if (jump || disableAnim) {
            _scrollController.jumpTo(pos.maxScrollExtent);
          } else {
            _scrollController.animateTo(
              pos.maxScrollExtent,
              duration: const Duration(milliseconds: 180),
              curve: Curves.easeOutCubic,
            );
          }
          if (_showLatestPill) {
            setState(() => _showLatestPill = false);
          }
        }
      });
    }
  }

  void _sendQuickPrompt(HostSessionRef ref, String prompt) {
    widget.fleet.sendPrompt(ref.host.machineId, ref.session.id, prompt);
    _scheduleScrollToBottom(jump: false);
  }

  void _sendCurrentInput(HostSessionRef ref) {
    final text = _inputController.text.trim();
    if (text.isEmpty) return;

    if (_terminalMode) {
      widget.fleet.sendPtyInput(ref.host.machineId, ref.session.id, '$text\n');
    } else {
      widget.fleet.sendPrompt(ref.host.machineId, ref.session.id, text);
    }
    _inputController.clear();
    if (widget.voice.isListening) {
      widget.voice.stopListening();
    }
    _scheduleScrollToBottom(jump: false);
  }

  Future<void> _toggleDictation() async {
    if (widget.voice.isListening) {
      final spoken = await widget.voice.stopListening();
      if (spoken.isNotEmpty) {
        final existing = _inputController.text.trim();
        _inputController.text = existing.isEmpty ? spoken : '$existing $spoken';
        _inputController.selection = TextSelection.fromPosition(
          TextPosition(offset: _inputController.text.length),
        );
      }
      return;
    }

    final baseText = _inputController.text.trim();
    final started = await widget.voice.startListening(
      onTranscriptChanged: (partial) {
        if (!mounted) return;
        _inputController.text = baseText.isEmpty
            ? partial
            : '$baseText $partial';
        _inputController.selection = TextSelection.fromPosition(
          TextPosition(offset: _inputController.text.length),
        );
      },
    );
    if (!started && mounted && widget.voice.lastError != null) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(widget.voice.lastError!)),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = context.aether;
    final ref = widget.sessionRef;

    if (ref == null) {
      return Padding(
        padding: const EdgeInsets.fromLTRB(16, 20, 16, 110),
        child: Center(
          child: LiquidGlassSurface(
            borderRadius: 24,
            padding: const EdgeInsets.all(22),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  LucideIcons.messageSquare,
                  size: 28,
                  color: p.textMuted,
                ),
                const SizedBox(height: 12),
                Text(
                  'No active session',
                  style: AetherTypography.cardHeading(p),
                ),
                const SizedBox(height: 6),
                Text(
                  'Choose a session from the Sessions tab or start a new one.',
                  textAlign: TextAlign.center,
                  style: AetherTypography.metadata(p),
                ),
                const SizedBox(height: 16),
                QuietGlassPill(
                  onTap: widget.onBackToSessions,
                  child: Text(
                    'Browse Sessions',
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
      );
    }

    final session = ref.session;
    final messages = widget.fleet.messagesFor(ref.host.machineId, session.id);
    final isLoading = widget.fleet.isLoadingMessages(
      ref.host.machineId,
      session.id,
    );
    final ptyText = widget.fleet.ptyOutputFor(ref.host.machineId, session.id);
    final diff = session.diffStats;
    final diffTotal = (diff?.added ?? 0) + (diff?.deleted ?? 0);
    final isOffline =
        !widget.fleet.previewSampleMode && ref.route == ConnectionRoute.offline;
    final showLiveActivity =
        session.status == SessionStatus.running &&
        session.pendingApproval == null;

    if (!_terminalMode) {
      _syncScrollWithMessages(
        messages,
        showLiveActivity,
        session.pendingApproval,
      );
    }

    final transcriptItems = _terminalMode
        ? const <_TranscriptEntry>[]
        : _buildTranscriptEntries(
            messages: messages,
            isLoading: isLoading,
            diff: diff,
            session: session,
            showLiveActivity: showLiveActivity,
          );
    final showQuickActions =
        !_terminalMode &&
        session.status != SessionStatus.running &&
        session.pendingApproval == null &&
        messages.isNotEmpty;

    return Column(
      children: [
        // Floating glass top bar
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
          child: Row(
            children: [
              LiquidGlassPill(
                onTap: widget.onBackToSessions,
                padding: const EdgeInsets.all(10),
                child: Icon(
                  LucideIcons.arrowLeft,
                  size: 18,
                  color: p.textPrimary,
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  children: [
                    Text(
                      session.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      textAlign: TextAlign.center,
                      style: AetherTypography.cardHeading(p),
                    ),
                    const SizedBox(height: 2),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        StatusDot(status: session.status, size: 6.5),
                        const SizedBox(width: 5),
                        AgentBrandIcon(agent: session.agent, size: 13),
                        const SizedBox(width: 5),
                        Flexible(
                          child: Text(
                            '${session.agent.displayName} · ${ref.host.hostname}',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: AetherTypography.metadata(p, size: 12),
                          ),
                        ),
                        if (session.agent != AgentKind.pty) ...[
                          const SizedBox(width: 6),
                          QuietGlassPill(
                            onTap: () => _showAccessModeSheet(context, ref),
                            padding: const EdgeInsets.symmetric(
                              horizontal: 8,
                              vertical: 3,
                            ),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Icon(
                                  _iconForAccessMode(session.accessMode),
                                  size: 11,
                                  color: p.accent,
                                ),
                                const SizedBox(width: 4),
                                Text(
                                  session.accessMode.shortLabel,
                                  style: AetherTypography.metadata(
                                    p,
                                    size: 11,
                                    weight: FontWeight.w500,
                                    color: p.textPrimary,
                                  ),
                                ),
                                const SizedBox(width: 2),
                                Icon(
                                  LucideIcons.chevronDown,
                                  size: 11,
                                  color: p.textMuted,
                                ),
                              ],
                            ),
                          ),
                        ],
                      ],
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              if (diffTotal > 0) ...[
                QuietGlassPill(
                  onTap: widget.onOpenChanges,
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 7,
                  ),
                  child: Text(
                    '+${diff!.added}',
                    style: AetherTypography.code(
                      p,
                      size: 12,
                      color: p.diffAddText,
                    ),
                  ),
                ),
                const SizedBox(width: 6),
              ],
              if (session.agent == AgentKind.pty || ptyText.isNotEmpty)
                LiquidGlassPill(
                  onTap: () => setState(() => _terminalMode = !_terminalMode),
                  padding: const EdgeInsets.all(9),
                  child: Icon(
                    _terminalMode
                        ? LucideIcons.messageSquare
                        : LucideIcons.terminal,
                    size: 16,
                    color: _terminalMode ? p.accent : p.textPrimary,
                  ),
                ),
              if (session.status == SessionStatus.running) ...[
                const SizedBox(width: 6),
                QuietGlassPill(
                  onTap: () =>
                      widget.fleet.cancelSession(ref.host.machineId, session.id),
                  padding: const EdgeInsets.all(9),
                  child: Icon(
                    LucideIcons.square,
                    size: 14,
                    color: p.statusError,
                  ),
                ),
              ],
            ],
          ),
        ),

        // Slim offline status notice
        if (isOffline)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
            child: LiquidGlassSurface(
              borderRadius: 14,
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              child: Row(
                children: [
                  Icon(LucideIcons.wifiOff, size: 14, color: p.statusError),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      'Offline — reconnecting to ${ref.host.hostname}…',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: AetherTypography.metadata(
                        p,
                        size: 12,
                        color: p.textPrimary,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),

        // Body: Chat transcript or raw PTY terminal
        Expanded(
          child: _terminalMode
              ? _TerminalView(
                  output: ptyText,
                  onQuickKey: (seq) => widget.fleet.sendPtyInput(
                    ref.host.machineId,
                    session.id,
                    seq,
                  ),
                )
              : Stack(
                  children: [
                    SelectionArea(
                      child: ListView.builder(
                        controller: _scrollController,
                        padding: const EdgeInsets.fromLTRB(18, 8, 18, 24),
                        itemCount: transcriptItems.length,
                        itemBuilder: (context, index) {
                          final entry = transcriptItems[index];
                          final isLast = index == transcriptItems.length - 1;
                          return Padding(
                            padding: EdgeInsets.only(bottom: isLast ? 0 : 14),
                            child: _buildTranscriptEntry(
                              context,
                              p,
                              ref,
                              session,
                              messages,
                              entry,
                            ),
                          );
                        },
                      ),
                    ),
                    if (_showLatestPill)
                      Positioned(
                        right: 16,
                        bottom: 12,
                        child: session.pendingApproval != null
                            ? GestureDetector(
                                behavior: HitTestBehavior.opaque,
                                onTap: () => _scheduleScrollToBottom(
                                  jump: false,
                                  ensureSettled: true,
                                ),
                                child: Container(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 12,
                                    vertical: 8,
                                  ),
                                  decoration: BoxDecoration(
                                    borderRadius: BorderRadius.circular(9999),
                                    color: p.isDark
                                        ? const Color(0xDC251E12)
                                        : const Color(0xF0FFFBEB),
                                    border: Border.all(
                                      color: p.statusApproval.withValues(
                                        alpha: 0.65,
                                      ),
                                    ),
                                  ),
                                  child: Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      Icon(
                                        LucideIcons.arrowDown,
                                        size: 13.5,
                                        color: p.statusApproval,
                                      ),
                                      const SizedBox(width: 5),
                                      Text(
                                        'Approval needed',
                                        style: AetherTypography.metadata(
                                          p,
                                          size: 12,
                                          weight: FontWeight.w500,
                                          color: p.textPrimary,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              )
                            : QuietGlassPill(
                                onTap: () => _scheduleScrollToBottom(jump: false),
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 12,
                                  vertical: 8,
                                ),
                                child: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Icon(
                                      LucideIcons.arrowDown,
                                      size: 13.5,
                                      color: p.accent,
                                    ),
                                    const SizedBox(width: 5),
                                    Text(
                                      'Latest',
                                      style: AetherTypography.metadata(
                                        p,
                                        size: 12,
                                        weight: FontWeight.w500,
                                        color: p.textPrimary,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                      ),
                  ],
                ),
        ),

        // Interactive quick-action chips above composer
        if (showQuickActions)
          SizedBox(
            height: 42,
            child: ListView(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 6),
              children: [
                if (diffTotal > 0) ...[
                  _QuickActionChip(
                    icon: LucideIcons.gitBranch,
                    iconColor: p.accent,
                    label: 'Review Diffs',
                    onTap: widget.onOpenChanges,
                  ),
                  const SizedBox(width: 8),
                  _QuickActionChip(
                    icon: LucideIcons.gitPullRequest,
                    label: 'Draft MR',
                    onTap: () => _sendQuickPrompt(
                      ref,
                      'Review the current diff and prepare a clean commit & MR summary.',
                    ),
                  ),
                  const SizedBox(width: 8),
                ],
                _QuickActionChip(
                  icon: LucideIcons.terminal,
                  label: 'Run Tests',
                  onTap: () => _sendQuickPrompt(
                    ref,
                    'Run the relevant test suite and report results.',
                  ),
                ),
              ],
            ),
          ),

        // Voice dictation indicator strip when listening
        ListenableBuilder(
          listenable: widget.voice,
          builder: (context, _) {
            if (!widget.voice.isListening) return const SizedBox.shrink();
            return Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
              child: LiquidGlassSurface(
                borderRadius: 18,
                padding: const EdgeInsets.symmetric(
                  horizontal: 14,
                  vertical: 10,
                ),
                child: Row(
                  children: [
                    Icon(LucideIcons.audioLines, size: 16, color: p.accent),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        widget.voice.partialTranscript.isEmpty
                            ? 'Listening… speak your prompt'
                            : widget.voice.partialTranscript,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: AetherTypography.metadata(
                          p,
                          color: p.textPrimary,
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    GestureDetector(
                      onTap: () => widget.voice.stopListening(),
                      child: Text(
                        'Done',
                        style: AetherTypography.metadata(
                          p,
                          weight: FontWeight.w500,
                          color: p.accent,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            );
          },
        ),

        // Floating bottom Liquid Glass composer pill
        Padding(
          padding: EdgeInsets.fromLTRB(
            16,
            4,
            16,
            MediaQuery.paddingOf(context).bottom + 12,
          ),
          child: LiquidGlassPill(
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 6),
            child: Row(
              children: [
                ListenableBuilder(
                  listenable: widget.voice,
                  builder: (context, _) {
                    final listening = widget.voice.isListening;
                    return QuietGlassPill(
                      selected: listening,
                      onTap: _toggleDictation,
                      padding: const EdgeInsets.all(10),
                      child: Icon(
                        listening ? LucideIcons.micOff : LucideIcons.mic,
                        size: 17,
                        color: listening ? p.accent : p.secondaryPillText,
                      ),
                    );
                  },
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: TextField(
                    controller: _inputController,
                    minLines: 1,
                    maxLines: 4,
                    textInputAction: TextInputAction.send,
                    onSubmitted: (_) => _sendCurrentInput(ref),
                    style: _terminalMode
                        ? AetherTypography.code(p)
                        : AetherTypography.bodyProse(p),
                    decoration: InputDecoration.collapsed(
                      hintText: _terminalMode
                          ? 'Send line to terminal…'
                          : (session.status == SessionStatus.running
                                ? 'Queue next prompt…'
                                : 'Steer ${session.agent.displayName}…'),
                      hintStyle: AetherTypography.bodyProse(
                        p,
                      ).copyWith(color: p.textSubtle),
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                SpecularOrbButton(
                  icon: LucideIcons.arrowUp,
                  size: 40,
                  iconSize: 18,
                  semanticLabel: 'Send prompt',
                  onPressed: () => _sendCurrentInput(ref),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }

  List<_TranscriptEntry> _buildTranscriptEntries({
    required List<ChatMessage> messages,
    required bool isLoading,
    required DiffStats? diff,
    required SessionSummary session,
    required bool showLiveActivity,
  }) {
    final entries = <_TranscriptEntry>[];
    if (messages.isEmpty) {
      entries.add(
        isLoading
            ? const _LoadingTranscriptEntry()
            : const _EmptyTranscriptEntry(),
      );
    } else {
      var i = 0;
      while (i < messages.length) {
        if (messages[i].role == ChatRole.tool) {
          var j = i + 1;
          while (j < messages.length && messages[j].role == ChatRole.tool) {
            j++;
          }
          if (j - i >= 2) {
            entries.add(
              _GroupedToolRunEntry(tools: messages.sublist(i, j)),
            );
          } else {
            entries.add(_SingleMessageEntry(message: messages[i]));
          }
          i = j;
        } else {
          entries.add(_SingleMessageEntry(message: messages[i]));
          i++;
        }
      }

      if (diff != null &&
          (diff.added > 0 || diff.deleted > 0) &&
          session.status != SessionStatus.running &&
          session.pendingApproval == null) {
        entries.add(_GitSummaryEntry(diff: diff));
      }
    }

    if (showLiveActivity) {
      entries.add(const _LiveActivityEntry());
    }
    if (session.pendingApproval != null) {
      entries.add(const _ApprovalTranscriptEntry());
    }
    return entries;
  }

  Widget _buildTranscriptEntry(
    BuildContext context,
    AetherPalette p,
    HostSessionRef ref,
    SessionSummary session,
    List<ChatMessage> messages,
    _TranscriptEntry entry,
  ) {
    return switch (entry) {
      _LoadingTranscriptEntry() => Padding(
        padding: const EdgeInsets.symmetric(vertical: 36),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            AgentBrandIcon(agent: session.agent, size: 22),
            const SizedBox(height: 12),
            SizedBox(
              width: 18,
              height: 18,
              child: CircularProgressIndicator(
                strokeWidth: 2,
                color: p.accent,
              ),
            ),
            const SizedBox(height: 10),
            Text(
              'Loading transcript…',
              textAlign: TextAlign.center,
              style: AetherTypography.metadata(p),
            ),
          ],
        ),
      ),
      _EmptyTranscriptEntry() => Padding(
        padding: const EdgeInsets.symmetric(vertical: 36),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            AgentBrandIcon(agent: session.agent, size: 22),
            const SizedBox(height: 10),
            Text(
              'No messages yet · Send a prompt below',
              textAlign: TextAlign.center,
              style: AetherTypography.metadata(p),
            ),
          ],
        ),
      ),
      _SingleMessageEntry(:final message) => _MessageBlock(
        key: ValueKey('msg-${message.id}'),
        message: message,
      ),
      _GroupedToolRunEntry(:final tools) => _GroupedToolRunItem(
        key: ValueKey('tool-group-${tools.first.id}'),
        tools: tools,
      ),
      _GitSummaryEntry(:final diff) => _GitChangesSummaryCard(
        diff: diff,
        onOpenChanges: widget.onOpenChanges,
      ),
      _LiveActivityEntry() => _LiveActivityRow(
        agent: session.agent,
        lastMessage: messages.isEmpty ? null : messages.last,
      ),
      _ApprovalTranscriptEntry() => Padding(
        padding: const EdgeInsets.only(top: 4),
        child: ApprovalCard(
          approval: session.pendingApproval!,
          hostname: ref.host.hostname,
          busy: widget.fleet.isApprovalBusy(
            ref.host.machineId,
            session.pendingApproval!.id,
          ),
          onDecline: () => widget.fleet.decideApproval(
            ref.host.machineId,
            session.pendingApproval!,
            allow: false,
          ),
          onAllow: () => widget.fleet.decideApproval(
            ref.host.machineId,
            session.pendingApproval!,
            allow: true,
          ),
          onAllowSession: () => widget.fleet.decideApproval(
            ref.host.machineId,
            session.pendingApproval!,
            allow: true,
            allowSession: true,
          ),
        ),
      ),
    };
  }

  static IconData _iconForAccessMode(AccessMode mode) => switch (mode) {
    AccessMode.autoEdit => LucideIcons.filePenLine,
    AccessMode.fullAuto => LucideIcons.zap,
    AccessMode.ask => LucideIcons.shieldAlert,
  };

  Future<void> _showAccessModeSheet(
    BuildContext context,
    HostSessionRef ref,
  ) async {
    final session = ref.session;
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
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
              Text(
                'Access Mode',
                style: AetherTypography.screenTitle(p, size: 20),
              ),
              const SizedBox(height: 4),
              Text(
                'Choose how ${session.agent.displayName} handles file edits and commands.',
                style: AetherTypography.metadata(p, size: 12.5),
              ),
              const SizedBox(height: 14),
              for (var i = 0; i < AccessMode.values.length; i++) ...[
                if (i > 0) const SizedBox(height: 10),
                Builder(
                  builder: (_) {
                    final mode = AccessMode.values[i];
                    final isSelected = mode == session.accessMode;
                    return GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onTap: () {
                        Navigator.of(sheetContext).pop();
                        unawaited(
                          widget.fleet
                              .setSessionAccessMode(
                                ref.host.machineId,
                                session.id,
                                mode,
                              )
                              .catchError((Object err) {
                                if (!mounted) return;
                                ScaffoldMessenger.of(this.context).showSnackBar(
                                  SnackBar(
                                    content: Text(
                                      err.toString().replaceFirst(
                                        'Exception: ',
                                        '',
                                      ),
                                    ),
                                  ),
                                );
                              }),
                        );
                      },
                      child: Container(
                        padding: const EdgeInsets.all(14),
                        decoration: BoxDecoration(
                          borderRadius: BorderRadius.circular(18),
                          color: isSelected
                              ? (p.isDark
                                    ? const Color(0x1E8AB4FF)
                                    : const Color(0x141D4ED8))
                              : p.secondaryPillFill,
                          border: Border.all(
                            color: isSelected
                                ? p.accent.withValues(alpha: 0.55)
                                : p.divider,
                          ),
                        ),
                        child: Row(
                          children: [
                            Icon(
                              _iconForAccessMode(mode),
                              size: 18,
                              color: isSelected ? p.accent : p.textMuted,
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    mode.displayName,
                                    style: AetherTypography.cardHeading(p),
                                  ),
                                  const SizedBox(height: 2),
                                  Text(
                                    mode.description,
                                    style: AetherTypography.metadata(
                                      p,
                                      size: 12,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            if (isSelected) ...[
                              const SizedBox(width: 10),
                              Icon(
                                LucideIcons.check,
                                size: 17,
                                color: p.accent,
                              ),
                            ],
                          ],
                        ),
                      ),
                    );
                  },
                ),
              ],
            ],
          ),
        );
      },
    );
  }
}

sealed class _TranscriptEntry {
  const _TranscriptEntry();
}

class _LoadingTranscriptEntry extends _TranscriptEntry {
  const _LoadingTranscriptEntry();
}

class _EmptyTranscriptEntry extends _TranscriptEntry {
  const _EmptyTranscriptEntry();
}

class _SingleMessageEntry extends _TranscriptEntry {
  const _SingleMessageEntry({required this.message});
  final ChatMessage message;
}

class _GroupedToolRunEntry extends _TranscriptEntry {
  const _GroupedToolRunEntry({required this.tools});
  final List<ChatMessage> tools;
}

class _GitSummaryEntry extends _TranscriptEntry {
  const _GitSummaryEntry({required this.diff});
  final DiffStats diff;
}

class _LiveActivityEntry extends _TranscriptEntry {
  const _LiveActivityEntry();
}

class _ApprovalTranscriptEntry extends _TranscriptEntry {
  const _ApprovalTranscriptEntry();
}

class _LiveActivityRow extends StatefulWidget {
  const _LiveActivityRow({
    required this.agent,
    required this.lastMessage,
  });

  final AgentKind agent;
  final ChatMessage? lastMessage;

  @override
  State<_LiveActivityRow> createState() => _LiveActivityRowState();
}

class _LiveActivityRowState extends State<_LiveActivityRow>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1200),
    );
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final disableAnimations = MediaQuery.disableAnimationsOf(context);
    if (disableAnimations) {
      _controller.stop();
    } else if (!_controller.isAnimating) {
      _controller.repeat();
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  String _statusLabel() {
    final last = widget.lastMessage;
    if (last != null && last.role == ChatRole.tool) {
      return 'Working · ${last.toolName ?? 'tool'}…';
    }
    if (last != null && last.role == ChatRole.assistant) {
      return 'Generating response…';
    }
    return '${widget.agent.displayName} is thinking…';
  }

  @override
  Widget build(BuildContext context) {
    final p = context.aether;
    final disableAnimations = MediaQuery.disableAnimationsOf(context);

    return Align(
      alignment: Alignment.centerLeft,
      child: LiquidGlassSurface(
        borderRadius: 18,
        padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 9),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            AgentBrandIcon(agent: widget.agent, size: 15),
            const SizedBox(width: 8),
            Flexible(
              child: Text(
                _statusLabel(),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: AetherTypography.metadata(
                  p,
                  size: 12.5,
                  weight: FontWeight.w500,
                  color: p.textPrimary,
                ),
              ),
            ),
            const SizedBox(width: 8),
            if (disableAnimations)
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  for (var i = 0; i < 3; i++) ...[
                    if (i > 0) const SizedBox(width: 3),
                    Container(
                      width: 4,
                      height: 4,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: p.statusLive,
                      ),
                    ),
                  ],
                ],
              )
            else
              AnimatedBuilder(
                animation: _controller,
                builder: (context, _) {
                  return Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      for (var i = 0; i < 3; i++) ...[
                        if (i > 0) const SizedBox(width: 3),
                        Opacity(
                          opacity:
                              0.32 +
                              0.68 *
                                  (0.5 +
                                      0.5 *
                                          math.sin(
                                            (_controller.value * 2 * math.pi) -
                                                (i * 1.1),
                                          )),
                          child: Container(
                            width: 4,
                            height: 4,
                            decoration: BoxDecoration(
                              shape: BoxShape.circle,
                              color: p.statusLive,
                            ),
                          ),
                        ),
                      ],
                    ],
                  );
                },
              ),
          ],
        ),
      ),
    );
  }
}

enum _ToolCategory { pr, commit, git, terminal, edit, search, generic }

_ToolCategory _classifyTool(ChatMessage m) {
  final name = (m.toolName ?? '').toLowerCase();
  final inputStr =
      m.toolInput?.values.map((v) => v.toString()).join(' ').toLowerCase() ??
      '';
  final combined = '${m.text} $inputStr'.toLowerCase();

  if (name.contains('pr') ||
      name.contains('mr') ||
      combined.contains('pull request') ||
      combined.contains('merge request') ||
      combined.contains('gh pr') ||
      combined.contains('glab mr')) {
    return _ToolCategory.pr;
  }
  if (name.contains('commit') || combined.contains('git commit')) {
    return _ToolCategory.commit;
  }
  if (name.contains('git') ||
      combined.contains('git ') ||
      combined.contains('gh ') ||
      combined.contains('branch') ||
      combined.contains('diff') ||
      combined.contains('merge')) {
    return _ToolCategory.git;
  }
  if (name == 'bash' ||
      name == 'run_command' ||
      name.contains('terminal') ||
      name.contains('shell') ||
      name.contains('exec')) {
    return _ToolCategory.terminal;
  }
  if (name == 'edit' ||
      name == 'write' ||
      name.contains('edit') ||
      name.contains('write') ||
      name.contains('replace')) {
    return _ToolCategory.edit;
  }
  if (name == 'grep' ||
      name == 'glob' ||
      name == 'read' ||
      name.contains('search') ||
      name.contains('find') ||
      name.contains('read')) {
    return _ToolCategory.search;
  }
  return _ToolCategory.generic;
}

IconData _iconForToolCategory(_ToolCategory cat) => switch (cat) {
  _ToolCategory.pr => LucideIcons.gitPullRequest,
  _ToolCategory.commit => LucideIcons.gitCommitHorizontal,
  _ToolCategory.git => LucideIcons.gitBranch,
  _ToolCategory.terminal => LucideIcons.terminal,
  _ToolCategory.edit => LucideIcons.fileEdit,
  _ToolCategory.search => LucideIcons.search,
  _ToolCategory.generic => LucideIcons.wrench,
};

String _shortToolStepSummary(ChatMessage m) {
  if (m.text.trim().isNotEmpty) return m.text.trim();
  if (m.toolInput != null && m.toolInput!.isNotEmpty) {
    final first = m.toolInput!.entries.first;
    return '${first.key}: ${first.value}';
  }
  return m.toolName ?? 'Tool step';
}

class _GroupedToolRunItem extends StatefulWidget {
  const _GroupedToolRunItem({required this.tools, super.key});

  final List<ChatMessage> tools;

  @override
  State<_GroupedToolRunItem> createState() => _GroupedToolRunItemState();
}

class _GroupedToolRunItemState extends State<_GroupedToolRunItem> {
  bool _expanded = false;

  IconData _groupIcon() {
    var hasGit = false;
    var hasTerminal = false;
    for (final t in widget.tools) {
      final cat = _classifyTool(t);
      if (cat == _ToolCategory.pr) return LucideIcons.gitPullRequest;
      if (cat == _ToolCategory.commit || cat == _ToolCategory.git) {
        hasGit = true;
      } else if (cat == _ToolCategory.terminal) {
        hasTerminal = true;
      }
    }
    if (hasGit) return LucideIcons.gitBranch;
    if (hasTerminal) return LucideIcons.terminal;
    return LucideIcons.wrench;
  }

  String _groupLabel() {
    final names = <String>[];
    for (final t in widget.tools) {
      final cat = _classifyTool(t);
      final rawName = (t.toolName ?? 'tool').toLowerCase();
      final token = (cat == _ToolCategory.git ||
              cat == _ToolCategory.commit ||
              cat == _ToolCategory.pr)
          ? 'git'
          : rawName;
      if (!names.contains(token)) {
        names.add(token);
      }
    }
    final summary = names.take(3).join(', ');
    return 'Ran ${widget.tools.length} steps${summary.isNotEmpty ? ' · $summary' : ''}';
  }

  @override
  Widget build(BuildContext context) {
    final p = context.aether;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        QuietGlassPill(
          onTap: () => setState(() => _expanded = !_expanded),
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(_groupIcon(), size: 13.5, color: p.textMuted),
              const SizedBox(width: 7),
              Flexible(
                child: Text(
                  _groupLabel(),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: AetherTypography.metadata(
                    p,
                    size: 12.5,
                    weight: FontWeight.w500,
                    color: p.secondaryPillText,
                  ),
                ),
              ),
              const SizedBox(width: 6),
              Icon(
                _expanded ? LucideIcons.chevronUp : LucideIcons.chevronDown,
                size: 13,
                color: p.textSubtle,
              ),
            ],
          ),
        ),
        if (_expanded) ...[
          const SizedBox(height: 8),
          Container(
            width: double.infinity,
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            decoration: BoxDecoration(
              color: p.codeContainer,
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: p.divider),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                for (var i = 0; i < widget.tools.length; i++) ...[
                  if (i > 0) const SizedBox(height: 7),
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Padding(
                        padding: const EdgeInsets.only(top: 3),
                        child: Icon(
                          _iconForToolCategory(_classifyTool(widget.tools[i])),
                          size: 12.5,
                          color: p.textMuted,
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          '${widget.tools[i].toolName ?? 'Tool'} · ${_shortToolStepSummary(widget.tools[i])}',
                          style: AetherTypography.code(p, size: 11.5),
                        ),
                      ),
                    ],
                  ),
                ],
              ],
            ),
          ),
        ],
      ],
    );
  }
}

class _GitChangesSummaryCard extends StatelessWidget {
  const _GitChangesSummaryCard({
    required this.diff,
    required this.onOpenChanges,
  });

  final DiffStats diff;
  final VoidCallback onOpenChanges;

  @override
  Widget build(BuildContext context) {
    final p = context.aether;
    final branchLabel =
        (diff.branch != null && diff.branch!.trim().isNotEmpty)
            ? diff.branch!.trim()
            : 'Working tree';

    return LiquidGlassSurface(
      borderRadius: 20,
      padding: const EdgeInsets.all(14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(LucideIcons.gitBranch, size: 14, color: p.accent),
              const SizedBox(width: 7),
              Expanded(
                child: Text(
                  branchLabel,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: AetherTypography.cardHeading(p).copyWith(fontSize: 14),
                ),
              ),
              const SizedBox(width: 8),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 3),
                decoration: BoxDecoration(
                  color: p.codeContainer,
                  borderRadius: BorderRadius.circular(9999),
                  border: Border.all(color: p.divider),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      '+${diff.added}',
                      style: AetherTypography.code(
                        p,
                        size: 11.5,
                        color: p.diffAddText,
                      ).copyWith(height: 1.2),
                    ),
                    const SizedBox(width: 5),
                    Text(
                      '−${diff.deleted}',
                      style: AetherTypography.code(
                        p,
                        size: 11.5,
                        color: p.diffDelText,
                      ).copyWith(height: 1.2),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              Text(
                '${diff.files} ${diff.files == 1 ? 'file' : 'files'} changed',
                style: AetherTypography.metadata(
                  p,
                  size: 12,
                  color: p.textMuted,
                ),
              ),
              const Spacer(),
              QuietGlassPill(
                onTap: onOpenChanges,
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 6,
                ),
                child: Text(
                  'View Diffs →',
                  style: AetherTypography.metadata(
                    p,
                    size: 12,
                    weight: FontWeight.w500,
                    color: p.accent,
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _MessageBlock extends StatefulWidget {
  const _MessageBlock({required this.message, super.key});

  final ChatMessage message;

  @override
  State<_MessageBlock> createState() => _MessageBlockState();
}

class _MessageBlockState extends State<_MessageBlock> {
  bool _expanded = false;

  @override
  Widget build(BuildContext context) {
    final p = context.aether;
    final m = widget.message;

    if (m.role == ChatRole.user) {
      final cleanUserText = sanitizeAetherProse(m.text);
      return Align(
        alignment: Alignment.centerRight,
        child: ConstrainedBox(
          constraints: BoxConstraints(
            maxWidth: MediaQuery.sizeOf(context).width * 0.82,
          ),
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 15, vertical: 11),
            decoration: BoxDecoration(
              color: p.userBubble,
              borderRadius: BorderRadius.circular(20),
              border: Border.all(color: p.divider),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                Text(
                  cleanUserText.isEmpty ? m.text : cleanUserText,
                  style: AetherTypography.bodyProse(p),
                ),
                if (m.queued) ...[
                  const SizedBox(height: 5),
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(LucideIcons.clock, size: 11, color: p.textSubtle),
                      const SizedBox(width: 4),
                      Text(
                        'Queued',
                        style: AetherTypography.metadata(
                          p,
                          size: 11,
                          color: p.textSubtle,
                        ),
                      ),
                    ],
                  ),
                ],
              ],
            ),
          ),
        ),
      );
    }

    if (m.role == ChatRole.tool) {
      final hasDetail =
          (m.toolInput != null && m.toolInput!.isNotEmpty) || m.text.isNotEmpty;
      final toolIcon = _iconForToolCategory(_classifyTool(m));
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          QuietGlassPill(
            onTap: hasDetail
                ? () => setState(() => _expanded = !_expanded)
                : null,
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  toolIcon,
                  size: 13.5,
                  color: p.textMuted,
                ),
                const SizedBox(width: 7),
                Flexible(
                  child: Text(
                    '${m.toolName ?? 'Tool'}${m.text.isNotEmpty ? ' · ${m.text}' : ''}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: AetherTypography.metadata(
                      p,
                      size: 12.5,
                      weight: FontWeight.w500,
                      color: p.secondaryPillText,
                    ),
                  ),
                ),
                if (hasDetail) ...[
                  const SizedBox(width: 6),
                  Icon(
                    _expanded
                        ? LucideIcons.chevronUp
                        : LucideIcons.chevronDown,
                    size: 13,
                    color: p.textSubtle,
                  ),
                ],
              ],
            ),
          ),
          if (_expanded && hasDetail) ...[
            const SizedBox(height: 8),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: p.codeContainer,
                borderRadius: BorderRadius.circular(14),
                border: Border.all(color: p.divider),
              ),
              child: Text(
                _formatToolDetail(m),
                style: AetherTypography.code(p, size: 12),
              ),
            ),
          ],
        ],
      );
    }

    if (m.role == ChatRole.system) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 2),
        child: Row(
          children: [
            Icon(LucideIcons.info, size: 13, color: p.textSubtle),
            const SizedBox(width: 7),
            Expanded(
              child: Text(
                m.text,
                style: AetherTypography.metadata(p, color: p.textSubtle),
              ),
            ),
          ],
        ),
      );
    }

    // Assistant prose: open, unboxed rich Markdown on the atmospheric canvas.
    return AetherMarkdownView(data: m.text);
  }

  String _formatToolDetail(ChatMessage m) {
    if (m.toolInput == null || m.toolInput!.isEmpty) return m.text;
    final lines = <String>[
      for (final entry in m.toolInput!.entries) '${entry.key}: ${entry.value}',
    ];
    if (m.text.isNotEmpty) lines.add(m.text);
    return lines.join('\n');
  }
}

class _TerminalView extends StatelessWidget {
  const _TerminalView({
    required this.output,
    required this.onQuickKey,
  });

  final String output;
  final ValueChanged<String> onQuickKey;

  static final _ansiRegex = RegExp(r'\x1B\[[0-9;?]*[a-zA-Z]');

  @override
  Widget build(BuildContext context) {
    final p = context.aether;
    final cleanOutput = output.replaceAll(_ansiRegex, '');

    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
      child: Column(
        children: [
          Expanded(
            child: LiquidGlassSurface(
              borderRadius: 24,
              padding: const EdgeInsets.all(14),
              child: SingleChildScrollView(
                reverse: true,
                child: SizedBox(
                  width: double.infinity,
                  child: SelectableText(
                    cleanOutput.isEmpty
                        ? 'Terminal connected. Waiting for output…'
                        : cleanOutput,
                    style: AetherTypography.code(p, size: 12),
                  ),
                ),
              ),
            ),
          ),
          const SizedBox(height: 10),
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              children: [
                _QuickKeyPill(
                  label: 'Ctrl+C',
                  onTap: () => onQuickKey('\x03'),
                ),
                const SizedBox(width: 8),
                _QuickKeyPill(
                  label: 'Esc',
                  onTap: () => onQuickKey('\x1b'),
                ),
                const SizedBox(width: 8),
                _QuickKeyPill(
                  label: 'y',
                  onTap: () => onQuickKey('y\n'),
                ),
                const SizedBox(width: 8),
                _QuickKeyPill(
                  label: 'n',
                  onTap: () => onQuickKey('n\n'),
                ),
                const SizedBox(width: 8),
                _QuickKeyPill(
                  label: 'Enter',
                  onTap: () => onQuickKey('\n'),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _QuickActionChip extends StatelessWidget {
  const _QuickActionChip({
    required this.icon,
    required this.label,
    required this.onTap,
    this.iconColor,
  });

  final IconData icon;
  final String label;
  final VoidCallback onTap;
  final Color? iconColor;

  @override
  Widget build(BuildContext context) {
    final p = context.aether;
    return QuietGlassPill(
      onTap: onTap,
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 13, color: iconColor ?? p.secondaryPillText),
          const SizedBox(width: 6),
          Text(
            label,
            style: AetherTypography.metadata(
              p,
              size: 12,
              weight: FontWeight.w500,
              color: p.secondaryPillText,
            ),
          ),
        ],
      ),
    );
  }
}

class _QuickKeyPill extends StatelessWidget {
  const _QuickKeyPill({required this.label, required this.onTap});

  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final p = context.aether;
    return QuietGlassPill(
      onTap: onTap,
      padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 7),
      child: Text(
        label,
        style: AetherTypography.code(p, size: 12, color: p.secondaryPillText),
      ),
    );
  }
}
