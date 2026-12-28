import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../core/theme/hud_theme.dart';
import '../models/elms_models.dart';

class TelemetryPanel extends StatelessWidget {
  const TelemetryPanel({
    super.key,
    required this.corridor,
    required this.nearbyDelta,
    required this.resolvedObstructions,
    required this.acknowledgedCount,
    required this.pendingAckCount,
    required this.calcTimeHistory,
  });

  final CorridorState corridor;
  final int nearbyDelta;
  final int resolvedObstructions;
  final int acknowledgedCount;
  final int pendingAckCount;
  final List<double> calcTimeHistory;

  @override
  Widget build(BuildContext context) {
    final p = ElmsPalette.of(context);
    final speedStr = corridor.active ? '${corridor.speedKmh.toStringAsFixed(0)} km/h' : '--';
    final calcStr = corridor.calcTimeMs != null ? '${corridor.calcTimeMs!.toStringAsFixed(2)} ms' : '--';
    final redStr = corridor.alertReductionPct != null ? '${corridor.alertReductionPct!.toStringAsFixed(0)}%' : '--';

    final nearbySub = corridor.nearbyCount == null
        ? 'STANDBY'
        : (nearbyDelta == 0
            ? 'STEADY'
            : (nearbyDelta > 0 ? '+$nearbyDelta ENTERED' : '$nearbyDelta EXITED'));

    final obsCount = corridor.obstructingCount;
    final obsSub = obsCount == null
        ? 'STANDBY'
        : (obsCount > 0
            ? 'ACTIVE · $resolvedObstructions CLR'
            : (resolvedObstructions > 0 ? '$resolvedObstructions RESOLVED' : 'CORRIDOR CLEAR'));

    final instCount = corridor.instructedCount;
    final instSub = instCount == null
        ? 'STANDBY'
        : '$acknowledgedCount ACK · $pendingAckCount PEND';

    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Row(
          children: [
            Expanded(
              child: _OperationalKpi(
                label: 'NEARBY',
                value: corridor.nearbyCount,
                subLabel: nearbySub,
                accent: p.teal,
                icon: Icons.radar_rounded,
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: _OperationalKpi(
                label: 'OBSTRUCT',
                value: obsCount,
                subLabel: obsSub,
                accent: (obsCount ?? 0) > 0 ? p.red : p.emerald,
                icon: Icons.warning_amber_rounded,
                severityFraction: (corridor.nearbyCount ?? 0) > 0 && obsCount != null
                    ? (obsCount / corridor.nearbyCount!).clamp(0.0, 1.0)
                    : 0.0,
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: _OperationalKpi(
                label: 'INSTRUCTED',
                value: instCount,
                subLabel: instSub,
                accent: (instCount ?? 0) > 0 ? p.amber : p.textSecondary,
                icon: Icons.notifications_active_outlined,
              ),
            ),
          ],
        ),
        const SizedBox(height: 8),
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
          decoration: BoxDecoration(
            color: p.surfaceSubtle,
            borderRadius: BorderRadius.circular(10),
            border: Border.all(color: p.border),
          ),
          child: Row(
            children: [
              Expanded(child: _PerfStat(label: 'SPEED', value: speedStr)),
              Expanded(child: _PerfStat(label: 'ENGINE CALC', value: calcStr, color: p.teal)),
              Expanded(child: _PerfStat(label: 'ALERT RED', value: redStr, color: p.emerald)),
              SizedBox(
                width: 66,
                height: 28,
                child: calcTimeHistory.length >= 2
                    ? CustomPaint(
                        painter: _LatencySparklinePainter(values: calcTimeHistory, lineColor: p.teal),
                      )
                    : Center(
                        child: Text(
                          corridor.active ? 'SAMPLING' : '--',
                          style: TextStyle(
                            color: p.textSecondary,
                            fontSize: 9,
                            fontFeatures: const [FontFeature.tabularFigures()],
                          ),
                        ),
                      ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _OperationalKpi extends StatelessWidget {
  const _OperationalKpi({
    required this.label,
    required this.value,
    required this.subLabel,
    required this.accent,
    required this.icon,
    this.severityFraction,
  });

  final String label;
  final int? value;
  final String subLabel;
  final Color accent;
  final IconData icon;
  final double? severityFraction;

  @override
  Widget build(BuildContext context) {
    final p = ElmsPalette.of(context);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 8),
      decoration: BoxDecoration(
        color: p.surfaceSubtle,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(
          color: (value ?? 0) > 0 ? accent.withValues(alpha: 0.45) : p.border,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              Icon(icon, size: 12, color: accent),
              const SizedBox(width: 4),
              Expanded(
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: p.textSecondary,
                    fontSize: 9.5,
                    fontWeight: FontWeight.w700,
                    letterSpacing: 0.6,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 3),
          Text(
            value == null ? '--' : '$value',
            style: TextStyle(
              color: value == null ? p.textSecondary : (value! > 0 ? accent : p.textPrimary),
              fontSize: 19,
              fontWeight: FontWeight.w800,
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          ),
          if (severityFraction != null) ...[
            const SizedBox(height: 3),
            ClipRRect(
              borderRadius: BorderRadius.circular(2),
              child: LinearProgressIndicator(
                value: severityFraction,
                minHeight: 3,
                backgroundColor: p.border,
                valueColor: AlwaysStoppedAnimation<Color>(accent),
              ),
            ),
          ],
          const SizedBox(height: 3),
          Text(
            subLabel,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              color: p.textSecondary,
              fontSize: 9,
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          ),
        ],
      ),
    );
  }
}

class _PerfStat extends StatelessWidget {
  const _PerfStat({
    required this.label,
    required this.value,
    this.color,
  });

  final String label;
  final String value;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final p = ElmsPalette.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          label,
          style: TextStyle(
            color: p.textSecondary,
            fontSize: 9,
            fontWeight: FontWeight.w700,
            letterSpacing: 0.5,
          ),
        ),
        const SizedBox(height: 1),
        Text(
          value,
          style: TextStyle(
            color: color ?? p.textPrimary,
            fontSize: 12,
            fontWeight: FontWeight.w800,
            fontFeatures: const [FontFeature.tabularFigures()],
          ),
        ),
      ],
    );
  }
}

class _LatencySparklinePainter extends CustomPainter {
  _LatencySparklinePainter({required this.values, required this.lineColor});

  final List<double> values;
  final Color lineColor;

  @override
  void paint(Canvas canvas, Size size) {
    if (values.length < 2) return;
    final minV = values.reduce(math.min);
    final maxV = math.max(values.reduce(math.max), minV + 0.2);

    final path = Path();
    for (var i = 0; i < values.length; i++) {
      final x = (i / (values.length - 1)) * size.width;
      final norm = (values[i] - minV) / (maxV - minV);
      final y = size.height - norm * (size.height - 4) - 2;
      if (i == 0) {
        path.moveTo(x, y);
      } else {
        path.lineTo(x, y);
      }
    }

    final strokePaint = Paint()
      ..color = lineColor
      ..strokeWidth = 1.8
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round;
    canvas.drawPath(path, strokePaint);
  }

  @override
  bool shouldRepaint(covariant _LatencySparklinePainter oldDelegate) =>
      oldDelegate.values != values;
}
