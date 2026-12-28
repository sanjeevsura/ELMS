import 'dart:convert';
import 'dart:async';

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
import 'package:emergency_app/widgets/destination_picker.dart';
import 'package:emergency_app/widgets/emergency_map.dart';
import 'package:latlong2/latlong.dart';
import 'package:emergency_app/services/location_service.dart';

class FakeEmergencyWsService extends EmergencyWsService {
  final testEvents = StreamController<Map<String, dynamic>>.broadcast();
  final testStatus = StreamController<WsConnectionStatus>.broadcast();
  @override
  Stream<Map<String, dynamic>> get events => testEvents.stream;
  @override
  Stream<WsConnectionStatus> get statusStream => testStatus.stream;
  @override
  void dispose() {
    testEvents.close();
    testStatus.close();
    super.dispose();
  }

  @override
  void connect(String host, {String vehicleId = 'AMB001'}) {}

  @override
  void disconnect() {}
}

class FakeEmergencyLocation extends EmergencyLocationService {
  void Function(DeviceLocationResult)? onFix;
  bool failCurrent = false;
  int currentRequests = 0;
  DeviceLocationResult sample() => DeviceLocationResult(
    latitude: 12.0,
    longitude: 77.0,
    speedKmh: 35,
    heading: 90,
    accuracyM: 3,
    observedAt: DateTime.now().toUtc(),
  );
  @override
  Future<DeviceLocationResult?> getCurrentPosition() async {
    currentRequests++;
    if (failCurrent) throw TimeoutException('synthetic GPS timeout');
    return sample();
  }

  @override
  Future<GpsStatusSnapshot> checkStatus() async => const GpsStatusSnapshot(
    serviceEnabled: true,
    permissionLabel: 'GRANTED',
    available: true,
  );
  @override
  Future<void> startTracking({
    required void Function(DeviceLocationResult) onPosition,
    required void Function(String) onError,
  }) async {
    onFix = onPosition;
  }

  @override
  Future<void> stopTracking() async {}
}

Map<String, dynamic> liveSnapshot(DateTime stamp, {int validSeconds = 4}) => {
  'status': 'ACTIVE',
  'telemetry_status': 'FRESH',
  'mission_updated_at': stamp.toIso8601String(),
  'mission_started_at': stamp.toIso8601String(),
  'location_observed_at': stamp.toIso8601String(),
  'corridor_valid_until': stamp
      .add(Duration(seconds: validSeconds))
      .toIso8601String(),
  'corridor': {
    'smoothed_location': {'latitude': 12.0, 'longitude': 77.0},
    'effective_heading': 90,
    'speed_kmh': 35,
    'waypoints': [
      {'latitude': 12.0, 'longitude': 77.001, 'distance_m': 100},
    ],
    'corridor_polygon': {
      'type': 'Polygon',
      'coordinates': [
        [
          [77, 12],
          [77.001, 12.001],
          [77, 12],
        ],
      ],
    },
  },
  'summary': {'nearby_count': 1, 'obstructing_count': 1, 'instructed_count': 1},
};

