import 'dart:math' as math;
import 'package:flutter/material.dart';
import '../theme/app_colors.dart';

/// Staggered fade + gentle upward slide entrance animation.
class FadeSlideIn extends StatefulWidget {
  final Widget child;
  final Duration delay;
  final Duration duration;
  final double offsetY;

  const FadeSlideIn({
    super.key,
    required this.child,
    this.delay = Duration.zero,
    this.duration = const Duration(milliseconds: 480),
    this.offsetY = 18,
  });

  @override
  State<FadeSlideIn> createState() => _FadeSlideInState();
}

class _FadeSlideInState extends State<FadeSlideIn>
    with SingleTickerProviderStateMixin {
  late final AnimationController _ctrl;
  late final Animation<double> _opacity;
  late final Animation<Offset> _slide;

  @override
  void initState() {
    super.initState();
    _ctrl = AnimationController(vsync: this, duration: widget.duration);
    _opacity = CurvedAnimation(parent: _ctrl, curve: Curves.easeOutCubic);
    _slide = Tween<Offset>(
      begin: Offset(0, widget.offsetY / 100),
      end: Offset.zero,
    ).animate(CurvedAnimation(parent: _ctrl, curve: Curves.easeOutCubic));

    if (widget.delay == Duration.zero) {
      _ctrl.forward();
    } else {
      Future.delayed(widget.delay, () {
        if (mounted) _ctrl.forward();
      });
    }
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return FadeTransition(
      opacity: _opacity,
      child: SlideTransition(
        position: _slide,
        child: widget.child,
      ),
    );
  }
}

/// Tactile pressable wrapper that scales down softly on tap.
class BouncyTapCard extends StatefulWidget {
  final Widget child;
  final VoidCallback? onTap;
  final BorderRadius borderRadius;

  const BouncyTapCard({
    super.key,
    required this.child,
    this.onTap,
    this.borderRadius = const BorderRadius.all(Radius.circular(24)),
  });

  @override
  State<BouncyTapCard> createState() => _BouncyTapCardState();
}

class _BouncyTapCardState extends State<BouncyTapCard>
    with SingleTickerProviderStateMixin {
  late final AnimationController _ctrl;
  late final Animation<double> _scale;

  @override
  void initState() {
    super.initState();
    _ctrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 110),
      reverseDuration: const Duration(milliseconds: 180),
    );
    _scale = Tween<double>(begin: 1.0, end: 0.965).animate(
      CurvedAnimation(parent: _ctrl, curve: Curves.easeOut),
    );
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTapDown: (_) => _ctrl.forward(),
      onTapUp: (_) {
        _ctrl.reverse();
        widget.onTap?.call();
      },
      onTapCancel: () => _ctrl.reverse(),
      child: ScaleTransition(
        scale: _scale,
        child: widget.child,
      ),
    );
  }
}

/// Gentle continuous vertical floating animation.
class FloatingBob extends StatefulWidget {
  final Widget child;
  final double amplitude;
  final Duration period;
  final double phaseOffset;

  const FloatingBob({
    super.key,
    required this.child,
    this.amplitude = 5.0,
    this.period = const Duration(milliseconds: 3200),
    this.phaseOffset = 0.0,
  });

  @override
  State<FloatingBob> createState() => _FloatingBobState();
}

class _FloatingBobState extends State<FloatingBob>
    with SingleTickerProviderStateMixin {
  late final AnimationController _ctrl;

  @override
  void initState() {
    super.initState();
    _ctrl = AnimationController(vsync: this, duration: widget.period)..repeat();
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _ctrl,
      builder: (_, child) {
        final dy = math.sin((_ctrl.value * 2 * math.pi) + widget.phaseOffset) *
            widget.amplitude;
        return Transform.translate(offset: Offset(0, dy), child: child);
      },
      child: widget.child,
    );
  }
}

/// Soft drifting cloud & sky gradient backdrop matching the reference theme.
class AnimatedCloudBackdrop extends StatefulWidget {
  final Widget child;
  final double skyHeight;

  const AnimatedCloudBackdrop({
    super.key,
    required this.child,
    this.skyHeight = 260,
  });

  @override
  State<AnimatedCloudBackdrop> createState() => _AnimatedCloudBackdropState();
}

class _AnimatedCloudBackdropState extends State<AnimatedCloudBackdrop>
    with SingleTickerProviderStateMixin {
  late final AnimationController _ctrl;

  @override
  void initState() {
    super.initState();
    _ctrl = AnimationController(
      vsync: this,
      duration: const Duration(seconds: 26),
    )..repeat();
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Stack(
      children: [
        Container(
          decoration: const BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: [
                AppColors.skyLight,
                AppColors.background,
                AppColors.background,
              ],
              stops: [0.0, 0.42, 1.0],
            ),
          ),
        ),
        Positioned(
          top: 0,
          left: 0,
          right: 0,
          height: widget.skyHeight,
          child: IgnorePointer(
            child: AnimatedBuilder(
              animation: _ctrl,
              builder: (_, __) => CustomPaint(
                painter: _DriftingCloudsPainter(progress: _ctrl.value),
              ),
            ),
          ),
        ),
        widget.child,
      ],
    );
  }
}

class _DriftingCloudsPainter extends CustomPainter {
  final double progress;
  _DriftingCloudsPainter({required this.progress});

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = Colors.white.withValues(alpha: 0.65)
      ..style = PaintingStyle.fill;

    final softPaint = Paint()
      ..color = Colors.white.withValues(alpha: 0.38)
      ..style = PaintingStyle.fill;

    final shift1 = math.sin(progress * 2 * math.pi) * 18;
    final shift2 = math.cos(progress * 2 * math.pi) * 14;

    _drawCloud(canvas, Offset(size.width * 0.18 + shift1, size.height * 0.25), 42, paint);
    _drawCloud(canvas, Offset(size.width * 0.78 + shift2, size.height * 0.18), 52, softPaint);
    _drawCloud(canvas, Offset(size.width * 0.52 - shift1 * 0.7, size.height * 0.55), 36, softPaint);
  }

  void _drawCloud(Canvas canvas, Offset center, double r, Paint paint) {
    canvas.drawCircle(center, r * 0.55, paint);
    canvas.drawCircle(center + Offset(-r * 0.45, r * 0.12), r * 0.42, paint);
    canvas.drawCircle(center + Offset(r * 0.48, r * 0.14), r * 0.4, paint);
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        Rect.fromCenter(
          center: center + Offset(0, r * 0.24),
          width: r * 1.65,
          height: r * 0.55,
        ),
        Radius.circular(r * 0.3),
      ),
      paint,
    );
  }

  @override
  bool shouldRepaint(covariant _DriftingCloudsPainter oldDelegate) =>
      oldDelegate.progress != progress;
}
