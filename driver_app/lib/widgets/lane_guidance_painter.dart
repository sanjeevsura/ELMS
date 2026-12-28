import 'package:flutter/material.dart';

import '../theme/driver_hud_theme.dart';

class LaneGuidanceWidget extends StatefulWidget {
  const LaneGuidanceWidget({
    super.key,
    required this.action,
    required this.signedLateralOffsetM,
    this.width = 112,
    this.height = 104,
    this.reducedMotion = false,
  });

  final String action;
  final double signedLateralOffsetM;
  final double width;
  final double height;
  final bool reducedMotion;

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
      !widget.reducedMotion &&
      (action == 'MOVE_LEFT_WHEN_SAFE' ||
          action == 'MOVE_RIGHT_WHEN_SAFE' ||
          action == 'SLOW_DOWN_AND_KEEP_CLEAR' ||
          action == 'GENERAL_WARNING');

  @override
  void dispose() {
    _anim.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final p = DriverPalette.of(context);
    final disableAnim = widget.reducedMotion || (MediaQuery.maybeDisableAnimationsOf(context) == true);
    return AnimatedBuilder(
      animation: _anim,
      builder: (context, _) {
        return CustomPaint(
          size: Size(widget.width, widget.height),
          painter: LaneGuidancePainter(
            action: widget.action,
            signedLateralOffsetM: widget.signedLateralOffsetM,
            pulseValue: disableAnim ? 0.0 : _anim.value,
            palette: p,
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
    this.palette = DriverPalette.day,
  });

  final String action;
  final double signedLateralOffsetM;
  final double pulseValue;
  final DriverPalette palette;

  @override
  void paint(Canvas canvas, Size size) {
    final roadRect = RRect.fromRectAndRadius(
      Offset.zero & size,
      const Radius.circular(10),
    );
    canvas.drawRRect(roadRect, Paint()..color = palette.surface);

    final accentColor = _colorForAction(action, palette);
    final corridorLeft = size.width * 0.48;
    final corridorRect = Rect.fromLTWH(corridorLeft, 4, size.width * 0.46, size.height - 8);

    if (action != 'NO_ALERT') {
      final corridorPaint = Paint()
        ..color = palette.red.withValues(alpha: 0.12 + 0.08 * pulseValue);
      canvas.drawRect(corridorRect, corridorPaint);
    }

    canvas.drawRRect(
      roadRect,
      Paint()
        ..color = palette.border
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.4,
    );

    final dashPaint = Paint()
      ..color = palette.textSecondary.withValues(alpha: 0.5)
      ..strokeWidth = 2.0;
    final midX = size.width * 0.5;
    for (double y = 8; y < size.height - 8; y += 14) {
      canvas.drawLine(Offset(midX, y), Offset(midX, (y + 7).clamp(0, size.height - 8)), dashPaint);
    }

    if (action != 'NO_ALERT') {
      final emgRect = RRect.fromRectAndRadius(
        Rect.fromCenter(
          center: Offset(size.width * 0.72, size.height * 0.78),
          width: 16,
          height: 22,
        ),
        const Radius.circular(4),
      );
      canvas.drawRRect(emgRect, Paint()..color = palette.red);
    }

    final driverX = action == 'STAY_IN_LANE'
        ? (signedLateralOffsetM < 0 ? size.width * 0.27 : size.width * 0.73)
        : size.width * 0.50;
    final driverCenter = Offset(driverX, size.height * 0.36);

    final driverRect = RRect.fromRectAndRadius(
      Rect.fromCenter(center: driverCenter, width: 18, height: 24),
      const Radius.circular(5),
    );
    canvas.drawRRect(driverRect, Paint()..color = palette.teal);

    final arrowPaint = Paint()
      ..color = accentColor
      ..strokeWidth = 3.0
      ..strokeCap = StrokeCap.round
      ..style = PaintingStyle.stroke;

    final shift = pulseValue * 4.0;
    if (action == 'MOVE_LEFT_WHEN_SAFE') {
      _drawArrow(canvas, Offset(driverCenter.dx - 10, driverCenter.dy),
          Offset(12 - shift * 0.4, driverCenter.dy), arrowPaint);
    } else if (action == 'MOVE_RIGHT_WHEN_SAFE') {
      _drawArrow(canvas, Offset(driverCenter.dx + 10, driverCenter.dy),
          Offset(size.width - 12 + shift * 0.4, driverCenter.dy), arrowPaint);
    } else if (action == 'STAY_IN_LANE' || action == 'NO_ALERT') {
      _drawArrow(canvas, Offset(driverCenter.dx, driverCenter.dy - 12),
          Offset(driverCenter.dx, 10), arrowPaint);
    } else {
      canvas.drawLine(
        Offset(driverCenter.dx - 14, driverCenter.dy - 16),
        Offset(driverCenter.dx + 14, driverCenter.dy - 16),
        arrowPaint..strokeWidth = 3.5,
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
    const headLen = 6.5;
    final p1 = Offset(end.dx - headLen * (ux - uy * 0.7), end.dy - headLen * (uy + ux * 0.7));
    final p2 = Offset(end.dx - headLen * (ux + uy * 0.7), end.dy - headLen * (uy - ux * 0.7));
    canvas.drawLine(end, p1, paint);
    canvas.drawLine(end, p2, paint);
  }

  static Color _colorForAction(String action, DriverPalette p) {
    switch (action) {
      case 'NO_ALERT':
        return p.emerald;
      case 'STAY_IN_LANE':
        return p.amber;
      default:
        return p.red;
    }
  }

  @override
  bool shouldRepaint(covariant LaneGuidancePainter oldDelegate) =>
      oldDelegate.action != action ||
      oldDelegate.signedLateralOffsetM != signedLateralOffsetM ||
      oldDelegate.pulseValue != pulseValue ||
      oldDelegate.palette != palette;
}
