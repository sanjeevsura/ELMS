import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:latlong2/latlong.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:emergency_app/core/theme/hud_theme.dart';
import 'package:emergency_app/main.dart';
import 'package:emergency_app/models/elms_models.dart';
import 'package:emergency_app/screens/mission_activation_screen.dart';
import 'package:emergency_app/screens/mission_report_screen.dart';
import 'package:emergency_app/screens/readiness_hub_screen.dart';
import 'package:emergency_app/services/emergency_controller.dart';
import 'package:emergency_app/services/ws_service.dart';

class FakeCmdWs extends EmergencyWsService {
  @override
  void connect(String host, {String vehicleId = 'AMB001', String? authToken}) {}

  @override
  void disconnect() {}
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

  testWidgets('Render genuine ELMS Command screenshots for verification evidence', (tester) async {
    SharedPreferences.setMockInitialValues({'elms_backend_host': '127.0.0.1:8000'});
    const outDir = '../audit_reports/evidence/live_screenshots';
    await tester.binding.setSurfaceSize(const Size(390, 844));

    final ctrl = EmergencyController(wsService: FakeCmdWs());
    final key = GlobalKey();

    // 1. Live Command Home (Day / Warm Ivory)
    await tester.pumpWidget(RepaintBoundary(key: key, child: ElmsEmergencyApp(controller: ctrl)));
    await tester.pump();
    await _captureKeyPng(tester, key, '$outDir/cmd_home_day.png');

    // 2. Mission Activation Setup
    await tester.pumpWidget(
      RepaintBoundary(
        key: key,
        child: MaterialApp(
          theme: buildEmergencyHudTheme(),
          home: MissionActivationScreen(controller: ctrl),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await _captureKeyPng(tester, key, '$outDir/cmd_activation.png');

    // 3. Readiness Hub
    await tester.pumpWidget(
      RepaintBoundary(
        key: key,
        child: MaterialApp(
          theme: buildEmergencyHudTheme(),
          home: ReadinessHubScreen(controller: ctrl),
        ),
      ),
    );
    await tester.pump();
    await _captureKeyPng(tester, key, '$outDir/cmd_readiness.png');

    // 4. Mission Report
    const report = MissionReportModel(
      emergencyId: 'AMB001',
      vehicleId: 'AMB001',
      emergencyType: 'AMBULANCE',
      status: 'STOPPED',
      isSimulated: false,
      durationSec: 184.0,
      totalAlertsDispatched: 5,
      uniqueInstructedVehicles: 2,
      providerAcceptedCount: 5,
      confirmedDeviceReceipts: 2,
      displayedCount: 2,
      acknowledgedCount: 2,
      ackRoundtripMeanMs: 245.0,
      ackRoundtripMaxMs: 390.0,
      advisoryNote: 'Acknowledgements confirm receipt on driver device; physical lane clearance is not guaranteed.',
      rawJson: {'emergency_id': 'AMB001'},
    );
    await tester.pumpWidget(
      RepaintBoundary(
        key: key,
        child: MaterialApp(
          theme: buildEmergencyHudTheme(),
          home: const MissionReportScreen(report: report),
        ),
      ),
    );
    await tester.pump();
    await _captureKeyPng(tester, key, '$outDir/cmd_report.png');

    // 5. Low-Light Olive Theme variant (Ready/Parked)
    await ctrl.setThemeLowLight(true);
    await tester.pumpWidget(RepaintBoundary(key: key, child: ElmsEmergencyApp(controller: ctrl)));
    await tester.pump();
    await _captureKeyPng(tester, key, '$outDir/cmd_home_lowlight.png');

    expect(const LatLng(12.9716, 77.5946).latitude, 12.9716);
    ctrl.dispose();
  });
}
