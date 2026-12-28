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
    final p = ElmsPalette.of(context);
    final Color color;
    if (vehicle.isObstructing) {
      color = p.red;
    } else if (vehicle.isStayInLane) {
      color = p.amber;
    } else {
      color = p.textSecondary;
    }

    final scorePct = vehicle.obstructionScore.round();

    return GestureDetector(
      onTap: onTap,
      behavior: HitTestBehavior.opaque,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
            decoration: BoxDecoration(
              color: selected ? color : p.surface,
              borderRadius: BorderRadius.circular(7),
              border: Border.all(color: color, width: selected ? 1.6 : 1.1),
            ),
            child: Text(
              '${vehicle.vehicleId} · $scorePct%',
              style: TextStyle(
                color: selected ? Colors.white : p.textPrimary,
                fontSize: 9.5,
                fontWeight: FontWeight.w800,
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
          ),
          const SizedBox(height: 2),
          Container(
            width: selected ? 28 : 24,
            height: selected ? 28 : 24,
            decoration: BoxDecoration(
              color: p.surface,
              shape: BoxShape.circle,
              border: Border.all(color: color, width: selected ? 2.4 : 1.8),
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
