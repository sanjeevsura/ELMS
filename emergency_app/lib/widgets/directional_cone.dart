import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../core/theme/hud_theme.dart';

class DirectionalCone extends StatelessWidget {
  const DirectionalCone({
    super.key,
    required this.headingDeg,
    this.size = 84,
    this.color = HudColors.cyan,
  });

  final double headingDeg;
  final double size;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return TweenAnimationBuilder<double>(
      tween: Tween<double>(end: headingDeg),
      duration: const Duration(milliseconds: 240),
      builder: (context, angleDeg, _) {
        return Transform.rotate(
          angle: angleDeg * math.pi / 180.0,
          child: CustomPaint(
            size: Size.square(size),
            painter: _ConePainter(color: color),
          ),
        );
      },
    );
  }
}

class _ConePainter extends CustomPainter {
  _ConePainter({required this.color});
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width / 2, size.height / 2);
    final radius = size.width * 0.48;
    const startAngle = -math.pi / 2 - math.pi / 7.5;
    const sweepAngle = math.pi / 3.75;

    final shader = RadialGradient(
      colors: [
        color.withValues(alpha: 0.55),
        color.withValues(alpha: 0.04),
      ],
    ).createShader(Rect.fromCircle(center: center, radius: radius));

    final paint = Paint()
      ..shader = shader
      ..style = PaintingStyle.fill;

    final path = Path()
      ..moveTo(center.dx, center.dy)
      ..arcTo(Rect.fromCircle(center: center, radius: radius), startAngle, sweepAngle, false)
      ..close();
    canvas.drawPath(path, paint);

    // Subtle center heading vector line
    final vecEnd = Offset(center.dx, center.dy - radius * 0.92);
    canvas.drawLine(
      center,
      vecEnd,
      Paint()
        ..color = color.withValues(alpha: 0.75)
        ..strokeWidth = 1.6
        ..strokeCap = StrokeCap.round,
    );
  }

  @override
  bool shouldRepaint(covariant _ConePainter oldDelegate) => oldDelegate.color != color;
}
