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
    final normalized = (score / 100.0).clamp(0.0, 1.0);
    final Color color;
    if (score >= 35.0) {
      color = DriverHudColors.crimson;
    } else if (score > 0.0) {
      color = DriverHudColors.amber;
    } else {
      color = DriverHudColors.emerald;
    }

    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        SizedBox(
          width: 38,
          height: 38,
          child: TweenAnimationBuilder<double>(
            tween: Tween<double>(begin: 0, end: normalized),
            duration: const Duration(milliseconds: 300),
            builder: (context, val, _) {
              return Stack(
                alignment: Alignment.center,
                children: [
                  CircularProgressIndicator(
                    value: val,
                    strokeWidth: 4.5,
                    backgroundColor: DriverHudColors.border.withValues(alpha: 0.5),
                    valueColor: AlwaysStoppedAnimation<Color>(color),
                  ),
                  Text(
                    '${(val * 100).round()}%',
                    style: TextStyle(
                      color: color,
                      fontSize: 11,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                ],
              );
            },
          ),
        ),
        const SizedBox(height: 4),
        Text(
          safetyStatus,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: const TextStyle(
            color: DriverHudColors.textSecondary,
            fontSize: 9,
            fontWeight: FontWeight.w600,
          ),
        ),
      ],
    );
  }
}
