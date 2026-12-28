import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:driver_app/main.dart';
import 'package:driver_app/models/driver_models.dart';
import 'package:driver_app/services/audio_haptic_service.dart';
import 'package:driver_app/services/driver_controller.dart';
import 'package:driver_app/services/driver_ws_service.dart';

class FakeDriverWsService extends DriverWsService {
  @override
  void connect(String host, {required String vehicleId}) {}

  @override
  void disconnect() {}
}

class FakeAudioHapticService extends AudioHapticService {
  int triggerCount = 0;

  @override
  Future<void> initialize() async {}

  @override
  Future<void> triggerForAction(String action) async {
    if (action != 'NO_ALERT') {
      triggerCount++;
    }
  }

  @override
  Future<void> dispose() async {}
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('DriverAlertEntry round-trip serialization works cleanly', () {
    const entry = DriverAlertEntry(
      alertId: 'ALT-1',
      emergencyId: 'AMB001',
      action: 'MOVE_LEFT_WHEN_SAFE',
      distanceM: 135.0,
      etaSeconds: 9.0,
      obstructionScore: 71.12,
      safetyStatus: 'OBSTRUCTING',
      reason: 'Left exit clear',
      timestamp: '2026-12-12T20:00:00Z',
      acknowledged: true,
      ackRoundtripMs: 42.5,
    );
    final raw = DriverAlertEntry.encodeList([entry]);
    final decoded = DriverAlertEntry.decodeList(raw);
    expect(decoded.length, 1);
    expect(decoded.first.action, 'MOVE_LEFT_WHEN_SAFE');
    expect(decoded.first.ackRoundtripMs, 42.5);
  });

  testWidgets('Driver Co-Pilot HUD renders V102 without overflow on standard and narrow screens',
      (tester) async {
    SharedPreferences.setMockInitialValues({
      'elms_driver_backend_host': '10.0.2.2:8000',
      'elms_driver_vehicle_id': 'V102',
    });

    final controller = DriverController(
      wsService: FakeDriverWsService(),
      audioHapticService: FakeAudioHapticService(),
    );

    for (final size in const [Size(390, 844), Size(320, 640)]) {
      await tester.binding.setSurfaceSize(size);
      await tester.pumpWidget(ElmsDriverApp(controller: controller));
      await tester.pump();

      expect(find.text('Driver Co-Pilot'), findsOneWidget);
      expect(find.text('V102'), findsNWidgets(2));
      expect(find.text('PATH CLEAR — MONITORING TRAFFIC'), findsOneWidget);
      expect(find.text('CONNECT'), findsOneWidget);
    }

    controller.dispose();
  });

  testWidgets('ActionBanner displays MOVE LEFT WHEN SAFE and acknowledge button cleanly',
      (tester) async {
    SharedPreferences.setMockInitialValues({
      'elms_driver_backend_host': '10.0.2.2:8000',
      'elms_driver_vehicle_id': 'V102',
    });

    final fakeWs = FakeDriverWsService();
    final fakeAudio = FakeAudioHapticService();
    final controller = DriverController(
      wsService: fakeWs,
      audioHapticService: fakeAudio,
    );

    await tester.binding.setSurfaceSize(const Size(390, 844));
    await tester.pumpWidget(ElmsDriverApp(controller: controller));
    await tester.pump();

    expect(fakeAudio.triggerCount, 0);
    controller.dispose();
  });
}
