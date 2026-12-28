import 'package:flutter/material.dart';

import '../core/design/elms_components.dart';
import '../core/theme/hud_theme.dart';
import '../services/emergency_controller.dart';
import '../services/ws_service.dart';
import 'settings_screen.dart';

class ReadinessHubScreen extends StatelessWidget {
  const ReadinessHubScreen({super.key, required this.controller});

  final EmergencyController controller;

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: controller,
      builder: (context, _) {
        final p = ElmsPalette.of(context);
        final health = controller.lastHealthCheck;
        final backendOk = health?.reachable == true;
        final dbOk = health?.dbConnected == true;
        final wsOk = controller.wsStatus == WsConnectionStatus.connected;
        final gps = controller.gpsStatus;
        final fcmOk = health?.fcmInitialized == true;

        final allCriticalReady = backendOk && dbOk && wsOk;

        return Scaffold(
          backgroundColor: p.background,
          appBar: AppBar(
            backgroundColor: p.surface,
            foregroundColor: p.textPrimary,
            elevation: 0,
            title: const Text(
              'System Readiness Hub',
              style: TextStyle(fontSize: 17, fontWeight: FontWeight.w800),
            ),
            actions: [
              IconButton(
                tooltip: 'Refresh checks',
                icon: const Icon(Icons.refresh_rounded),
                onPressed: controller.refreshReadiness,
              ),
            ],
          ),
          body: SafeArea(
            child: ListView(
              padding: const EdgeInsets.all(16),
              children: [
                Container(
                  padding: const EdgeInsets.all(14),
                  decoration: BoxDecoration(
                    color: allCriticalReady ? p.softMint : p.amberContainer,
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(
                      color: (allCriticalReady ? p.emerald : p.amber).withValues(alpha: 0.45),
                    ),
                  ),
                  child: Row(
                    children: [
                      Icon(
                        allCriticalReady ? Icons.verified_rounded : Icons.health_and_safety_outlined,
                        color: allCriticalReady ? p.emerald : p.amber,
                        size: 26,
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              allCriticalReady ? 'COMMAND LINK OPERATIONAL' : 'SETUP CHECKS REQUIRED',
                              style: TextStyle(
                                color: p.textPrimary,
                                fontSize: 13,
                                fontWeight: FontWeight.w800,
                                letterSpacing: 0.4,
                              ),
                            ),
                            const SizedBox(height: 2),
                            Text(
                              'Unit ${controller.corridor.emergencyId} · Host ${controller.backendHost}',
                              style: TextStyle(
                                color: p.textSecondary,
                                fontSize: 12,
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
                ElmsChecklistItem(
                  title: 'Backend Authoritative API',
                  subtitle: health == null
                      ? 'Checking ${controller.backendHost}...'
                      : health.message,
                  passed: backendOk,
                  actionLabel: 'Configure',
                  onAction: () {
                    Navigator.of(context).push(
                      MaterialPageRoute<void>(builder: (_) => SettingsScreen(controller: controller)),
                    );
                  },
                ),
                const SizedBox(height: 10),
                ElmsChecklistItem(
                  title: 'MongoDB Geospatial Store',
                  subtitle: dbOk
                      ? 'Connected & 2dsphere indexes ready'
                      : 'Database unavailable or backend unreachable',
                  passed: dbOk,
                  actionLabel: 'Retry',
                  onAction: controller.refreshReadiness,
                ),
                const SizedBox(height: 10),
                ElmsChecklistItem(
                  title: 'WebSocket Telemetry Channel',
                  subtitle: wsOk
                      ? 'Connected (${controller.wsLatencyMs ?? '--'} ms heartbeat)'
                      : 'Status: ${controller.wsStatus.name.toUpperCase()}',
                  passed: wsOk,
                  actionLabel: 'Reconnect',
                  onAction: () => controller.updateBackendHost(controller.backendHost),
                ),
                const SizedBox(height: 10),
                ElmsChecklistItem(
                  title: 'Device GPS & Location Permission',
                  subtitle: gps.available
                      ? 'Permission ${gps.permissionLabel} · Accuracy ${controller.gpsAccuracyM?.toStringAsFixed(1) ?? '--'} m'
                      : 'GPS status: ${gps.permissionLabel} (Required for Live Prototype; Simulation optional)',
                  passed: gps.available,
                  actionLabel: 'Enable GPS',
                  onAction: () => controller.toggleRealGps(true),
                ),
                const SizedBox(height: 10),
                ElmsChecklistItem(
                  title: 'Background Push (FCM)',
                  subtitle: fcmOk
                      ? 'Firebase Admin initialized on backend'
                      : 'FCM credentials unconfigured on server — WebSocket foreground channel active',
                  passed: fcmOk,
                ),
                const SizedBox(height: 18),
                SizedBox(
                  height: 48,
                  child: ElevatedButton.icon(
                    style: ElevatedButton.styleFrom(
                      backgroundColor: p.teal,
                      foregroundColor: Colors.white,
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                    ),
                    onPressed: controller.refreshReadiness,
                    icon: const Icon(Icons.refresh_rounded),
                    label: const Text('RE-RUN ALL READINESS CHECKS', style: TextStyle(fontWeight: FontWeight.w800)),
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}
