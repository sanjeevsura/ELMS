import 'package:flutter/material.dart';

import '../models/driver_models.dart';
import '../theme/driver_hud_theme.dart';

class AlertHistorySheet extends StatelessWidget {
  const AlertHistorySheet({super.key, required this.history});

  final List<DriverAlertEntry> history;

  static void show(BuildContext context, List<DriverAlertEntry> history) {
    final p = DriverPalette.of(context);
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: p.surface,
      shape: RoundedRectangleBorder(
        borderRadius: const BorderRadius.vertical(top: Radius.circular(18)),
        side: BorderSide(color: p.border),
      ),
      builder: (_) => AlertHistorySheet(history: history),
    );
  }

  @override
  Widget build(BuildContext context) {
    final p = DriverPalette.of(context);
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text(
                  'Advisory History & Factors',
                  style: TextStyle(
                    color: p.textPrimary,
                    fontSize: 15,
                    fontWeight: FontWeight.w800,
                  ),
                ),
                Text(
                  '${history.length} events',
                  style: TextStyle(
                    color: p.textSecondary,
                    fontSize: 12,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
            if (history.isEmpty)
              Expanded(
                child: Center(
                  child: Text(
                    'No advisories recorded yet.',
                    style: TextStyle(color: p.textSecondary),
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
                    return ExpansionTile(
                      tilePadding: EdgeInsets.zero,
                      leading: Icon(
                        item.acknowledged ? Icons.verified_rounded : Icons.notifications_active_outlined,
                        size: 20,
                        color: item.acknowledged ? p.emerald : p.amber,
                      ),
                      title: Text(
                        '${item.emergencyId} · ${item.action.replaceAll('_', ' ')}',
                        style: TextStyle(
                          color: p.textPrimary,
                          fontSize: 12.5,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                      subtitle: Text(
                        'Dist ${item.distanceM.toStringAsFixed(0)}m · ETA ${item.etaSeconds.toStringAsFixed(0)}s · Score ${item.obstructionScore.toStringAsFixed(1)}%'
                        '${item.ackRoundtripMs != null ? ' · Ack ${item.ackRoundtripMs!.toStringAsFixed(0)}ms' : ''}',
                        style: TextStyle(
                          color: p.textSecondary,
                          fontSize: 11,
                          fontFeatures: const [FontFeature.tabularFigures()],
                        ),
                      ),
                      children: [
                        Container(
                          width: double.infinity,
                          padding: const EdgeInsets.all(10),
                          decoration: BoxDecoration(
                            color: p.surfaceSubtle,
                            borderRadius: BorderRadius.circular(10),
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                'Why this advisory?',
                                style: TextStyle(
                                  color: p.textPrimary,
                                  fontSize: 11.5,
                                  fontWeight: FontWeight.w800,
                                ),
                              ),
                              const SizedBox(height: 4),
                              Text(
                                item.reason.isNotEmpty ? item.reason : 'Severity: ${item.alertSeverity} (${item.safetyStatus})',
                                style: TextStyle(color: p.textSecondary, fontSize: 11),
                              ),
                              if (item.whyAdvisory.isNotEmpty) ...[
                                const SizedBox(height: 4),
                                Text(
                                  'Sp=${item.whyAdvisory['s_p'] ?? '--'} · So=${item.whyAdvisory['s_o'] ?? '--'} · S_eta=${item.whyAdvisory['s_eta'] ?? '--'} · Algo=${item.whyAdvisory['algorithm_version'] ?? 'baseline_v1'}',
                                  style: TextStyle(
                                    color: p.teal,
                                    fontSize: 10.5,
                                    fontWeight: FontWeight.w700,
                                    fontFeatures: const [FontFeature.tabularFigures()],
                                  ),
                                ),
                              ],
                              const SizedBox(height: 4),
                              Text(
                                'Timestamp: ${item.timestamp}',
                                style: TextStyle(color: p.textSecondary, fontSize: 10),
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
