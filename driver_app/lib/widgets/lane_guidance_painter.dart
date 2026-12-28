import 'package:flutter/material.dart';

import '../theme/driver_hud_theme.dart';

class LaneGuidanceWidget extends StatefulWidget {
  const LaneGuidanceWidget({
    super.key,
    required this.action,
    required this.signedLateralOffsetM,
    this.width = 112,
    this.height = 104,
  });

  final String action;
  final double signedLateralOffsetM;
  final double width;
  final double height;

  @override
  State<LaneGuidanceWidget> createState() => _LaneGuidanceWidgetState();
}

class _LaneGuidanceWidgetState extends State<LaneGuidanceWidget>
    with SingleTickerProviderStateMixin {
  late final AnimationController _anim = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 900),
  );

  @override
  void initState() {
    super.initState();
    if (_shouldAnimate(widget.action)) _anim.repeat(reverse: true);
  }

  @override
  void didUpdateWidget(covariant LaneGuidanceWidget oldWidget) {
    super.didUpdateWidget(oldWidget);
    final urgent = _shouldAnimate(widget.action);
    if (urgent && !_anim.isAnimating) {
      _anim.repeat(reverse: true);
    } else if (!urgent && _anim.isAnimating) {
      _anim.stop();
      _anim.reset();
    }
  }

  bool _shouldAnimate(String action) =>
      action == 'MOVE_LEFT_WHEN_SAFE' ||
      action == 'MOVE_RIGHT_WHEN_SAFE' ||
      action == 'SLOW_DOWN_AND_KEEP_CLEAR' ||
      action == 'GENERAL_WARNING';

  @override
  void dispose() {
    _anim.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _anim,
      builder: (context, _) {
        return CustomPaint(
          size: Size(widget.width, widget.height),
          painter: LaneGuidancePainter(
            action: widget.action,
            signedLateralOffsetM: widget.signedLateralOffsetM,
            pulseValue: _anim.value,
          ),
        );
      },
    );
  }
}

class LaneGuidancePainter extends CustomPainter {
  LaneGuidancePainter({
    required this.action,
    required this.signedLateralOffsetM,
    required this.pulseValue,
  });

  final String action;
  final double signedLateralOffsetM;
  final double pulseValue;

  @override
  void paint(Canvas canvas, Size size) {
    final roadRect = RRect.fromRectAndRadius(
      Offset.zero & size,
      const Radius.circular(10),
    );
    final roadPaint = Paint()..color = DriverHudColors.background;
    canvas.drawRRect(roadRect, roadPaint);

    // Highlight active emergency corridor lane (left or center-right depending on offset)
    final accentColor = _colorForAction(action);
    final corridorLeft = size.width * 0.48;
    final corridorRect = Rect.fromLTWH(corridorLeft, 4, size.width * 0.46, size.height - 8);

    if (action != 'NO_ALERT') {
      final corridorPaint = Paint()
        ..color = DriverHudColors.crimson.withValues(alpha: 0.14 + 0.12 * pulseValue);
      canvas.drawRect(corridorRect, corridorPaint);
    }

    // Road border
    final borderPaint = Paint()
      ..color = DriverHudColors.border
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.4;
    canvas.drawRRect(roadRect, borderPaint);

    // Dashed lane divider
    final dashPaint = Paint()
      ..color = DriverHudColors.textSecondary.withValues(alpha: 0.55)
      ..strokeWidth = 2.0;
    final midX = size.width * 0.5;
    for (double y = 8; y < size.height - 8; y += 14) {
      canvas.drawLine(Offset(midX, y), Offset(midX, (y + 7).clamp(0, size.height - 8)), dashPaint);
    }

    // Emergency vehicle icon near bottom of corridor lane when active
    if (action != 'NO_ALERT') {
      final emgRect = RRect.fromRectAndRadius(
        Rect.fromCenter(
          center: Offset(size.width * 0.72, size.height * 0.78),
          width: 18,
          height: 24,
        ),
        const Radius.circular(4),
      );
      canvas.drawRRect(emgRect, Paint()..color = DriverHudColors.crimson);
    }

    // Driver vehicle position
    final driverX = action == 'STAY_IN_LANE'
        ? (signedLateralOffsetM < 0 ? size.width * 0.27 : size.width * 0.73)
        : size.width * 0.50;
    final driverCenter = Offset(driverX, size.height * 0.36);

    final driverRect = RRect.fromRectAndRadius(
      Rect.fromCenter(center: driverCenter, width: 20, height: 28),
      const Radius.circular(5),
    );
    canvas.drawRRect(driverRect, Paint()..color = DriverHudColors.indigo);
    canvas.drawRRect(
      driverRect,
      Paint()
        ..color = Colors.white.withValues(alpha: 0.8)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.2,
    );

    // Maneuver arrow
    final arrowPaint = Paint()
      ..color = accentColor
      ..strokeWidth = 3.0
      ..strokeCap = StrokeCap.round
      ..style = PaintingStyle.stroke;

    final shift = pulseValue * 5.0;
    if (action == 'MOVE_LEFT_WHEN_SAFE') {
      final start = Offset(driverCenter.dx - 10, driverCenter.dy);
      final end = Offset(14 - shift * 0.5, driverCenter.dy);
      _drawArrow(canvas, start, end, arrowPaint);
    } else if (action == 'MOVE_RIGHT_WHEN_SAFE') {
      final start = Offset(driverCenter.dx + 10, driverCenter.dy);
      final end = Offset(size.width - 14 + shift * 0.5, driverCenter.dy);
      _drawArrow(canvas, start, end, arrowPaint);
    } else if (action == 'STAY_IN_LANE' || action == 'NO_ALERT') {
      final start = Offset(driverCenter.dx, driverCenter.dy - 14);
      final end = Offset(driverCenter.dx, 10);
      _drawArrow(canvas, start, end, arrowPaint);
    } else if (action == 'SLOW_DOWN_AND_KEEP_CLEAR' || action == 'GENERAL_WARNING') {
      // Stop / caution bar above driver vehicle
      canvas.drawLine(
        Offset(driverCenter.dx - 16, driverCenter.dy - 18),
        Offset(driverCenter.dx + 16, driverCenter.dy - 18),
        arrowPaint..strokeWidth = 4.0,
      );
    }
  }

  void _drawArrow(Canvas canvas, Offset start, Offset end, Paint paint) {
    canvas.drawLine(start, end, paint);
    final dir = (end - start);
    final len = dir.distance;
    if (len < 1e-3) return;
    final ux = dir.dx / len;
    final uy = dir.dy / len;
    const headLen = 7.0;
    final p1 = Offset(end.dx - headLen * (ux - uy * 0.7), end.dy - headLen * (uy + ux * 0.7));
    final p2 = Offset(end.dx - headLen * (ux + uy * 0.7), end.dy - headLen * (uy - ux * 0.7));
    canvas.drawLine(end, p1, paint);
    canvas.drawLine(end, p2, paint);
  }

  static Color _colorForAction(String action) {
    switch (action) {
      case 'NO_ALERT':
        return DriverHudColors.emerald;
      case 'STAY_IN_LANE':
        return DriverHudColors.amber;
      default:
        return DriverHudColors.crimson;
    }
  }

  @override
  bool shouldRepaint(covariant LaneGuidancePainter oldDelegate) =>
      oldDelegate.action != action ||
      oldDelegate.signedLateralOffsetM != signedLateralOffsetM ||
      oldDelegate.pulseValue != pulseValue;
}
