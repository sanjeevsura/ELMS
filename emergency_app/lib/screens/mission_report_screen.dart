import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../core/design/elms_components.dart';
import '../core/theme/hud_theme.dart';
import '../models/elms_models.dart';

class MissionReportScreen extends StatelessWidget {
  const MissionReportScreen({
    super.key,
    required this.report,
  });

  final MissionReportModel report;

  String _formatDur(double seconds) {
    final total = seconds.round();
    final mins = (total ~/ 60).toString().padLeft(2, '0');
    final secs = (total % 60).toString().padLeft(2, '0');
    return '$mins:$secs';
  }

  @override
  Widget build(BuildContext context) {
    final p = ElmsPalette.of(context);
    return Scaffold(
      backgroundColor: p.background,
      appBar: AppBar(
        backgroundColor: p.surface,
        foregroundColor: p.textPrimary,
        elevation: 0,
        title: const Text(
          'Mission Completion Report',
          style: TextStyle(fontSize: 17, fontWeight: FontWeight.w800),
        ),
      ),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            Container(
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: p.softMint,
                borderRadius: BorderRadius.circular(14),
                border: Border.all(color: p.emerald.withValues(alpha: 0.45)),
              ),
              child: Row(
                children: [
                  Icon(Icons.assignment_turned_in_rounded, color: p.emerald, size: 28),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          report.isSimulated ? 'SIMULATION MISSION ENDED' : 'RESPONSE COMPLETED',
                          style: TextStyle(
                            color: p.emerald,
                            fontSize: 11,
                            fontWeight: FontWeight.w800,
                            letterSpacing: 0.7,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          '${report.emergencyId} · ${report.emergencyType}',
                          style: TextStyle(
                            color: p.textPrimary,
                            fontSize: 18,
                            fontWeight: FontWeight.w800,
                            fontFeatures: const [FontFeature.tabularFigures()],
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 14),
            GridView.count(
              crossAxisCount: 2,
              shrinkWrap: true,
              physics: const NeverScrollableScrollPhysics(),
              mainAxisSpacing: 10,
              crossAxisSpacing: 10,
              childAspectRatio: 1.9,
              children: [
                ElmsMetricCard(
                  label: 'DURATION',
                  value: _formatDur(report.durationSec),
                  subtitle: '${report.durationSec.toStringAsFixed(0)} s total',
                ),
                ElmsMetricCard(
                  label: 'INSTRUCTED VEHICLES',
                  value: '${report.uniqueInstructedVehicles}',
                  subtitle: '${report.totalAlertsDispatched} total alerts',
                ),
                ElmsMetricCard(
                  label: 'DEVICE RECEIPTS',
                  value: '${report.confirmedDeviceReceipts}',
                  subtitle: '${report.providerAcceptedCount} provider accepted',
                  valueColor: p.teal,
                ),
                ElmsMetricCard(
                  label: 'ACKNOWLEDGEMENTS',
                  value: '${report.acknowledgedCount}',
                  subtitle: report.ackRoundtripMeanMs != null
                      ? 'Mean ${report.ackRoundtripMeanMs!.toStringAsFixed(0)} ms'
                      : 'No ack latency recorded',
                  valueColor: p.emerald,
                ),
              ],
            ),
            const SizedBox(height: 14),
            Container(
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: p.amberContainer,
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: p.amber.withValues(alpha: 0.45)),
              ),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Icon(Icons.info_outline_rounded, color: p.amber, size: 20),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      report.advisoryNote,
                      style: TextStyle(color: p.textPrimary, fontSize: 12.5, height: 1.4),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 18),
            SizedBox(
              height: 48,
              child: OutlinedButton.icon(
                style: OutlinedButton.styleFrom(
                  foregroundColor: p.teal,
                  side: BorderSide(color: p.teal),
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                ),
                onPressed: () async {
                  final pretty = const JsonEncoder.withIndent('  ').convert(report.rawJson);
                  await Clipboard.setData(ClipboardData(text: pretty));
                  if (context.mounted) {
                    ScaffoldMessenger.of(context).showSnackBar(
                      const SnackBar(content: Text('Anonymized JSON mission report copied to clipboard.')),
                    );
                  }
                },
                icon: const Icon(Icons.copy_all_rounded),
                label: const Text('COPY ANONYMIZED REPORT (JSON)', style: TextStyle(fontWeight: FontWeight.w800)),
              ),
            ),
            const SizedBox(height: 10),
            SizedBox(
              height: 48,
              child: ElevatedButton(
                style: ElevatedButton.styleFrom(
                  backgroundColor: p.teal,
                  foregroundColor: Colors.white,
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                ),
                onPressed: () => Navigator.of(context).pop(),
                child: const Text('RETURN TO COMMAND CONSOLE', style: TextStyle(fontWeight: FontWeight.w800)),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
