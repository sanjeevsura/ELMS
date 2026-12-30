import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:latlong2/latlong.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:emergency_app/core/theme/hud_theme.dart';
import 'package:emergency_app/main.dart';
import 'package:emergency_app/models/elms_models.dart';
import 'package:emergency_app/screens/mission_report_screen.dart';
import 'package:emergency_app/screens/readiness_hub_screen.dart';
import 'package:emergency_app/services/emergency_controller.dart';
import 'package:emergency_app/services/facility_repository.dart';
import 'package:emergency_app/services/voice_assistant_service.dart';
import 'package:emergency_app/services/ws_service.dart';

class FakeEmergencyWsService extends EmergencyWsService {
  @override
  void connect(String host, {String vehicleId = 'AMB001', String? authToken}) {}

  @override
  void disconnect() {}
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('normalizeHost validates and strips schemes cleanly', () {
    expect(EmergencyController.normalizeHost('10.0.2.2:8000'), '10.0.2.2:8000');
    expect(EmergencyController.normalizeHost('http://192.168.1.25:8000/'), '192.168.1.25:8000');
    expect(EmergencyController.normalizeHost(''), isNull);
    expect(EmergencyController.normalizeHost('bad host'), isNull);
  });

  test('CorridorState parses GeoJSON polygon coordinates correctly', () {
    final pts = CorridorState.parsePolygon({
      'type': 'Polygon',
      'coordinates': [
        [
          [77.5946, 12.9716],
          [77.5950, 12.9716],
          [77.5950, 12.9717],
          [77.5946, 12.9716],
        ]
      ],
    });
    expect(pts.length, 4);
    expect(pts.first.latitude, closeTo(12.9716, 1e-6));
    expect(pts.first.longitude, closeTo(77.5946, 1e-6));
  });

  test('Design palette forbids pure black and dark-blue backgrounds', () {
    expect(ElmsPalette.day.background, const Color(0xFFF7F8F2));
    expect(ElmsPalette.day.surface, const Color(0xFFFFFFFF));
    expect(ElmsPalette.lowLight.background, isNot(const Color(0xFF000000)));
    expect(ElmsPalette.lowLight.background, isNot(const Color(0xFF090D16)));
  });

  test('Changing emergency type preserves registered vehicle ID AMB001', () {
    final controller = EmergencyController(wsService: FakeEmergencyWsService());
    expect(controller.corridor.emergencyId, 'AMB001');
    controller.setEmergencyType(EmergencyType.fire);
    expect(controller.emergencyType, EmergencyType.fire);
    expect(controller.corridor.emergencyId, 'AMB001');
    controller.dispose();
  });

  testWidgets('ELMS Command renders without overflow on compact, standard, and large viewports',
      (tester) async {
    SharedPreferences.setMockInitialValues({'elms_backend_host': '10.0.2.2:8000'});
    final controller = EmergencyController(wsService: FakeEmergencyWsService());

    for (final size in const [
      Size(320, 640),
      Size(360, 800),
      Size(412, 915),
      Size(768, 1024),
      Size(1280, 800),
    ]) {
      await tester.binding.setSurfaceSize(size);
      await tester.pumpWidget(ElmsEmergencyApp(controller: controller));
      await tester.pump();

      expect(find.text('AMB001'), findsWidgets);
      expect(find.text('START EMERGENCY MISSION'), findsOneWidget);
      expect(find.text('Demo Traffic Sim'), findsOneWidget);
      expect(find.text('Real GPS'), findsOneWidget);
    }

    controller.dispose();
  });

  testWidgets('START EMERGENCY MISSION opens Mission Activation with mode, destination, and locked AMB001',
      (tester) async {
    SharedPreferences.setMockInitialValues({'elms_backend_host': '10.0.2.2:8000'});
    final controller = EmergencyController(wsService: FakeEmergencyWsService());

    await tester.binding.setSurfaceSize(const Size(390, 844));
    await tester.pumpWidget(ElmsEmergencyApp(controller: controller));
    await tester.pump();

    await tester.tap(find.text('START EMERGENCY MISSION'));
    await tester.pumpAndSettle();

    expect(find.text('Select Emergency Type'), findsOneWidget);
    expect(find.text('LOCKED'), findsOneWidget);
    expect(find.text('Live Prototype'), findsOneWidget);
    expect(find.text('Research Sim'), findsOneWidget);
    expect(find.text('AMBULANCE'), findsWidgets);
    expect(find.text('FIRE'), findsOneWidget);
    expect(find.text('POLICE'), findsOneWidget);
    expect(find.text('CONFIRM & ACTIVATE MISSION'), findsOneWidget);

    await tester.tap(find.text('FIRE'));
    await tester.pump();
    expect(controller.corridor.emergencyId, 'AMB001');

    controller.dispose();
  });

