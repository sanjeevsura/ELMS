import 'package:flutter/material.dart';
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
import 'package:driver_app/widgets/elms_components.dart';

class FakeDriverWsService extends DriverWsService {
  @override
  void connect(String host, {required String vehicleId, String? authToken}) {}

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

  test('Palette forbids pure black & dark blue and localized phrases cover EN/TE/TA', () {
    expect(DriverPalette.day.background, const Color(0xFFF7F8F2));
    expect(DriverPalette.lowLight.background, isNot(const Color(0xFF000000)));
    expect(DriverPalette.lowLight.background, isNot(const Color(0xFF090D16)));

    for (final lang in ['en', 'te', 'ta']) {
      expect(
        ElmsLocalizedPhrases.headline(
          lang: lang,
          action: 'GENERAL_WARNING',
          severity: 'WARNING',
          dataFresh: true,
        ),
        isNotEmpty,
      );
    }
  });

  testWidgets('ELMS Drive renders V102 without overflow on 320px, 390px, and 768px viewports',
      (tester) async {
    SharedPreferences.setMockInitialValues({
      'elms_driver_backend_host': '10.0.2.2:8000',
      'elms_driver_vehicle_id': 'V102',
    });

    final controller = DriverController(
      wsService: FakeDriverWsService(),
      audioHapticService: FakeAudioHapticService(),
      pushService: WebSocketPushNotificationService(),
    );

    for (final size in const [Size(320, 640), Size(390, 844), Size(768, 1024)]) {
      await tester.binding.setSurfaceSize(size);
      await tester.pumpWidget(ElmsDriverApp(controller: controller));
      await tester.pump();

      expect(find.text('ELMS Drive'), findsOneWidget);
      expect(find.text('V102'), findsNWidgets(2));
      expect(find.text('Connection unavailable'), findsOneWidget);
      expect(find.text('CONNECT'), findsOneWidget);
    }

    controller.dispose();
  });

  testWidgets('ActionBanner displays localized urgent advisory and safe ack button cleanly',
      (tester) async {
    const state = DriverGuidanceState(
      vehicleId: 'V102',
      registered: true,
      driverLocation: LatLng(12.9716, 77.5958),
      speedKmh: 35.0,
      heading: 90.0,
      locationSharing: true,
      assignedAction: 'MOVE_LEFT_WHEN_SAFE',
      alertSeverity: 'URGENT',
      safetyStatus: 'OBSTRUCTING',
      obstructionScore: 76.0,
      distanceM: 120.0,
      etaSeconds: 8.0,
      signedLateralOffsetM: -1.0,
      reason: 'Left lane clear',
      activeEmergencyId: 'AMB001',
      activeEmergencyType: 'AMBULANCE',
      activeAlertId: 'ALT-123',
    );

    await tester.binding.setSurfaceSize(const Size(390, 844));
    await tester.pumpWidget(
      MaterialApp(
        theme: buildDriverHudTheme(),
        home: Scaffold(
          body: ActionBanner(
            state: state,
            busy: false,
            onAcknowledge: () {},
            languageCode: 'en',
            wsStatus: DriverWsStatus.connected,
          ),
        ),
      ),
    );
    await tester.pump();

    expect(find.text('Emergency approaching. Move left when safe.'), findsOneWidget);
    expect(find.text('ACKNOWLEDGE ADVISORY (WHEN SAFE)'), findsOneWidget);
  });
}
