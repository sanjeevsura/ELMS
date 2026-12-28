import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:emergency_app/main.dart';
import 'package:emergency_app/models/elms_models.dart';
import 'package:emergency_app/services/emergency_controller.dart';
import 'package:emergency_app/services/api_client.dart';
import 'package:emergency_app/services/ws_service.dart';

class FakeEmergencyWsService extends EmergencyWsService {
  @override
  void connect(String host, {String vehicleId = 'AMB001'}) {}

  @override
  void disconnect() {}
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('Emergency update preserves actual GPS fix time', () async {
    final fix = DateTime.utc(2026, 12, 28, 8, 30);
    final api = EmergencyApiClient(
      httpClient: MockClient((request) async {
        expect(
          jsonDecode(request.body)['client_timestamp'],
          fix.toIso8601String(),
        );
        return http.Response('{}', 200);
      }),
    );
    await api.updateEmergencyLocation(
      host: 'localhost:8000',
      emergencyId: 'AMB001',
      emergencyType: EmergencyType.ambulance,
      latitude: 12,
      longitude: 77,
      heading: 90,
      speedKmh: 30,
      observedAt: fix,
    );
  });

  test('normalizeHost validates and strips schemes cleanly', () {
    expect(EmergencyController.normalizeHost('10.0.2.2:8000'), '10.0.2.2:8000');
    expect(
      EmergencyController.normalizeHost('http://192.168.1.25:8000/'),
      '192.168.1.25:8000',
    );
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
        ],
      ],
    });
    expect(pts.length, 4);
    expect(pts.first.latitude, closeTo(12.9716, 1e-6));
    expect(pts.first.longitude, closeTo(77.5946, 1e-6));
  });

  test('Changing emergency type preserves registered vehicle ID AMB001', () {
    final controller = EmergencyController(wsService: FakeEmergencyWsService());
    expect(controller.corridor.emergencyId, 'AMB001');
    controller.setEmergencyType(EmergencyType.fire);
    expect(controller.emergencyType, EmergencyType.fire);
    expect(controller.corridor.emergencyId, 'AMB001');
    controller.dispose();
  });

  testWidgets(
    'ELMS Command HUD renders without overflow on standard and compact viewports',
    (tester) async {
      SharedPreferences.setMockInitialValues({
        'elms_backend_host': '10.0.2.2:8000',
      });
      final controller = EmergencyController(
        wsService: FakeEmergencyWsService(),
      );

      for (final size in const [Size(390, 844), Size(320, 640)]) {
        await tester.binding.setSurfaceSize(size);
        await tester.pumpWidget(ElmsEmergencyApp(controller: controller));
        await tester.pump();

        expect(find.text('AMB001'), findsWidgets);
        expect(find.text('START EMERGENCY MISSION'), findsOneWidget);
        expect(find.text('Demo Traffic Sim'), findsOneWidget);
        expect(find.text('Real GPS'), findsOneWidget);
      }

      controller.dispose();
    },
  );

  testWidgets(
    'START EMERGENCY MISSION opens Mission Activation Flow with locked AMB001',
    (tester) async {
      SharedPreferences.setMockInitialValues({
        'elms_backend_host': '10.0.2.2:8000',
      });
      final controller = EmergencyController(
        wsService: FakeEmergencyWsService(),
      );

      await tester.binding.setSurfaceSize(const Size(390, 844));
      await tester.pumpWidget(ElmsEmergencyApp(controller: controller));
      await tester.pump();

      await tester.tap(find.text('START EMERGENCY MISSION'));
      await tester.pumpAndSettle();

      expect(find.text('Select Emergency Type'), findsOneWidget);
      expect(find.text('LOCKED'), findsOneWidget);
      expect(find.text('AMBULANCE'), findsWidgets);
      expect(find.text('FIRE'), findsOneWidget);
      expect(find.text('POLICE'), findsOneWidget);
      expect(find.text('CONFIRM & ACTIVATE MISSION'), findsOneWidget);

      await tester.tap(find.text('FIRE'));
      await tester.pump();
      expect(controller.corridor.emergencyId, 'AMB001');

      controller.dispose();
    },
  );
}
