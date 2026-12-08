import 'dart:math' as math;
import 'package:flutter/material.dart';
import '../theme/app_colors.dart';

/// Cute animated tangerine buddy avatar matching the reference theme's mascot.
class AnimatedMinimeeMascot extends StatefulWidget {
  final double size;
  final bool showHalo;

  const AnimatedMinimeeMascot({
    super.key,
    this.size = 44,
    this.showHalo = true,
  });

  @override
  State<AnimatedMinimeeMascot> createState() => _AnimatedMinimeeMascotState();
}

class _AnimatedMinimeeMascotState extends State<AnimatedMinimeeMascot>
    with SingleTickerProviderStateMixin {
  late final AnimationController _ctrl;

  @override
  void initState() {
    super.initState();
    _ctrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 3600),
    )..repeat();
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
      builder: (_, __) {
        final pulse = 1.0 + math.sin(_ctrl.value * 2 * math.pi) * 0.04;
        // Brief natural blink near end of cycle
        final isBlinking = _ctrl.value > 0.92 && _ctrl.value < 0.96;
        return SizedBox(
          width: widget.size,
          height: widget.size,
          child: Stack(
            alignment: Alignment.center,
            children: [
              if (widget.showHalo)
                Transform.scale(
                  scale: pulse,
                  child: Container(
                    width: widget.size,
                    height: widget.size,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: AppColors.peachAccent.withValues(alpha: 0.16),
                    ),
                  ),
                ),
              Container(
                width: widget.size * 0.84,
                height: widget.size * 0.84,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  gradient: const LinearGradient(
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                    colors: [Color(0xFFFF964F), AppColors.peachAccent],
                  ),
                  boxShadow: [
                    BoxShadow(
                      color: AppColors.peachAccent.withValues(alpha: 0.28),
                      blurRadius: 10,
                      offset: const Offset(0, 4),
                    ),
                  ],
                ),
                child: CustomPaint(
                  painter: _MascotFacePainter(isBlinking: isBlinking),
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}

class _MascotFacePainter extends CustomPainter {
  final bool isBlinking;
  _MascotFacePainter({required this.isBlinking});

  @override
  void paint(Canvas canvas, Size size) {
    final eyePaint = Paint()
      ..color = const Color(0xFF3A2318)
      ..style = PaintingStyle.fill;

    final linePaint = Paint()
      ..color = const Color(0xFF3A2318)
      ..style = PaintingStyle.stroke
      ..strokeWidth = size.width * 0.065
      ..strokeCap = StrokeCap.round;

    final leftEye = Offset(size.width * 0.35, size.height * 0.43);
    final rightEye = Offset(size.width * 0.65, size.height * 0.43);

    if (isBlinking) {
      canvas.drawLine(
        leftEye + Offset(-size.width * 0.06, 0),
        leftEye + Offset(size.width * 0.06, 0),
        linePaint,
      );
      canvas.drawLine(
        rightEye + Offset(-size.width * 0.06, 0),
        rightEye + Offset(size.width * 0.06, 0),
        linePaint,
      );
    } else {
      final eyeR = size.width * 0.065;
      canvas.drawCircle(leftEye, eyeR, eyePaint);
      canvas.drawCircle(rightEye, eyeR, eyePaint);
      final shine = Paint()..color = Colors.white;
      canvas.drawCircle(leftEye + Offset(-eyeR * 0.3, -eyeR * 0.3), eyeR * 0.35, shine);
      canvas.drawCircle(rightEye + Offset(-eyeR * 0.3, -eyeR * 0.3), eyeR * 0.35, shine);
    }

    // Rosy cheeks
    final cheekPaint = Paint()..color = const Color(0xFFFFB59D).withValues(alpha: 0.75);
    canvas.drawCircle(Offset(size.width * 0.24, size.height * 0.56), size.width * 0.075, cheekPaint);
    canvas.drawCircle(Offset(size.width * 0.76, size.height * 0.56), size.width * 0.075, cheekPaint);

    // Warm smile
    final smileRect = Rect.fromCenter(
      center: Offset(size.width * 0.5, size.height * 0.56),
      width: size.width * 0.28,
      height: size.height * 0.2,
    );
    canvas.drawArc(smileRect, 0.15, math.pi - 0.3, false, linePaint);
  }

  @override
  bool shouldRepaint(covariant _MascotFacePainter oldDelegate) =>
      oldDelegate.isBlinking != isBlinking;
}

/// Delicate swaying botanical line-art for the home header.
class AnimatedBotanicalHeaderArt extends StatefulWidget {
  const AnimatedBotanicalHeaderArt({super.key});

  @override
  State<AnimatedBotanicalHeaderArt> createState() => _AnimatedBotanicalHeaderArtState();
}

class _AnimatedBotanicalHeaderArtState extends State<AnimatedBotanicalHeaderArt>
    with SingleTickerProviderStateMixin {
  late final AnimationController _ctrl;

  @override
  void initState() {
    super.initState();
    _ctrl = AnimationController(
      vsync: this,
      duration: const Duration(seconds: 5),
    )..repeat(reverse: true);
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
      builder: (_, __) {
        final sway = math.sin(_ctrl.value * math.pi) * 0.05;
        return CustomPaint(
          painter: _BotanicalLineArtPainter(sway: sway),
        );
      },
    );
  }
}

class _BotanicalLineArtPainter extends CustomPainter {
  final double sway;
  _BotanicalLineArtPainter({required this.sway});

  @override
  void paint(Canvas canvas, Size size) {
    final stroke = Paint()
      ..color = const Color(0xFF7B6F68).withValues(alpha: 0.45)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.25
      ..strokeCap = StrokeCap.round;

    final wash = Paint()
      ..color = const Color(0xFFF3D5C8).withValues(alpha: 0.45)
      ..style = PaintingStyle.fill;

    // Left botanical stem & leaves
    canvas.save();
    canvas.translate(22, size.height);
    canvas.rotate(sway);
    final leftStem = Path()
      ..moveTo(0, 0)
      ..quadraticBezierTo(10, -45, 28, -82);
    canvas.drawPath(leftStem, stroke);
    _drawLeaf(canvas, const Offset(10, -34), -0.7, 16, stroke, wash);
    _drawLeaf(canvas, const Offset(19, -56), 0.5, 14, stroke, wash);
    _drawLeaf(canvas, const Offset(28, -82), -0.2, 15, stroke, wash);
    canvas.restore();

    // Right botanical stem & flower
    canvas.save();
    canvas.translate(size.width - 26, size.height);
    canvas.rotate(-sway);
    final rightStem = Path()
      ..moveTo(0, 0)
      ..quadraticBezierTo(-12, -48, -24, -86);
    canvas.drawPath(rightStem, stroke);
    _drawLeaf(canvas, const Offset(-10, -36), 0.7, 15, stroke, wash);
    _drawLeaf(canvas, const Offset(-18, -60), -0.6, 13, stroke, wash);
    canvas.drawCircle(const Offset(-24, -86), 9, wash);
    canvas.drawCircle(const Offset(-24, -86), 9, stroke);
    canvas.restore();
  }

  void _drawLeaf(
    Canvas canvas,
    Offset pos,
    double angle,
    double len,
    Paint stroke,
    Paint fill,
  ) {
    canvas.save();
    canvas.translate(pos.dx, pos.dy);
    canvas.rotate(angle);
    final p = Path()
      ..moveTo(0, 0)
      ..quadraticBezierTo(len * 0.5, -len * 0.45, len, 0)
      ..quadraticBezierTo(len * 0.5, len * 0.45, 0, 0);
    canvas.drawPath(p, fill);
    canvas.drawPath(p, stroke);
    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant _BotanicalLineArtPainter oldDelegate) =>
      oldDelegate.sway != sway;
}

enum MindfulMood {
  joyful('Joyful', Color(0xFFFDE68A), Color(0xFF785A14)),
  grateful('Grateful', Color(0xFFFAD2CF), Color(0xFF7D3B3B)),
  calm('Calm', Color(0xFFD5D9DF), Color(0xFF3E4550)),
  stressed('Stressed', Color(0xFFF7A7A3), Color(0xFF7A2828)),
  low('Low', Color(0xFFDCD0EE), Color(0xFF4F3D6B));

  final String label;
  final Color bubbleColor;
  final Color inkColor;
  const MindfulMood(this.label, this.bubbleColor, this.inkColor);
}

/// Speech-bubble mood face icon matching the reference's pastel mood bubbles.
class MoodBubbleIcon extends StatelessWidget {
  final MindfulMood mood;
  final double size;
  final bool selected;

  const MoodBubbleIcon({
    super.key,
    required this.mood,
    this.size = 48,
    this.selected = false,
  });

  @override
  Widget build(BuildContext context) {
    return AnimatedContainer(
      duration: const Duration(milliseconds: 220),
      curve: Curves.easeOutBack,
      width: size,
      height: size,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        boxShadow: selected
            ? [
                BoxShadow(
                  color: mood.bubbleColor.withValues(alpha: 0.65),
                  blurRadius: 12,
                  offset: const Offset(0, 4),
                ),
              ]
            : null,
      ),
      child: CustomPaint(
        painter: _MoodBubblePainter(mood: mood, selected: selected),
      ),
    );
  }
}

class _MoodBubblePainter extends CustomPainter {
  final MindfulMood mood;
  final bool selected;

  _MoodBubblePainter({required this.mood, required this.selected});

  @override
  void paint(Canvas canvas, Size size) {
    final r = size.width * 0.44;
    final center = Offset(size.width * 0.5, size.height * 0.47);

    final bubblePaint = Paint()
      ..color = mood.bubbleColor
      ..style = PaintingStyle.fill;

    // Speech bubble circle + little bottom-left tail
    final path = Path()
      ..addOval(Rect.fromCircle(center: center, radius: r))
      ..moveTo(center.dx - r * 0.55, center.dy + r * 0.65)
      ..lineTo(center.dx - r * 0.85, center.dy + r * 1.05)
      ..lineTo(center.dx - r * 0.15, center.dy + r * 0.85)
      ..close();

    canvas.drawPath(path, bubblePaint);

    if (selected) {
      final border = Paint()
        ..color = mood.inkColor.withValues(alpha: 0.45)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.0;
      canvas.drawCircle(center, r, border);
    }

    final ink = Paint()
      ..color = mood.inkColor
      ..style = PaintingStyle.stroke
      ..strokeWidth = size.width * 0.055
      ..strokeCap = StrokeCap.round;

    final fillInk = Paint()
      ..color = mood.inkColor
      ..style = PaintingStyle.fill;

    final leftEye = Offset(center.dx - r * 0.34, center.dy - r * 0.1);
    final rightEye = Offset(center.dx + r * 0.34, center.dy - r * 0.1);

    switch (mood) {
      case MindfulMood.joyful:
        canvas.drawCircle(leftEye, r * 0.09, fillInk);
        canvas.drawCircle(rightEye, r * 0.09, fillInk);
        canvas.drawArc(
          Rect.fromCenter(center: center + Offset(0, r * 0.12), width: r * 0.6, height: r * 0.42),
          0.1,
          math.pi - 0.2,
          false,
          ink,
        );
        break;
      case MindfulMood.grateful:
        // Cute heart/happy eyes
        canvas.drawArc(
          Rect.fromCenter(center: leftEye, width: r * 0.28, height: r * 0.22),
          math.pi,
          math.pi,
          false,
          ink,
        );
        canvas.drawArc(
          Rect.fromCenter(center: rightEye, width: r * 0.28, height: r * 0.22),
          math.pi,
          math.pi,
          false,
          ink,
        );
        canvas.drawArc(
          Rect.fromCenter(center: center + Offset(0, r * 0.15), width: r * 0.48, height: r * 0.34),
          0.1,
          math.pi - 0.2,
          false,
          ink,
        );
        break;
      case MindfulMood.calm:
        canvas.drawLine(leftEye + Offset(-r * 0.12, 0), leftEye + Offset(r * 0.12, 0), ink);
        canvas.drawLine(rightEye + Offset(-r * 0.12, 0), rightEye + Offset(r * 0.12, 0), ink);
        canvas.drawLine(
          Offset(center.dx - r * 0.22, center.dy + r * 0.24),
          Offset(center.dx + r * 0.22, center.dy + r * 0.22),
          ink,
        );
        break;
      case MindfulMood.stressed:
        // Angled brows + tense mouth
        canvas.drawLine(leftEye + Offset(-r * 0.12, -r * 0.18), leftEye + Offset(r * 0.1, -r * 0.04), ink);
        canvas.drawLine(rightEye + Offset(r * 0.12, -r * 0.18), rightEye + Offset(-r * 0.1, -r * 0.04), ink);
        canvas.drawCircle(leftEye + Offset(0, r * 0.06), r * 0.08, fillInk);
        canvas.drawCircle(rightEye + Offset(0, r * 0.06), r * 0.08, fillInk);
        canvas.drawArc(
          Rect.fromCenter(center: center + Offset(0, r * 0.38), width: r * 0.46, height: r * 0.28),
          math.pi + 0.2,
          math.pi - 0.4,
          false,
          ink,
        );
        break;
      case MindfulMood.low:
        canvas.drawArc(
          Rect.fromCenter(center: leftEye, width: r * 0.24, height: r * 0.18),
          0,
          math.pi,
          false,
          ink,
        );
        canvas.drawArc(
          Rect.fromCenter(center: rightEye, width: r * 0.24, height: r * 0.18),
          0,
          math.pi,
          false,
          ink,
        );
        canvas.drawArc(
          Rect.fromCenter(center: center + Offset(0, r * 0.38), width: r * 0.42, height: r * 0.26),
          math.pi + 0.25,
          math.pi - 0.5,
          false,
          ink,
        );
        break;
    }
  }

  @override
  bool shouldRepaint(covariant _MoodBubblePainter oldDelegate) =>
      oldDelegate.mood != mood || oldDelegate.selected != selected;
}

/// Serene blooming stillness illustration for the Onboarding screen.
class StillnessHeroIllustration extends StatelessWidget {
  final double size;
  const StillnessHeroIllustration({super.key, this.size = 150});

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: size,
      height: size,
      child: CustomPaint(
        painter: _StillnessHeroPainter(),
      ),
    );
  }
}

