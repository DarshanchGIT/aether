import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../models/models.dart';
import '../theme/aether_theme.dart';
import 'agent_brand_icon.dart';
import 'liquid_glass_surface.dart';
import 'specular_pill_button.dart';
import 'status_dot.dart';

/// Sculpted Liquid Glass approval card showing the FULL unwrapped command text.
class ApprovalCard extends StatelessWidget {
  const ApprovalCard({
    required this.approval,
    required this.hostname,
    required this.onAllow,
    required this.onDecline,
    this.onAllowSession,
    this.onInspect,
    this.busy = false,
    super.key,
  });

  final ApprovalRequest approval;
  final String hostname;
  final VoidCallback onAllow;
  final VoidCallback onDecline;
  final VoidCallback? onAllowSession;
  final VoidCallback? onInspect;
  final bool busy;

  @override
  Widget build(BuildContext context) {
    final p = context.aether;

    return LiquidGlassSurface(
      borderRadius: 24,
      padding: const EdgeInsets.all(18),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const StatusDot(status: SessionStatus.needsApproval),
              const SizedBox(width: 8),
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 9,
                  vertical: 4,
                ),
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(9999),
                  color: p.secondaryPillFill,
                  border: Border.all(color: p.divider),
                ),
                child: Text(
                  approval.toolName,
                  style: AetherTypography.metadata(
                    p,
                    size: 12,
                    weight: FontWeight.w500,
                    color: p.textPrimary,
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    AgentBrandIcon(agent: approval.agent, size: 14),
                    const SizedBox(width: 5),
                    Flexible(
                      child: Text(
                        '${approval.agent.displayName} · $hostname',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: AetherTypography.metadata(p),
                      ),
                    ),
                  ],
                ),
              ),
              if (onInspect != null)
                GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: onInspect,
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 4,
                      vertical: 2,
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          'Inspect',
                          style: AetherTypography.metadata(
                            p,
                            size: 12.5,
                            weight: FontWeight.w500,
                            color: p.accent,
                          ),
                        ),
                        const SizedBox(width: 3),
                        Icon(
                          LucideIcons.arrowUpRight,
                          size: 13,
                          color: p.accent,
                        ),
                      ],
                    ),
                  ),
                ),
            ],
          ),
          if (approval.summary.isNotEmpty) ...[
            const SizedBox(height: 12),
            Text(
              approval.summary,
              style: AetherTypography.cardHeading(p),
            ),
          ],
          const SizedBox(height: 12),
          // Never truncate shell commands inside Approval Cards (DESIGN.md).
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: p.codeContainer,
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: p.divider),
            ),
            child: SelectableText(
              approval.commandOrDetail,
              style: AetherTypography.code(p),
            ),
          ),
          if (approval.cwd.isNotEmpty) ...[
            const SizedBox(height: 8),
            Row(
              children: [
                Icon(LucideIcons.folder, size: 12.5, color: p.textSubtle),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(
                    approval.cwd,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: AetherTypography.metadata(
                      p,
                      size: 12,
                      color: p.textSubtle,
                    ),
                  ),
                ),
              ],
            ),
          ],
          const SizedBox(height: 16),
          Row(
            children: [
              Expanded(
                child: QuietGlassPill(
                  onTap: busy ? null : onDecline,
                  padding: const EdgeInsets.symmetric(vertical: 12),
                  child: Center(
                    child: Text(
                      'Decline',
                      style: AetherTypography.buttonLabel(
                        p,
                        color: p.secondaryPillText,
                      ),
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: SpecularPillButton(
                  label: 'Allow',
                  icon: LucideIcons.check,
                  expanded: true,
                  loading: busy,
                  onPressed: busy ? null : onAllow,
                ),
              ),
            ],
          ),
          if (onAllowSession != null) ...[
            const SizedBox(height: 8),
            SizedBox(
              width: double.infinity,
              child: QuietGlassPill(
                onTap: busy ? null : onAllowSession,
                padding: const EdgeInsets.symmetric(
                  horizontal: 14,
                  vertical: 10,
                ),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Icon(
                      LucideIcons.zap,
                      size: 14,
                      color: busy ? p.textSubtle : p.accent,
                    ),
                    const SizedBox(width: 7),
                    Flexible(
                      child: Text(
                        'Allow & switch session to Full Auto',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: AetherTypography.buttonLabel(
                          p,
                          size: 13,
                          color: busy ? p.textSubtle : p.secondaryPillText,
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
    );
  }
}
