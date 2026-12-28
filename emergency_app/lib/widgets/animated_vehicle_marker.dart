import 'package:flutter/material.dart';

import '../core/theme/hud_theme.dart';
import '../models/elms_models.dart';

class AnimatedVehicleMarker extends StatelessWidget {
  const AnimatedVehicleMarker({
    super.key,
    required this.vehicle,
    required this.selected,
    required this.onTap,
  });

  final TrackedVehicle vehicle;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final Color color;
    if (vehicle.isObstructing) {
      color = HudColors.crimson;
    } else if (vehicle.isStayInLane) {
      color = HudColors.amber;
    } else {
      color = HudColors.slate;
    }

    final scorePct = vehicle.obstructionScore.round();

    return GestureDetector(
      onTap: onTap,
      behavior: HitTestBehavior.opaque,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          AnimatedContainer(
            duration: const Duration(milliseconds: 180),
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
            decoration: BoxDecoration(
              color: selected
                  ? color.withValues(alpha: 0.25)
                  : HudColors.background.withValues(alpha: 0.92),
              borderRadius: BorderRadius.circular(7),
              border: Border.all(
                color: selected ? Colors.white : color.withValues(alpha: 0.85),
                width: selected ? 1.5 : 1.1,
              ),
            ),
            child: Text(
              '${vehicle.vehicleId} · $scorePct%',
              style: HudTextStyles.monoSm.copyWith(
                color: selected ? HudColors.textPrimary : color,
                fontSize: 9.5,
                fontWeight: FontWeight.w800,
              ),
            ),
          ),
          const SizedBox(height: 2),
          AnimatedContainer(
            duration: const Duration(milliseconds: 180),
            width: selected ? 28 : 24,
            height: selected ? 28 : 24,
            decoration: BoxDecoration(
              color: color.withValues(alpha: 0.24),
              shape: BoxShape.circle,
              border: Border.all(
                color: selected ? Colors.white : color,
                width: selected ? 2.2 : 1.8,
              ),
            ),
            child: Icon(
              Icons.directions_car_filled_rounded,
              size: 13,
              color: color,
            ),
          ),
        ],
      ),
    );
  }
}