  testWidgets('Readiness Hub and Mission Report screens render cleanly', (tester) async {
    SharedPreferences.setMockInitialValues({'elms_backend_host': '10.0.2.2:8000'});
    final controller = EmergencyController(wsService: FakeEmergencyWsService());

    await tester.binding.setSurfaceSize(const Size(390, 844));
    await tester.pumpWidget(
      MaterialApp(
        theme: buildEmergencyHudTheme(),
        home: ReadinessHubScreen(controller: controller),
      ),
    );
    await tester.pump();
    expect(find.text('System Readiness Hub'), findsOneWidget);
    expect(find.text('Backend Authoritative API'), findsOneWidget);
    expect(find.text('MongoDB Geospatial Store'), findsOneWidget);

    const report = MissionReportModel(
      emergencyId: 'AMB001',
      vehicleId: 'AMB001',
      emergencyType: 'AMBULANCE',
      status: 'STOPPED',
      isSimulated: false,
      durationSec: 125.0,
      totalAlertsDispatched: 4,
      uniqueInstructedVehicles: 2,
      providerAcceptedCount: 4,
      confirmedDeviceReceipts: 2,
      displayedCount: 2,
      acknowledgedCount: 1,
      ackRoundtripMeanMs: 320.0,
      ackRoundtripMaxMs: 410.0,
      advisoryNote: 'Acknowledgements confirm device receipt only, not physical lane clearance.',
      rawJson: {'emergency_id': 'AMB001'},
    );
    await tester.pumpWidget(
      MaterialApp(
        theme: buildEmergencyHudTheme(),
        home: const MissionReportScreen(report: report),
      ),
    );
    await tester.pump();
    expect(find.text('Mission Completion Report'), findsOneWidget);
    expect(find.text('AMB001 · AMBULANCE'), findsOneWidget);
    expect(find.text('COPY ANONYMIZED REPORT (JSON)'), findsOneWidget);

    controller.dispose();
  });

  test('CommandVoiceAssistant parses deterministic EN/TE/TA intents safely', () {
    final assistant = CommandVoiceAssistant();

    final startRes = assistant.parseCommand(
      'Start mission',
      missionActive: false,
      vehicleId: 'AMB001',
      backendReachable: true,
    );
    expect(startRes.intent, CommandVoiceIntent.startMission);
    expect(startRes.requiresConfirmation, isTrue);

    final teRes = assistant.parseCommand(
      'Switch to Telugu',
      missionActive: false,
      vehicleId: 'AMB001',
      backendReachable: true,
    );
    expect(teRes.intent, CommandVoiceIntent.changeLanguage);
    expect(teRes.languageTarget, 'te');

    final etaRes = assistant.parseCommand(
      'How far is the destination',
      missionActive: true,
      vehicleId: 'AMB001',
      backendReachable: true,
      destDistanceKm: 2.4,
      destEtaMin: 5.0,
    );
    expect(etaRes.intent, CommandVoiceIntent.distanceEta);
    expect(etaRes.spokenReply, contains('2.4'));
  });

  test('FacilityRepository loads offline regional hospitals without verified capabilities',
      () async {
    final repo = FacilityRepository(
      assetLoader: () => File('assets/facilities_in.json').readAsString(),
    );
    final hospitals = await repo.getNearbyOffline(
      origin: const LatLng(12.9716, 77.5946),
      facilityType: 'HOSPITAL',
      limit: 5,
    );
    expect(hospitals, isNotEmpty);
    expect(hospitals.first.offlineCached, isTrue);
    expect(hospitals.first.capabilitiesVerified, isFalse);
    expect(hospitals.first.bedAvailabilityKnown, isFalse);
  });
}