void main() {
  test('Command map differentiates ambulance, fire and police', () {
    expect(commandEmergencyMapIcon(EmergencyType.ambulance), Icons.medical_services_outlined);
    expect(commandEmergencyMapIcon(EmergencyType.fire), Icons.local_fire_department_outlined);
    expect(commandEmergencyMapIcon(EmergencyType.police), Icons.local_police_outlined);
  });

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

  testWidgets(
    'Mission uses a fresh already-observed GPS fix without a second blocking GPS request',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      final gps = FakeEmergencyLocation()..failCurrent = true;
      final fix = gps.sample();
      Map<String, dynamic>? submitted;
      final ctrl = EmergencyController(
        wsService: FakeEmergencyWsService(),
        locationService: gps,
        apiClient: EmergencyApiClient(
          httpClient: MockClient((request) async {
            if (request.url.path.endsWith('/start')) {
              submitted = jsonDecode(request.body) as Map<String, dynamic>;
              return http.Response(
                jsonEncode(liveSnapshot(fix.observedAt)),
                200,
              );
            }
            return http.Response('{}', 200);
          }),
        ),
      );
      await ctrl.initialize();
      await ctrl.toggleRealGps(true);
      gps.onFix!(fix);
      await tester.pump();
      await ctrl.startMission();
      expect(gps.currentRequests, 0);
      expect(submitted?['client_timestamp'], fix.observedAt.toIso8601String());
      expect(ctrl.corridor.active, isTrue);
      ctrl.dispose();
    },
  );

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

  testWidgets(
    'Command corridor expiry and pause hide geometry; fresh explicit resume restores it',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      final ws = FakeEmergencyWsService();
      final gps = FakeEmergencyLocation();
      var starts = 0;
      var pauses = 0;
      var resumes = 0;
      var stops = 0;
      String? resumeGeneration;
      final stamp = DateTime.now().toUtc();
      final api = EmergencyApiClient(
        httpClient: MockClient((req) async {
          if (req.url.path.endsWith('/profile'))
            return http.Response(
              '{"emergency_id":"AMB001","emergency_type":"AMBULANCE"}',
              200,
            );
          if (req.url.path == '/health')
            return http.Response(
              '{"authentication_required":true,"database":{"connected":true}}',
              200,
            );
          if (req.url.path.endsWith('/corridor'))
            return http.Response('{}', 404);
          if (req.url.path.endsWith('/start')) {
            starts++;
            return http.Response(
              jsonEncode(liveSnapshot(stamp, validSeconds: 2)),
              200,
            );
          }
          if (req.url.path.endsWith('/pause')) {
            pauses++;
            return http.Response(
              jsonEncode({
                'status': 'ACTIVE',
                'telemetry_status': 'PAUSED',
                'pause_generation': 'pause-test-generation',
                'mission_updated_at': stamp
                    .add(const Duration(milliseconds: 10))
                    .toIso8601String(),
              }),
              200,
            );
          }
          if (req.url.path.endsWith('/update')) {
            resumes++;
            resumeGeneration = jsonDecode(req.body)['resume_generation'];
            return http.Response(
              jsonEncode(
                liveSnapshot(
                  stamp.add(const Duration(milliseconds: 20)),
                  validSeconds: 10,
                ),
              ),
              200,
            );
          }
          if (req.url.path.endsWith('/stop')) {
            stops++;
            return http.Response(
              jsonEncode({
                'status': 'STOPPED',
                'stopped_at': stamp
                    .add(const Duration(milliseconds: 30))
                    .toIso8601String(),
              }),
              200,
            );
          }
          return http.Response('{}', 400);
        }),
      );
      final ctrl = EmergencyController(
        apiClient: api,
        wsService: ws,
        locationService: gps,
      );
      await ctrl.initialize();
      await ctrl.updateBackendHost(
        'https://elms.example.org',
        token: 'synthetic-only-token-01234567890123456789012345',
      );
      ws.testStatus.add(WsConnectionStatus.connected);
      for (var i = 0; i < 20 && !ctrl.missionStatusKnown; i++) {
        await tester.pump(const Duration(milliseconds: 20));
      }
      expect(ctrl.missionStatusKnown, isTrue);
      await ctrl.toggleRealGps(true);
      await ctrl.startMission();
      expect(starts, 1);
      expect(ctrl.corridorFresh, isTrue);
      expect(ctrl.corridor.polygonPoints, isNotEmpty);
      await tester.pump(const Duration(seconds: 3));
      expect(ctrl.corridor.active, isTrue);
      expect(ctrl.missionPhase, MissionPhase.stale);
      expect(ctrl.corridor.polygonPoints, isEmpty);
      await ctrl.toggleRealGps(false);
      expect(pauses, 1);
      expect(ctrl.corridor.active, isTrue);
      expect(ctrl.missionPhase, MissionPhase.paused);
      expect(ctrl.corridor.polygonPoints, isEmpty);
      ws.testEvents.add({
        'event': 'CORRIDOR_UPDATE',
        'emergency_id': 'AMB001',
        'payload': liveSnapshot(stamp, validSeconds: 10),
      });
      await tester.pump(const Duration(milliseconds: 10));
      expect(ctrl.missionPhase, MissionPhase.paused);
      expect(ctrl.corridor.polygonPoints, isEmpty);
      await ctrl.toggleRealGps(true);
      gps.onFix!(gps.sample());
      for (var i = 0; i < 20 && !ctrl.corridorFresh; i++) {
        await tester.pump(const Duration(milliseconds: 20));
      }
      expect(resumes, 1);
      expect(resumeGeneration, 'pause-test-generation');
      expect(ctrl.corridorFresh, isTrue);
      expect(ctrl.corridor.polygonPoints, isNotEmpty);
      await ctrl.stopMission();
      expect(stops, 1);
      expect(ctrl.corridor.active, isFalse);
      ws.testEvents.add({
        'event': 'CORRIDOR_UPDATE',
        'emergency_id': 'AMB001',
        'payload': liveSnapshot(
          stamp.add(const Duration(milliseconds: 20)),
          validSeconds: 10,
        ),
      });
      await tester.pump(const Duration(milliseconds: 20));
      expect(
        ctrl.corridor.active,
        isFalse,
      ); // delayed packet cannot resurrect stop
      ctrl.dispose();
    },
  );

  testWidgets(
    'Secure re-pair restores active stale mission, never starts another one automatically',
    (tester) async {
      SharedPreferences.setMockInitialValues({
        'elms_backend_host': 'https://elms.example.org',
      });
      final ws = FakeEmergencyWsService();
      var requests = 0;
      final stamp = DateTime.now().toUtc();
      final api = EmergencyApiClient(
        httpClient: MockClient((req) async {
          if (req.url.path.endsWith('/profile'))
            return http.Response(
              '{"emergency_id":"AMB001","emergency_type":"AMBULANCE"}',
              200,
            );
          if (req.url.path == '/health')
            return http.Response(
              '{"authentication_required":true,"database":{"connected":true}}',
              200,
            );
          if (req.url.path.endsWith('/corridor')) {
            requests++;
            return http.Response(
              jsonEncode({
                'status': 'ACTIVE',
                'telemetry_status': 'STALE',
                'mission_updated_at': stamp.toIso8601String(),
                'location_observed_at': stamp
                    .subtract(const Duration(seconds: 30))
                    .toIso8601String(),
                'location': {
                  'type': 'Point',
                  'coordinates': [77, 12],
                },
                'predicted_path': [],
                'corridor_polygon': null,
              }),
              200,
            );
          }
          return http.Response('{}', 400);
        }),
      );
      final ctrl = EmergencyController(
        apiClient: api,
        wsService: ws,
        locationService: FakeEmergencyLocation(),
      );
      await ctrl.initialize();
      expect(ctrl.missionStatusKnown, isFalse);
      expect(ctrl.missionPhase, MissionPhase.checking);
      await ctrl.updateBackendHost(
        'https://elms.example.org',
        token: 'synthetic-only-token-01234567890123456789012345',
      );
      ws.testStatus.add(WsConnectionStatus.connected);
      for (var i = 0; i < 20 && !ctrl.missionStatusKnown; i++) {
        await tester.pump(const Duration(milliseconds: 20));
      }
      expect(requests, 1);
      expect(ctrl.corridor.active, isTrue);
      expect(ctrl.missionPhase, MissionPhase.stale);
      expect(ctrl.corridor.polygonPoints, isEmpty);
      expect(ctrl.corridorFresh, isFalse);
      await ctrl.startMission();
      expect(requests, 1);
      ctrl.dispose();
    },
  );

  test('Optional destination rejects missing, nonfinite and out of range coordinates', () {
    expect(parseMissionDestination('', '77'), isNull);
    expect(parseMissionDestination('NaN', '77'), isNull);
    expect(parseMissionDestination('12', 'Infinity'), isNull);
    expect(parseMissionDestination('91', '77'), isNull);
    expect(parseMissionDestination('12', '181'), isNull);
    expect(
      parseMissionDestination('12.345', '77.678'),
      const LatLng(12.345, 77.678),
    );
  });

  test(
    'Mission start API transmits chosen coordinates without a fabricated route',
    () async {
      Map<String, dynamic>? payload;
      final api = EmergencyApiClient(
        httpClient: MockClient((req) async {
          payload = jsonDecode(req.body) as Map<String, dynamic>;
          return http.Response('{"status":"ACTIVE"}', 200);
        }),
      );
      await api.startEmergency(
        host: '127.0.0.1:8000',
        emergencyId: 'AMB001',
        emergencyType: EmergencyType.ambulance,
        latitude: 12,
        longitude: 77,
        heading: 90,
        speedKmh: 30,
        destination: const LatLng(12.3, 77.4),
        observedAt: DateTime.utc(2026, 12, 28, 12),
      );
      expect(payload!['destination'], {'latitude': 12.3, 'longitude': 77.4});
      expect(payload!['client_timestamp'], '2026-12-28T12:00:00.000Z');
      await api.startEmergency(
        host: '127.0.0.1:8000',
        emergencyId: 'AMB001',
        emergencyType: EmergencyType.ambulance,
        latitude: 12,
        longitude: 77,
        heading: 90,
        speedKmh: 30,
      );
      expect(payload!.containsKey('destination'), isFalse);
    },
  );

  testWidgets(
    'Destination modal works with manual fallback and invalid input cannot confirm',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(390, 844));
      LatLng? selection;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (context) => TextButton(
                onPressed: () async {
                  selection = await showDialog<LatLng>(
                    context: context,
                    builder: (_) => const DestinationPicker(),
                  );
                },
                child: const Text('Open picker'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Open picker'));
      await tester.pumpAndSettle();
      final setButton = find.widgetWithText(FilledButton, 'Set destination');
      expect(tester.widget<FilledButton>(setButton).onPressed, isNull);
      await tester.enterText(
        find.byKey(const Key('destination_latitude')),
        '91',
      );
      await tester.enterText(
        find.byKey(const Key('destination_longitude')),
        '77.4',
      );
      await tester.pumpAndSettle();
      expect(tester.widget<FilledButton>(setButton).onPressed, isNull);
      await tester.enterText(
        find.byKey(const Key('destination_latitude')),
        '12.3',
      );
      await tester.pumpAndSettle();
      expect(tester.widget<FilledButton>(setButton).onPressed, isNotNull);
      await tester.tap(setButton);
      await tester.pumpAndSettle();
      expect(selection, const LatLng(12.3, 77.4));
    },
  );
}
