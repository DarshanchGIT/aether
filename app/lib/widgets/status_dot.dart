import 'package:flutter/material.dart';

import '../models/models.dart';
import '../theme/aether_theme.dart';

/// Crisp status dot; approval-pending adds a crisp unblurred 3px halo ring per DESIGN.md.
class StatusDot extends StatelessWidget {
  const StatusDot({
    required this.status,
    this.size = 8.0,
    super.key,
  });

  final SessionStatus status;
  final double size;

  @override
  Widget build(BuildContext context) {
    final p = context.aether;
    final disableAnimations = MediaQuery.disableAnimationsOf(context);
    final duration = disableAnimations
        ? Duration.zero
        : const Duration(milliseconds: 220);

    final color = switch (status) {
      SessionStatus.needsApproval => p.statusApproval,
      SessionStatus.running => p.statusLive,
      SessionStatus.idle => p.textSubtle,
      SessionStatus.error => p.statusError,
    };

    final isApproval = status == SessionStatus.needsApproval;

    return AnimatedContainer(
      duration: duration,
      curve: Curves.easeOutCubic,
      width: size + 6,
      height: size + 6,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: isApproval ? p.statusApprovalRing : Colors.transparent,
      ),
      alignment: Alignment.center,
      child: AnimatedContainer(
        duration: duration,
        curve: Curves.easeOutCubic,
        width: size,
        height: size,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          color: color,
        ),
      ),
    );
  }
}