class _StillnessHeroPainter extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    final cx = size.width / 2;
    final cy = size.height / 2;

    // Warm sunrise halo
    final haloPaint = Paint()
      ..shader = RadialGradient(
        colors: [
          AppColors.peach.withValues(alpha: 0.95),
          AppColors.primaryContainer.withValues(alpha: 0.4),
          Colors.transparent,
        ],
      ).createShader(Rect.fromCircle(center: Offset(cx, cy + 6), radius: size.width * 0.48));
    canvas.drawCircle(Offset(cx, cy + 6), size.width * 0.48, haloPaint);

    // Soft hills at base
    final hill1 = Paint()..color = const Color(0xFFE5D2CA);
    final hill2 = Paint()..color = const Color(0xFFD5E2D8);
    final hillPath1 = Path()
      ..moveTo(cx - size.width * 0.42, cy + size.height * 0.34)
      ..quadraticBezierTo(cx - size.width * 0.18, cy + size.height * 0.14, cx + size.width * 0.08, cy + size.height * 0.34)
      ..close();
    final hillPath2 = Path()
      ..moveTo(cx - size.width * 0.05, cy + size.height * 0.34)
      ..quadraticBezierTo(cx + size.width * 0.22, cy + size.height * 0.17, cx + size.width * 0.44, cy + size.height * 0.34)
      ..close();
    canvas.drawPath(hillPath1, hill1);
    canvas.drawPath(hillPath2, hill2);

    // Botanical blooming stems rising from center
    final stemPaint = Paint()
      ..color = AppColors.accent
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.0
      ..strokeCap = StrokeCap.round;

    canvas.drawPath(
      Path()
        ..moveTo(cx, cy + 10)
        ..quadraticBezierTo(cx - 4, cy - 18, cx, cy - 38),
      stemPaint,
    );
    canvas.drawPath(
      Path()
        ..moveTo(cx, cy + 6)
        ..quadraticBezierTo(cx - 18, cy - 12, cx - 24, cy - 28),
      stemPaint,
    );
    canvas.drawPath(
      Path()
        ..moveTo(cx, cy + 6)
        ..quadraticBezierTo(cx + 18, cy - 12, cx + 24, cy - 28),
      stemPaint,
    );

    // Flowers
    _drawFlower(canvas, Offset(cx, cy - 42), 11, AppColors.primary);
    _drawFlower(canvas, Offset(cx - 25, cy - 31), 8.5, const Color(0xFFF3B178));
    _drawFlower(canvas, Offset(cx + 25, cy - 31), 8.5, const Color(0xFFE29D9F));

    // Serene companion circle / lotus base
    final bodyPaint = Paint()..color = const Color(0xFFF6B28E);
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        Rect.fromCenter(center: Offset(cx, cy + 28), width: 64, height: 32),
        const Radius.circular(18),
      ),
      bodyPaint,
    );
    final headPaint = Paint()..color = const Color(0xFFFFE1CE);
    canvas.drawCircle(Offset(cx, cy + 6), 17, headPaint);

    // Peaceful closed eyes & smile
    final faceInk = Paint()
      ..color = AppColors.textPrimary
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.6
      ..strokeCap = StrokeCap.round;
    canvas.drawArc(Rect.fromCenter(center: Offset(cx - 6, cy + 5), width: 6, height: 4), 0, math.pi, false, faceInk);
    canvas.drawArc(Rect.fromCenter(center: Offset(cx + 6, cy + 5), width: 6, height: 4), 0, math.pi, false, faceInk);
    canvas.drawArc(Rect.fromCenter(center: Offset(cx, cy + 10), width: 8, height: 5), 0.2, math.pi - 0.4, false, faceInk);
  }

  void _drawFlower(Canvas canvas, Offset c, double r, Color petalColor) {
    final petal = Paint()..color = petalColor;
    for (int i = 0; i < 5; i++) {
      final a = (i * 2 * math.pi) / 5;
      canvas.drawCircle(c + Offset(math.cos(a) * r * 0.55, math.sin(a) * r * 0.55), r * 0.45, petal);
    }
    canvas.drawCircle(c, r * 0.35, Paint()..color = const Color(0xFFFEF0C3));
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}

