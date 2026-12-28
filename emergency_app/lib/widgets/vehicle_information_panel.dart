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
    final p = ElmsPalette.of(context);
    final Color statusColor;
    if (vehicle.isObstructing) {
      statusColor = p.red;
    } else if (vehicle.isStayInLane) {
      statusColor = p.amber;
    } else {
      statusColor = p.emerald;
    }

    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: p.surface,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: statusColor.withValues(alpha: 0.6), width: 1.3),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                decoration: BoxDecoration(
                  color: statusColor.withValues(alpha: 0.14),
                  borderRadius: BorderRadius.circular(6),
                  border: Border.all(color: statusColor.withValues(alpha: 0.45)),
                ),
                child: Text(
                  vehicle.vehicleId,
                  style: TextStyle(
                    color: statusColor,
                    fontSize: 12.5,
                    fontWeight: FontWeight.w800,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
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
                    fontSize: 11.5,
                    fontWeight: FontWeight.w800,
                    letterSpacing: 0.4,
                  ),
                ),
              ),
              IconButton(
                constraints: const BoxConstraints(minWidth: 40, minHeight: 40),
                padding: EdgeInsets.zero,
                onPressed: onClose,
                icon: Icon(Icons.close, size: 18, color: p.textSecondary),
              ),
            ],
          ),
          const SizedBox(height: 6),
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
          if (!vehicle.locationSharing)
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Text(
                'Location consent limited — approximate general advisory mode',
                style: TextStyle(color: p.amber, fontSize: 11, fontWeight: FontWeight.w700),
              ),
            )
          else if (vehicle.reason.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Text(
                vehicle.reason,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(color: p.textSecondary, fontSize: 11.5),
              ),
            ),
        ],
      ),
    );
  }
}

class _InfoStat extends StatelessWidget {
  const _InfoStat({
    required this.label,
    required this.value,
    this.valueColor,
  });

  final String label;
  final String value;
  final Color? valueColor;

  @override
  Widget build(BuildContext context) {
    final p = ElmsPalette.of(context);
    return Expanded(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            label,
            style: TextStyle(color: p.textSecondary, fontSize: 9.5, fontWeight: FontWeight.w700),
          ),
          const SizedBox(height: 1),
          Text(
            value,
            style: TextStyle(
              color: valueColor ?? p.textPrimary,
              fontSize: 12,
              fontWeight: FontWeight.w800,
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          ),
        ],
      ),
    );
  }
}
