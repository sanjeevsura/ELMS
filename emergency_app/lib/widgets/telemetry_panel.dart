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
    final speedStr = corridor.active
        ? '${corridor.speedKmh.toStringAsFixed(0)} km/h'
        : '--';
    final calcStr = corridor.calcTimeMs != null
        ? '${corridor.calcTimeMs!.toStringAsFixed(2)} ms'
        : '--';
    final redStr = corridor.alertReductionPct != null
        ? '${corridor.alertReductionPct!.toStringAsFixed(0)}%'
        : '--';

    final nearbySub = corridor.nearbyCount == null
        ? 'STANDBY'
        : (nearbyDelta == 0
              ? 'STEADY'
              : (nearbyDelta > 0
                    ? '+$nearbyDelta ENTERED'
                    : '$nearbyDelta EXITED'));

    final obsCount = corridor.obstructingCount;
    final obsSub = obsCount == null
        ? 'STANDBY'
        : (obsCount > 0 ? 'DETECTED' : 'NONE DETECTED');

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
                accent: HudColors.cyan,
                icon: Icons.radar_rounded,
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: _OperationalKpi(
                label: 'OBSTRUCT',
                value: obsCount,
                subLabel: obsSub,
                accent: (obsCount ?? 0) > 0
                    ? HudColors.crimson
                    : HudColors.emerald,
                icon: Icons.warning_amber_rounded,
                severityFraction:
                    (corridor.nearbyCount ?? 0) > 0 && obsCount != null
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
                accent: (instCount ?? 0) > 0
                    ? HudColors.amber
                    : HudColors.slate,
                icon: Icons.notifications_active_outlined,
              ),
            ),
          ],
        ),
        const SizedBox(height: 8),
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
          decoration: BoxDecoration(
            color: HudColors.background.withValues(alpha: 0.85),
            borderRadius: BorderRadius.circular(10),
            border: Border.all(color: HudColors.border),
          ),
          child: Row(
            children: [
              Expanded(
                child: _PerfStat(label: 'SPEED', value: speedStr),
              ),
              Expanded(
                child: _PerfStat(
                  label: 'ENGINE CALC',
                  value: calcStr,
                  color: HudColors.cyan,
                ),
              ),
              Expanded(
                child: _PerfStat(
                  label: 'ALERT RED',
                  value: redStr,
                  color: HudColors.emerald,
                ),
              ),
              SizedBox(
                width: 66,
                height: 28,
                child: corridor.active && calcTimeHistory.length >= 2
                    ? CustomPaint(
                        painter: _LatencySparklinePainter(
                          values: calcTimeHistory,
                        ),
                      )
                    : Center(
                        child: Text(
                          corridor.active ? 'SAMPLING' : '--',
                          style: HudTextStyles.monoSm.copyWith(fontSize: 8.5),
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
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 8),
      decoration: BoxDecoration(
        color: HudColors.background.withValues(alpha: 0.88),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(
          color: (value ?? 0) > 0
              ? accent.withValues(alpha: 0.45)
              : HudColors.border,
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
                  style: HudTextStyles.labelSm.copyWith(fontSize: 9.5),
                ),
              ),
            ],
          ),
          const SizedBox(height: 4),
          if (value == null)
            Text(
              '--',
              style: HudTextStyles.monoLg.copyWith(
                fontSize: 19,
                color: HudColors.textSecondary,
              ),
            )
          else
            TweenAnimationBuilder<int>(
              tween: IntTween(begin: 0, end: value!),
              duration: const Duration(milliseconds: 220),
              builder: (context, animVal, _) => Text(
                '$animVal',
                style: HudTextStyles.monoLg.copyWith(
                  fontSize: 19,
                  color: value! > 0 ? accent : HudColors.textPrimary,
                ),
              ),
            ),
          if (severityFraction != null) ...[
            const SizedBox(height: 3),
            ClipRRect(
              borderRadius: BorderRadius.circular(2),
              child: LinearProgressIndicator(
                value: severityFraction,
                minHeight: 2.5,
                backgroundColor: HudColors.border,
                valueColor: AlwaysStoppedAnimation<Color>(accent),
              ),
            ),
          ],
          const SizedBox(height: 3),
          Text(
            subLabel,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: HudTextStyles.monoSm.copyWith(
              fontSize: 8.5,
              color: HudColors.textSecondary,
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
    this.color = HudColors.textPrimary,
  });

  final String label;
  final String value;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(label, style: HudTextStyles.labelSm.copyWith(fontSize: 8.5)),
        const SizedBox(height: 1),
        Text(
          value,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: HudTextStyles.monoMd.copyWith(color: color, fontSize: 12.5),
        ),
      ],
    );
  }
}

class _LatencySparklinePainter extends CustomPainter {
  _LatencySparklinePainter({required this.values});
  final List<double> values;

  @override
  void paint(Canvas canvas, Size size) {
    if (values.length < 2) return;
    final maxV = math.max(values.reduce(math.max), 0.5);
    final minV = math.min(values.reduce(math.min), 0.0);
    final span = math.max(maxV - minV, 0.25);

    final path = Path();
    for (var i = 0; i < values.length; i++) {
      final x = (i / (values.length - 1)) * size.width;
      final norm = ((values[i] - minV) / span).clamp(0.0, 1.0);
      final y = size.height - 3 - norm * (size.height - 6);
      if (i == 0) {
        path.moveTo(x, y);
      } else {
        path.lineTo(x, y);
      }
    }

    canvas.drawPath(
      path,
      Paint()
        ..color = HudColors.cyan
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.6
        ..strokeCap = StrokeCap.round
        ..strokeJoin = StrokeJoin.round,
    );
  }

  @override
  bool shouldRepaint(covariant _LatencySparklinePainter oldDelegate) =>
      oldDelegate.values.length != values.length ||
      oldDelegate.values.last != values.last;
}
