import 'package:flutter/material.dart';

import '../core/theme/hud_theme.dart';
import '../models/elms_models.dart';

class VehicleInformationPanel extends StatelessWidget {
  const VehicleInformationPanel({
    super.key,
    required this.vehicle,
    required this.onClose,
  });

  final TrackedVehicle vehicle;
  final VoidCallback onClose;

  @override
  Widget build(BuildContext context) {
    final Color statusColor;
    if (vehicle.isObstructing) {
      statusColor = HudColors.crimson;
    } else if (vehicle.isStayInLane) {
      statusColor = HudColors.amber;
    } else {
      statusColor = HudColors.emerald;
    }

    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: HudColors.surfaceElevated.withValues(alpha: 0.96),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: statusColor.withValues(alpha: 0.65), width: 1.2),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
                decoration: BoxDecoration(
                  color: statusColor.withValues(alpha: 0.16),
                  borderRadius: BorderRadius.circular(6),
                  border: Border.all(color: statusColor.withValues(alpha: 0.5)),
                ),
                child: Text(
                  vehicle.vehicleId,
                  style: HudTextStyles.monoMd.copyWith(color: statusColor, fontSize: 12),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  vehicle.assignedAction.replaceAll('_', ' '),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: statusColor,
                    fontSize: 11,
                    fontWeight: FontWeight.w800,
                    letterSpacing: 0.4,
                  ),
                ),
              ),
              InkWell(
                onTap: onClose,
                child: const Padding(
                  padding: EdgeInsets.all(4),
                  child: Icon(Icons.close, size: 16, color: HudColors.textSecondary),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              _InfoStat(label: 'DIST', value: '${vehicle.distanceM.toStringAsFixed(0)} m'),
              _InfoStat(label: 'SPEED', value: '${vehicle.speedKmh.toStringAsFixed(0)} km/h'),
              _InfoStat(label: 'HDG', value: '${vehicle.heading.toStringAsFixed(0)}°'),
              _InfoStat(
                label: 'SCORE',
                value: '${vehicle.obstructionScore.toStringAsFixed(1)}%',
                valueColor: statusColor,
              ),
            ],
          ),
          if (vehicle.reason.isNotEmpty) ...[
            const SizedBox(height: 6),
            Text(
              vehicle.reason,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(color: HudColors.textSecondary, fontSize: 11),
            ),
          ],
        ],
      ),
    );
  }
}

class _InfoStat extends StatelessWidget {
  const _InfoStat({
    required this.label,
    required this.value,
    this.valueColor = HudColors.textPrimary,
  });

  final String label;
  final String value;
  final Color valueColor;

  @override
  Widget build(BuildContext context) {
    return Expanded(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(label, style: HudTextStyles.labelSm.copyWith(fontSize: 9)),
          const SizedBox(height: 1),
          Text(
            value,
            style: HudTextStyles.monoSm.copyWith(
              color: valueColor,
              fontSize: 11.5,
              fontWeight: FontWeight.w700,
            ),
          ),
        ],
      ),
    );
  }
}
