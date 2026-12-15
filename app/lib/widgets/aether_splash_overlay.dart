import 'package:flutter/material.dart';

import '../theme/aether_theme.dart';
import 'liquid_glass_surface.dart';

/// Brief (~820ms) Liquid Glass startup overlay that unmounts cleanly after completion.
class AetherSplashOverlay extends StatefulWidget {
  const AetherSplashOverlay({super.key});

  @override
  State<AetherSplashOverlay> createState() => _AetherSplashOverlayState();
}

class _AetherSplashOverlayState extends State<AetherSplashOverlay>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;
  bool _dismissed = false;
  bool _started = false;

  late final Animation<double> _logoLift;
  late final Animation<double> _logoScale;
  late final Animation<double> _logoOpacity;
  late final Animation<double> _sheenProgress;
  late final Animation<double> _wordmarkOpacity;
  late final Animation<double> _wordmarkLift;
  late final Animation<double> _exitOpacity;
  late final Animation<double> _exitScale;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 820),
    );

    _logoLift = Tween<double>(begin: 14, end: 0).animate(
      CurvedAnimation(
        parent: _controller,
        curve: const Interval(0.0, 0.52, curve: Curves.easeOutExpo),
      ),
    );
    _logoScale = Tween<double>(begin: 0.90, end: 1.0).animate(
      CurvedAnimation(
        parent: _controller,
        curve: const Interval(0.0, 0.52, curve: Curves.easeOutExpo),
      ),
    );
    _logoOpacity = Tween<double>(begin: 0.0, end: 1.0).animate(
      CurvedAnimation(
        parent: _controller,
        curve: const Interval(0.0, 0.30, curve: Curves.easeOut),
      ),
    );
    _sheenProgress = Tween<double>(begin: -1.0, end: 2.0).animate(
      CurvedAnimation(
        parent: _controller,
        curve: const Interval(0.14, 0.64, curve: Curves.easeInOutCubic),
      ),
    );
    _wordmarkOpacity = Tween<double>(begin: 0.0, end: 1.0).animate(
      CurvedAnimation(
        parent: _controller,
        curve: const Interval(0.18, 0.52, curve: Curves.easeOutCubic),
      ),
    );
    _wordmarkLift = Tween<double>(begin: 6, end: 0).animate(
      CurvedAnimation(
        parent: _controller,
        curve: const Interval(0.18, 0.52, curve: Curves.easeOutCubic),
      ),
    );
    _exitOpacity = Tween<double>(begin: 1.0, end: 0.0).animate(
      CurvedAnimation(
        parent: _controller,
        curve: const Interval(0.74, 1.0, curve: Curves.easeInCubic),
      ),
    );
    _exitScale = Tween<double>(begin: 1.0, end: 1.03).animate(
      CurvedAnimation(
        parent: _controller,
        curve: const Interval(0.74, 1.0, curve: Curves.easeInCubic),
      ),
    );

    _controller.addStatusListener((status) {
      if (status == AnimationStatus.completed && mounted) {
        setState(() => _dismissed = true);
      }
    });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_dismissed) return;
    if (MediaQuery.disableAnimationsOf(context)) {
      _dismissed = true;
      _controller.stop();
      return;
    }
    if (!_started) {
      _started = true;
      _controller.forward();
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (_dismissed) return const SizedBox.shrink();

    final p = context.aether;

    return IgnorePointer(
      ignoring: false,
      child: SizedBox.expand(
        child: AnimatedBuilder(
          animation: _controller,
          builder: (context, child) {
            return Opacity(
              opacity: _exitOpacity.value,
              child: Transform.scale(
                scale: _exitScale.value,
                child: ColoredBox(
                  color: p.canvasBase,
                  child: AetherCanvasBackground(
                    child: Center(
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Opacity(
                            opacity: _logoOpacity.value,
                            child: Transform.translate(
                              offset: Offset(0, _logoLift.value),
                              child: Transform.scale(
                                scale: _logoScale.value,
                                child: DecoratedBox(
                                  decoration: BoxDecoration(
                                    borderRadius: BorderRadius.circular(22),
                                    boxShadow: [
                                      BoxShadow(
                                        color: p.shadowColor,
                                        offset: const Offset(0, 12),
                                        blurRadius: 24,
                                        spreadRadius: -4,
                                      ),
                                    ],
                                  ),
                                  child: ClipRRect(
                                    borderRadius: BorderRadius.circular(22),
                                    child: SizedBox(
                                      width: 88,
                                      height: 88,
                                      child: Stack(
                                        fit: StackFit.expand,
                                        children: [
                                          Image.asset(
                                            'assets/brand/aether_logo.png',
                                            width: 88,
                                            height: 88,
                                            fit: BoxFit.cover,
                                            filterQuality: FilterQuality.medium,
                                            excludeFromSemantics: true,
                                          ),
                                          CustomPaint(
                                            painter: _DiagonalSheenPainter(
                                              progress: _sheenProgress.value,
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          ),
                          const SizedBox(height: 16),
                          Opacity(
                            opacity: _wordmarkOpacity.value,
                            child: Transform.translate(
                              offset: Offset(0, _wordmarkLift.value),
                              child: Text(
                                'Aether',
                                style: TextStyle(
                                  fontFamily: AetherTypography.sansFamily,
                                  fontSize: 21,
                                  fontWeight: FontWeight.w500,
                                  letterSpacing: 21 * -0.03,
                                  height: 1.15,
                                  color: p.textPrimary,
                                  decoration: TextDecoration.none,
                                ),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            );
          },
        ),
      ),
    );
  }
}

class _DiagonalSheenPainter extends CustomPainter {
  const _DiagonalSheenPainter({required this.progress});

  final double progress;

  @override
  void paint(Canvas canvas, Size size) {
    if (progress <= -0.95 || progress >= 1.95) return;

    final center = progress * (size.width + size.height) * 0.5;
    final bandWidth = size.width * 0.42;

    final paint = Paint()
      ..shader = LinearGradient(
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
        colors: const [
          Color(0x00FFFFFF),
          Color(0x48FFFFFF),
          Color(0x00FFFFFF),
        ],
        stops: const [0.0, 0.5, 1.0],
      ).createShader(
        Rect.fromLTWH(
          center - bandWidth,
          center - bandWidth,
          bandWidth * 2,
          bandWidth * 2,
        ),
      );

    canvas.drawRect(Offset.zero & size, paint);
  }

  @override
  bool shouldRepaint(covariant _DiagonalSheenPainter oldDelegate) {
    return oldDelegate.progress != progress;
  }
}