/// Bespoke soft icon badge for the 2x2 Home Space cards.
class SpaceCardIllustration extends StatelessWidget {
  final IconData icon;
  final Color tint;
  final Color bg;

  const SpaceCardIllustration({
    super.key,
    required this.icon,
    required this.tint,
    required this.bg,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 56,
      height: 56,
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(20),
      ),
      child: Stack(
        alignment: Alignment.center,
        children: [
          Positioned(
            top: 8,
            right: 8,
            child: Container(
              width: 10,
              height: 10,
              decoration: BoxDecoration(
                color: tint.withValues(alpha: 0.18),
                shape: BoxShape.circle,
              ),
            ),
          ),
          Icon(icon, color: tint, size: 28),
        ],
      ),
    );
  }
}

/// Cute theme-matched cartoon buddy waving hello for the Personal Assistant chat.
class WavingAssistantBuddyIcon extends StatefulWidget {
  final double size;
  final bool lightOnGradient;

  const WavingAssistantBuddyIcon({
    super.key,
    this.size = 28,
    this.lightOnGradient = false,
  });

  @override
  State<WavingAssistantBuddyIcon> createState() =>
      _WavingAssistantBuddyIconState();
}

class _WavingAssistantBuddyIconState extends State<WavingAssistantBuddyIcon>
    with SingleTickerProviderStateMixin {
  late final AnimationController _ctrl;

  @override
  void initState() {
    super.initState();
    _ctrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 2400),
    )..repeat();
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
      builder: (_, __) {
        final wave = math.sin(_ctrl.value * 4 * math.pi) * 0.28;
        final blink = _ctrl.value > 0.90 && _ctrl.value < 0.95;
        return SizedBox(
          width: widget.size,
          height: widget.size,
          child: CustomPaint(
            painter: _WavingBuddyPainter(
              waveAngle: wave,
              isBlinking: blink,
              lightOnGradient: widget.lightOnGradient,
            ),
          ),
        );
      },
    );
  }
}

