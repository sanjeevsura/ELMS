import 'package:flutter/material.dart';

import '../theme/driver_hud_theme.dart';

class ObstructionGauge extends StatelessWidget {
  const ObstructionGauge({
    super.key,
    required this.score,
    required this.safetyStatus,
  });

  final double score;
  final String safetyStatus;

  @override
  Widget build(BuildContext context) {
    final p = DriverPalette.of(context);
    final normalized = (score / 100.0).clamp(0.0, 1.0);
    final Color color;
    if (score >= 35.0) {
      color = p.red;
    } else if (score > 0.0) {
      color = p.amber;
    } else {
      color = p.emerald;
    }

    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        SizedBox(
          width: 38,
          height: 38,
          child: Stack(
            alignment: Alignment.center,
            children: [
              CircularProgressIndicator(
                value: normalized,
                strokeWidth: 4.5,
                backgroundColor: p.border,
                valueColor: AlwaysStoppedAnimation<Color>(color),
              ),
              Text(
                '${(normalized * 100).round()}%',
                style: TextStyle(
                  color: color,
                  fontSize: 11,
                  fontWeight: FontWeight.w800,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 4),
        Text(
          safetyStatus,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(
            color: p.textSecondary,
            fontSize: 9,
            fontWeight: FontWeight.w700,
          ),
        ),
      ],
    );
  }
}
