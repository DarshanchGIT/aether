import 'dart:ui';

import 'package:flutter/material.dart';

import '../theme/aether_theme.dart';

/// Atmospheric gradient canvas matching DESIGN.md (`#0B0C10` / `#F3F5F8` + soft top radial wash).
class AetherCanvasBackground extends StatelessWidget {
  const AetherCanvasBackground({required this.child, super.key});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    final p = context.aether;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: p.canvasBase,
        gradient: RadialGradient(
          center: const Alignment(0, -1.05),
          radius: 1.25,
          colors: [p.atmosphericWash, p.canvasBase.withValues(alpha: 0.0)],
          stops: const [0.0, 0.58],
        ),
      ),
      child: child,
    );
  }
}

/// Frosted Liquid Glass container with directional specular rim and neutral downward elevation.
class LiquidGlassSurface extends StatelessWidget {
  const LiquidGlassSurface({
    required this.child,
    this.borderRadius = 24.0,
    this.padding,
    this.blurSigma = 24.0,
    this.fillGradient,
    super.key,
  });

  final Widget child;
  final double borderRadius;
  final EdgeInsetsGeometry? padding;
  final double blurSigma;
  final Gradient? fillGradient;

  @override
  Widget build(BuildContext context) {
    final p = context.aether;
    final radius = BorderRadius.circular(borderRadius);

    return DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: radius,
        boxShadow: [
          BoxShadow(
            color: p.shadowColor,
            offset: const Offset(0, 10),
            blurRadius: 24,
            spreadRadius: -4,
          ),
        ],
      ),
      child: ClipRRect(
        borderRadius: radius,
        child: BackdropFilter(
          filter: ImageFilter.blur(sigmaX: blurSigma, sigmaY: blurSigma),
          child: CustomPaint(
            painter: _DirectionalRimPainter(
              borderRadius: borderRadius,
              topLeftColor: p.glassRimTopLeft,
              midColor: p.glassRimMid,
              bottomRightColor: p.glassRimBottomRight,
            ),
            child: Container(
              padding: padding,
              decoration: BoxDecoration(
                borderRadius: radius,
                gradient:
                    fillGradient ??
                    LinearGradient(
                      begin: Alignment.topLeft,
                      end: Alignment.bottomRight,
                      colors: [p.glassStart, p.glassEnd],
                    ),
              ),
              child: child,
            ),
          ),
        ),
      ),
    );
  }
}

/// Full-pill frosted Liquid Glass surface (`borderRadius: 9999`).
class LiquidGlassPill extends StatelessWidget {
  const LiquidGlassPill({
    required this.child,
    this.padding,
    this.onTap,
    this.blurSigma = 24.0,
    super.key,
  });

  final Widget child;
  final EdgeInsetsGeometry? padding;
  final VoidCallback? onTap;
  final double blurSigma;

  @override
  Widget build(BuildContext context) {
    final surface = LiquidGlassSurface(
      borderRadius: 9999,
      padding: padding,
      blurSigma: blurSigma,
      child: child,
    );
    if (onTap == null) return surface;
    return _TactilePressWrapper(onTap: onTap, child: surface);
  }
}

/// Quiet secondary frosted pill button (`rgba(255,255,255,0.045)` in dark, subtle rim).
class QuietGlassPill extends StatelessWidget {
  const QuietGlassPill({
    required this.child,
    this.onTap,
    this.padding = const EdgeInsets.symmetric(horizontal: 16, vertical: 11),
    this.selected = false,
    super.key,
  });

  final Widget child;
  final VoidCallback? onTap;
  final EdgeInsetsGeometry padding;
  final bool selected;

  @override
  Widget build(BuildContext context) {
    final p = context.aether;
    const radius = 9999.0;
    final fillColor = selected
        ? (p.isDark
              ? const Color(0x22FFFFFF)
              : const Color(0xFFFFFFFF))
        : p.secondaryPillFill;

    final content = CustomPaint(
      painter: _DirectionalRimPainter(
        borderRadius: radius,
        topLeftColor: selected ? p.accent.withValues(alpha: 0.65) : p.secondaryPillRimStart,
        midColor: p.glassRimMid,
        bottomRightColor: selected
            ? p.accent.withValues(alpha: 0.28)
            : p.secondaryPillRimEnd,
      ),
      child: Container(
        padding: padding,
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(radius),
          color: fillColor,
        ),
        child: child,
      ),
    );

    if (onTap == null) return content;
    return _TactilePressWrapper(onTap: onTap, child: content);
  }
}

class _TactilePressWrapper extends StatefulWidget {
  const _TactilePressWrapper({required this.child, required this.onTap});

  final Widget child;
  final VoidCallback? onTap;

  @override
  State<_TactilePressWrapper> createState() => _TactilePressWrapperState();
}

class _TactilePressWrapperState extends State<_TactilePressWrapper> {
  bool _pressed = false;

  @override
  Widget build(BuildContext context) {
    final disableAnim = MediaQuery.disableAnimationsOf(context);
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTapDown: (_) => setState(() => _pressed = true),
      onTapUp: (_) => setState(() => _pressed = false),
      onTapCancel: () => setState(() => _pressed = false),
      onTap: widget.onTap,
      child: AnimatedScale(
        scale: _pressed ? 0.965 : 1.0,
        duration: disableAnim
            ? Duration.zero
            : const Duration(milliseconds: 110),
        curve: Curves.easeOutCubic,
        child: widget.child,
      ),
    );
  }
}

class _DirectionalRimPainter extends CustomPainter {
  const _DirectionalRimPainter({
    required this.borderRadius,
    required this.topLeftColor,
    required this.midColor,
    required this.bottomRightColor,
  });

  final double borderRadius;
  final Color topLeftColor;
  final Color midColor;
  final Color bottomRightColor;

  @override
  void paint(Canvas canvas, Size size) {
    final rect = Offset.zero & size;
    final effectiveRadius = borderRadius > size.shortestSide / 2
        ? size.shortestSide / 2
        : borderRadius;
    final rrect = RRect.fromRectAndRadius(
      rect.deflate(0.5),
      Radius.circular(effectiveRadius),
    );

    final paint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.0
      ..shader = LinearGradient(
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
        colors: [topLeftColor, midColor, bottomRightColor],
        stops: const [0.0, 0.48, 1.0],
      ).createShader(rect);

    canvas.drawRRect(rrect, paint);
  }

  @override
  bool shouldRepaint(covariant _DirectionalRimPainter oldDelegate) {
    return oldDelegate.borderRadius != borderRadius ||
        oldDelegate.topLeftColor != topLeftColor ||
        oldDelegate.midColor != midColor ||
        oldDelegate.bottomRightColor != bottomRightColor;
  }
}
