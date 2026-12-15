import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../theme/aether_theme.dart';

/// Signature Antigravity primary pill CTA with animated rotating specular conic rim.
class SpecularPillButton extends StatefulWidget {
  const SpecularPillButton({
    required this.label,
    required this.onPressed,
    this.icon,
    this.expanded = false,
    this.padding = const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
    this.loading = false,
    super.key,
  });

  final String label;
  final VoidCallback? onPressed;
  final IconData? icon;
  final bool expanded;
  final EdgeInsetsGeometry padding;
  final bool loading;

  @override
  State<SpecularPillButton> createState() => _SpecularPillButtonState();
}

class _SpecularPillButtonState extends State<SpecularPillButton>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;
  bool _pressed = false;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 7500),
    );
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _syncAnimation();
  }

  void _syncAnimation() {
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

  @override
  Widget build(BuildContext context) {
    final p = context.aether;
    final disableAnimations = MediaQuery.disableAnimationsOf(context);
    final enabled = widget.onPressed != null && !widget.loading;

    final innerContent = Row(
      mainAxisSize: widget.expanded ? MainAxisSize.max : MainAxisSize.min,
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        if (widget.loading) ...[
          SizedBox(
            width: 15,
            height: 15,
            child: CircularProgressIndicator(
              strokeWidth: 1.75,
              valueColor: AlwaysStoppedAnimation<Color>(p.primaryPillText),
            ),
          ),
          const SizedBox(width: 8),
        ] else if (widget.icon != null) ...[
          Icon(widget.icon, size: 16, color: p.primaryPillText),
          const SizedBox(width: 8),
        ],
        Flexible(
          child: Text(
            widget.label,
            overflow: TextOverflow.ellipsis,
            maxLines: 1,
            style: AetherTypography.buttonLabel(p, color: p.primaryPillText),
          ),
        ),
      ],
    );

    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTapDown: enabled ? (_) => setState(() => _pressed = true) : null,
      onTapUp: enabled ? (_) => setState(() => _pressed = false) : null,
      onTapCancel: enabled ? () => setState(() => _pressed = false) : null,
      onTap: enabled ? widget.onPressed : null,
      child: AnimatedScale(
        scale: (_pressed && enabled) ? 0.965 : 1.0,
        duration: disableAnimations
            ? Duration.zero
            : const Duration(milliseconds: 110),
        curve: Curves.easeOutCubic,
        child: AnimatedOpacity(
          opacity: enabled ? 1.0 : 0.55,
          duration: const Duration(milliseconds: 140),
          child: AnimatedBuilder(
            animation: _controller,
            builder: (context, child) {
              return DecoratedBox(
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(9999),
                  boxShadow: [
                    BoxShadow(
                      color: p.shadowColor,
                      offset: const Offset(0, 8),
                      blurRadius: 18,
                      spreadRadius: -4,
                    ),
                  ],
                ),
                child: CustomPaint(
                  foregroundPainter: _SpecularConicRimPainter(
                    angleRadians: _controller.value * 2 * math.pi,
                    borderRadius: 9999,
                  ),
                  child: child,
                ),
              );
            },
            child: Container(
              width: widget.expanded ? double.infinity : null,
              padding: widget.padding,
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(9999),
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: [p.primaryPillStart, p.primaryPillEnd],
                ),
              ),
              child: innerContent,
            ),
          ),
        ),
      ),
    );
  }
}

/// Circular specular-rimmed orb button (used for floating `+` and Send CTA).
class SpecularOrbButton extends StatefulWidget {
  const SpecularOrbButton({
    required this.icon,
    required this.onPressed,
    this.size = 46,
    this.iconSize = 20,
    this.semanticLabel,
    super.key,
  });

  final IconData icon;
  final VoidCallback? onPressed;
  final double size;
  final double iconSize;
  final String? semanticLabel;

  @override
  State<SpecularOrbButton> createState() => _SpecularOrbButtonState();
}