class _WavingBuddyPainter extends CustomPainter {
  final double waveAngle;
  final bool isBlinking;
  final bool lightOnGradient;

  _WavingBuddyPainter({
    required this.waveAngle,
    required this.isBlinking,
    required this.lightOnGradient,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width;
    final h = size.height;

    final bodyColor =
        lightOnGradient ? const Color(0xFFFFF8FA) : AppColors.primaryContainer;
    final outlineColor =
        lightOnGradient ? const Color(0xFF9D174D) : AppColors.primaryDark;
    final cheekColor =
        lightOnGradient ? const Color(0xFFF472B6) : AppColors.primary;
    final faceCenter = Offset(w * 0.44, h * 0.56);
    final r = w * 0.34;

    // Cute rounded ears / puffs
    final earPaint = Paint()..color = bodyColor;
    final earBorder = Paint()
      ..color = outlineColor.withValues(alpha: 0.35)
      ..style = PaintingStyle.stroke
      ..strokeWidth = math.max(1.0, w * 0.045);

    for (final dx in [-0.72, 0.72]) {
      final ec = Offset(faceCenter.dx + r * dx, faceCenter.dy - r * 0.72);
      canvas.drawCircle(ec, r * 0.28, earPaint);
      canvas.drawCircle(ec, r * 0.28, earBorder);
    }

    // Main round cartoon head
    canvas.drawCircle(faceCenter, r, Paint()..color = bodyColor);
    canvas.drawCircle(
      faceCenter,
      r,
      Paint()
        ..color = outlineColor.withValues(alpha: 0.4)
        ..style = PaintingStyle.stroke
        ..strokeWidth = math.max(1.1, w * 0.05),
    );

    // Eyes
    final eyePaint = Paint()
      ..color = AppColors.textPrimary
      ..style = PaintingStyle.fill;
    final eyeY = faceCenter.dy - r * 0.12;
    final eyeOffsetX = r * 0.34;
    if (isBlinking) {
      final blinkPaint = Paint()
        ..color = AppColors.textPrimary
        ..style = PaintingStyle.stroke
        ..strokeWidth = math.max(1.2, w * 0.055)
        ..strokeCap = StrokeCap.round;
      for (final sign in [-1.0, 1.0]) {
        final ex = faceCenter.dx + sign * eyeOffsetX;
        canvas.drawLine(
          Offset(ex - r * 0.13, eyeY),
          Offset(ex + r * 0.13, eyeY),
          blinkPaint,
        );
      }
    } else {
      final eyeR = math.max(1.3, r * 0.14);
      for (final sign in [-1.0, 1.0]) {
        final ec = Offset(faceCenter.dx + sign * eyeOffsetX, eyeY);
        canvas.drawCircle(ec, eyeR, eyePaint);
        canvas.drawCircle(
          Offset(ec.dx - eyeR * 0.28, ec.dy - eyeR * 0.3),
          eyeR * 0.36,
          Paint()..color = Colors.white,
        );
      }
    }

    // Rosy cheeks
    final cheekPaint = Paint()..color = cheekColor.withValues(alpha: 0.48);
    canvas.drawOval(
      Rect.fromCenter(
        center: Offset(faceCenter.dx - r * 0.52, faceCenter.dy + r * 0.18),
        width: r * 0.28,
        height: r * 0.17,
      ),
      cheekPaint,
    );
    canvas.drawOval(
      Rect.fromCenter(
        center: Offset(faceCenter.dx + r * 0.52, faceCenter.dy + r * 0.18),
        width: r * 0.28,
        height: r * 0.17,
      ),
      cheekPaint,
    );

    // Happy smile
    final smilePaint = Paint()
      ..color = AppColors.textPrimary
      ..style = PaintingStyle.stroke
      ..strokeWidth = math.max(1.2, w * 0.055)
      ..strokeCap = StrokeCap.round;
    canvas.drawArc(
      Rect.fromCenter(
        center: Offset(faceCenter.dx, faceCenter.dy + r * 0.18),
        width: r * 0.42,
        height: r * 0.32,
      ),
      0.2,
      math.pi - 0.4,
      false,
      smilePaint,
    );

    // Waving cartoon hand saying "Hello!"
    canvas.save();
    final shoulder = Offset(faceCenter.dx + r * 0.88, faceCenter.dy + r * 0.25);
    canvas.translate(shoulder.dx, shoulder.dy);
    canvas.rotate(-0.45 + waveAngle);
    final armPaint = Paint()
      ..color = bodyColor
      ..strokeWidth = math.max(2.2, w * 0.11)
      ..strokeCap = StrokeCap.round;
    final armOutline = Paint()
      ..color = outlineColor.withValues(alpha: 0.45)
      ..strokeWidth = math.max(2.6, w * 0.13)
      ..strokeCap = StrokeCap.round;
    final handTip = Offset(w * 0.08, -h * 0.26);
    canvas.drawLine(Offset.zero, handTip, armOutline);
    canvas.drawLine(Offset.zero, handTip, armPaint);
    canvas.drawCircle(handTip, math.max(1.8, w * 0.08), Paint()..color = bodyColor);
    canvas.drawCircle(
      handTip,
      math.max(1.8, w * 0.08),
      Paint()
        ..color = outlineColor.withValues(alpha: 0.45)
        ..style = PaintingStyle.stroke
        ..strokeWidth = math.max(0.9, w * 0.035),
    );
    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant _WavingBuddyPainter oldDelegate) =>
      oldDelegate.waveAngle != waveAngle ||
      oldDelegate.isBlinking != isBlinking ||
      oldDelegate.lightOnGradient != lightOnGradient;
}
