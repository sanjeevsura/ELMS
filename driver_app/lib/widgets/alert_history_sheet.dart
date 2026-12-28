import 'package:flutter/material.dart';

import '../models/driver_models.dart';
import '../theme/driver_hud_theme.dart';

class AlertHistorySheet extends StatelessWidget {
  const AlertHistorySheet({super.key, required this.history});

  final List<DriverAlertEntry> history;

  static void show(BuildContext context, List<DriverAlertEntry> history) {
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: DriverHudColors.surface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(18)),
        side: BorderSide(color: DriverHudColors.border),
      ),
      builder: (_) => AlertHistorySheet(history: history),
    );
  }

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                const Text(
                  'HISTORICAL ALERT LOG',
                  style: TextStyle(
                    color: DriverHudColors.textPrimary,
                    fontSize: 14,
                    fontWeight: FontWeight.w800,
                    letterSpacing: 0.9,
                  ),
                ),
                Text(
                  '${history.length} events',
                  style: const TextStyle(color: DriverHudColors.textSecondary, fontSize: 12),
                ),
              ],
            ),
            const SizedBox(height: 12),
            if (history.isEmpty)
              const Expanded(
                child: Center(
                  child: Text(
                    'No alerts recorded yet.',
                    style: TextStyle(color: DriverHudColors.textSecondary),
                  ),
                ),
              )
            else
              Expanded(
                child: ListView.separated(
                  itemCount: history.length,
                  separatorBuilder: (_, _) => const Divider(height: 12),
                  itemBuilder: (context, index) {
                    final item = history[index];
                    return Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Icon(
                          item.acknowledged ? Icons.verified : Icons.notifications_active_outlined,
                          size: 18,
                          color: item.acknowledged ? DriverHudColors.emerald : DriverHudColors.amber,
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                '${item.emergencyId} · ${item.action}',
                                style: const TextStyle(
                                  color: DriverHudColors.textPrimary,
                                  fontSize: 12,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                              const SizedBox(height: 2),
                              Text(
                                'Dist ${item.distanceM.toStringAsFixed(0)}m · '
                                'ETA ${item.etaSeconds.toStringAsFixed(1)}s · '
                                'Score ${item.obstructionScore.toStringAsFixed(1)}%'
                                '${item.ackRoundtripMs != null ? ' · Ack ${item.ackRoundtripMs!.toStringAsFixed(0)}ms' : ''}',
                                style: const TextStyle(
                                  color: DriverHudColors.textSecondary,
                                  fontSize: 11,
                                ),
                              ),
                              Text(
                                item.timestamp,
                                style: const TextStyle(
                                  color: DriverHudColors.slate,
                                  fontSize: 10,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    );
                  },
                ),
              ),
          ],
        ),
      ),
    );
  }
}