class _SpecularOrbButtonState extends State<SpecularOrbButton>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;
  bool _pressed = false;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 7500),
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

  @override
  Widget build(BuildContext context) {
    final p = context.aether;
    final disableAnimations = MediaQuery.disableAnimationsOf(context);
    final enabled = widget.onPressed != null;

    return Semantics(
      button: true,
      enabled: enabled,
      label: widget.semanticLabel,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTapDown: enabled ? (_) => setState(() => _pressed = true) : null,
        onTapUp: enabled ? (_) => setState(() => _pressed = false) : null,
        onTapCancel: enabled ? () => setState(() => _pressed = false) : null,
        onTap: enabled ? widget.onPressed : null,
        child: AnimatedScale(
          scale: (_pressed && enabled) ? 0.965 : 1.0,
          duration: disableAnimations
              ? Duration.zero
              : const Duration(milliseconds: 110),
          curve: Curves.easeOutCubic,
          child: AnimatedOpacity(
            opacity: enabled ? 1.0 : 0.45,
            duration: const Duration(milliseconds: 140),
            child: AnimatedBuilder(
              animation: _controller,
              builder: (context, child) {
                return DecoratedBox(
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    boxShadow: [
                      BoxShadow(
                        color: p.shadowColor,
                        offset: const Offset(0, 8),
                        blurRadius: 18,
                        spreadRadius: -3,
                      ),
                    ],
                  ),
                  child: CustomPaint(
                    foregroundPainter: _SpecularConicRimPainter(
                      angleRadians: _controller.value * 2 * math.pi,
                      borderRadius: widget.size / 2,
                    ),
                    child: child,
                  ),
                );
              },
              child: Container(
                width: widget.size,
                height: widget.size,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: [p.primaryPillStart, p.primaryPillEnd],
                  ),
                ),
                child: Icon(
                  widget.icon,
                  size: widget.iconSize,
                  color: p.primaryPillText,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _SpecularConicRimPainter extends CustomPainter {
  const _SpecularConicRimPainter({
    required this.angleRadians,
    required this.borderRadius,
  });

  final double angleRadians;
  final double borderRadius;

  static const _rimColors = [
    Color(0x1AFFFFFF), // rgba(255,255,255,0.10)
    Color(0xF0E2EEFF), // rgba(226,238,255,0.94)
    Color(0xFFFFFFFF), // #FFFFFF
    Color(0x8CB0D2FF), // rgba(176,210,255,0.55)
    Color(0x0FFFFFFF), // rgba(255,255,255,0.06)
    Color(0x1AFFFFFF),
  ];

  static const _rimStops = [0.0, 0.16, 0.24, 0.38, 0.65, 1.0];

  @override
  void paint(Canvas canvas, Size size) {
    final rect = Offset.zero & size;
    final radius = borderRadius > size.shortestSide / 2
        ? size.shortestSide / 2
        : borderRadius;
    final outerRRect = RRect.fromRectAndRadius(
      rect.deflate(0.625),
      Radius.circular(radius),
    );

    final rimPaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.25
      ..shader = SweepGradient(
        colors: _rimColors,
        stops: _rimStops,
        transform: GradientRotation(angleRadians),
      ).createShader(rect);

    canvas.drawRRect(outerRRect, rimPaint);

    // Subtle top inner highlight for liquid-glass lens depth.
    final innerRect = rect.deflate(1.75);
    final innerRRect = RRect.fromRectAndRadius(
      innerRect,
      Radius.circular(math.max(0, radius - 1.2)),
    );
    final innerHighlight = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 0.8
      ..shader = const LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        colors: [
          Color(0x38FFFFFF),
          Color(0x00FFFFFF),
        ],
        stops: [0.0, 0.42],
      ).createShader(innerRect);

    canvas.drawRRect(innerRRect, innerHighlight);
  }

  @override
  bool shouldRepaint(covariant _SpecularConicRimPainter oldDelegate) {
    return oldDelegate.angleRadians != angleRadians ||
        oldDelegate.borderRadius != borderRadius;
  }
}
