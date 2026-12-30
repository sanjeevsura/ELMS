import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:latlong2/latlong.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:driver_app/main.dart';
import 'package:driver_app/models/driver_models.dart';
import 'package:driver_app/services/audio_haptic_service.dart';
import 'package:driver_app/services/driver_controller.dart';
import 'package:driver_app/services/driver_ws_service.dart';
import 'package:driver_app/services/push_notification_service.dart';
import 'package:driver_app/theme/driver_hud_theme.dart';
import 'package:driver_app/widgets/action_banner.dart';
import 'package:driver_app/widgets/driver_settings_modal.dart';

class FakeDrvWs extends DriverWsService {
  @override
  void connect(String host, {required String vehicleId, String? authToken}) {}

  @override
  void disconnect() {}
}

class FakeDrvAudio extends AudioHapticService {
  @override
  Future<void> initialize() async {}

  @override
  Future<void> triggerForAction(String action) async {}

  @override
  Future<void> dispose() async {}
}

Future<void> _captureKeyPng(WidgetTester tester, GlobalKey key, String outPath) async {
  final boundary = key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
  final bytes = await tester.runAsync(() async {
    final image = await boundary.toImage(pixelRatio: 2.0);
    final bd = await image.toByteData(format: ui.ImageByteFormat.png);
    return bd!.buffer.asUint8List();
  });
  final out = File(outPath);
  out.parent.createSync(recursive: true);
  out.writeAsBytesSync(bytes!);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('Render genuine ELMS Drive screenshots for verification evidence', (tester) async {
    SharedPreferences.setMockInitialValues({
      'elms_driver_backend_host': '127.0.0.1:8000',
      'elms_driver_vehicle_id': 'V102',
    });
    const outDir = '../audit_reports/evidence/live_screenshots';
    await tester.binding.setSurfaceSize(const Size(390, 844));

    final ctrl = DriverController(
      wsService: FakeDrvWs(),
      audioHapticService: FakeDrvAudio(),
      pushService: WebSocketPushNotificationService(),
    );
    final key = GlobalKey();

    // 1. Degraded / Disconnected Ready View
    await tester.pumpWidget(RepaintBoundary(key: key, child: ElmsDriverApp(controller: ctrl)));
    await tester.pump();
    await _captureKeyPng(tester, key, '$outDir/drv_degraded.png');

    // 2. Urgent Non-Directional Alert Card + ActionBanner
    const urgentState = DriverGuidanceState(
      vehicleId: 'V102',
      registered: true,
      driverLocation: LatLng(12.9716, 77.5958),
      speedKmh: 28.0,
      heading: 90.0,
      locationSharing: true,
      assignedAction: 'GENERAL_WARNING',
      alertSeverity: 'URGENT',
      safetyStatus: 'UNVERIFIED_GEOMETRY',
      obstructionScore: 79.4,
      distanceM: 120.0,
      etaSeconds: 8.0,
      signedLateralOffsetM: 0.0,
      reason: 'Inside forward corridor; non-directional safety advisory.',
      activeEmergencyId: 'AMB001',
      activeEmergencyType: 'AMBULANCE',
      activeAlertId: 'ALT-DRV1',
    );
    await tester.pumpWidget(
      RepaintBoundary(
        key: key,
        child: MaterialApp(
          theme: buildDriverHudTheme(),
          home: Scaffold(
            backgroundColor: DriverPalette.day.background,
            body: Center(
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: ActionBanner(
                  state: urgentState,
                  busy: false,
                  onAcknowledge: () {},
                  languageCode: 'en',
                  wsStatus: DriverWsStatus.connected,
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    await _captureKeyPng(tester, key, '$outDir/drv_urgent_alert.png');

    // 3. Drive Mode Minimal UI (Moving >= 10 km/h)
    ctrl.updateSimulatedSpeed(36.0);
    await tester.pumpWidget(RepaintBoundary(key: key, child: ElmsDriverApp(controller: ctrl)));
    await tester.pump();
    await _captureKeyPng(tester, key, '$outDir/drv_drive_mode.png');

    // 4. Parked Settings Modal (EN/TE/TA + Consent Withdrawal)
    ctrl.updateSimulatedSpeed(0.0);
    await tester.pumpWidget(
      RepaintBoundary(
        key: key,
        child: MaterialApp(
          theme: buildDriverHudTheme(),
          home: Scaffold(body: DriverSettingsModal(controller: ctrl)),
        ),
      ),
    );
    await tester.pump();
    await _captureKeyPng(tester, key, '$outDir/drv_parked_settings.png');

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
    ctrl.dispose();
  });
}
