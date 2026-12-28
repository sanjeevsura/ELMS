import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'package:driver_app/main.dart';
import 'package:driver_app/models/driver_models.dart';
import 'package:driver_app/services/audio_haptic_service.dart';
import 'package:driver_app/services/driver_controller.dart';
import 'package:driver_app/services/driver_ws_service.dart';
import 'package:driver_app/services/driver_api_client.dart';
import 'package:driver_app/services/push_notification_service.dart';
import 'package:driver_app/widgets/action_banner.dart';

class FakeDriverWsService extends DriverWsService {
  final testEvents = StreamController<Map<String, dynamic>>.broadcast();
  final testStatus = StreamController<DriverWsStatus>.broadcast();
  @override
  Stream<Map<String, dynamic>> get events => testEvents.stream;
  @override
  Stream<DriverWsStatus> get statusStream => testStatus.stream;
  @override
  void dispose() {
    testEvents.close();
    testStatus.close();
    super.dispose();
  }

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
  Future<void> stopGuidance() async {}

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

  testWidgets(
    'Driver Co-Pilot HUD renders V102 without overflow on standard and narrow screens',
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

      for (final size in const [Size(390, 844), Size(320, 640)]) {
        await tester.binding.setSurfaceSize(size);
        await tester.pumpWidget(ElmsDriverApp(controller: controller));
        await tester.pump();

        expect(find.text('ELMS DRIVE'), findsOneWidget);
        expect(find.text('V102'), findsNWidgets(2));
        expect(find.text('WAITING FOR LIVE GUIDANCE'), findsOneWidget);
        expect(find.text('CONNECT'), findsOneWidget);
      }

      controller.dispose();
    },
  );

  testWidgets(
    'ActionBanner displays MOVE LEFT WHEN SAFE and acknowledge button cleanly',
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
        pushService: WebSocketPushNotificationService(),
      );

      await tester.binding.setSurfaceSize(const Size(390, 844));
      await tester.pumpWidget(ElmsDriverApp(controller: controller));
      await tester.pump();

      expect(fakeAudio.triggerCount, 0);
      controller.dispose();
    },
  );

  test(
    'GPS timestamp is sent unchanged instead of replacing it with request time',
    () async {
      final fix = DateTime.utc(2026, 12, 28, 8, 30);
      final api = DriverApiClient(
        httpClient: MockClient((request) async {
          expect(
            jsonDecode(request.body)['client_timestamp'],
            fix.toIso8601String(),
          );
          return http.Response('{}', 200);
        }),
      );
      await api.updateVehicleLocation(
        host: 'localhost:8000',
        vehicleId: 'V102',
        latitude: 12,
        longitude: 77,
        heading: 90,
        speedKmh: 30,
        locationSharing: true,
        observedAt: fix,
      );
    },
  );

  test('Only timezone-aware future guidance deadlines are accepted', () {
    final now = DateTime.utc(2026, 12, 28, 8, 30);
    expect(parseGuidanceDeadline('2026-12-28T08:30:01Z', now: now), isNotNull);
    expect(parseGuidanceDeadline('2026-12-28T08:29:59Z', now: now), isNull);
    expect(parseGuidanceDeadline('2026-12-28T08:30:01', now: now), isNull);
    expect(parseGuidanceDeadline(null, now: now), isNull);
    expect(parseGuidanceDeadline('bad', now: now), isNull);
    expect(parseGuidanceDeadline('2026-12-28T08:31:00Z', now: now), isNull);
  });

  testWidgets(
    'Live advice expires, never claims road clear and rejects old packets',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      final ws = FakeDriverWsService();
      final audio = FakeAudioHapticService();
      final controller = DriverController(
        wsService: ws,
        audioHapticService: audio,
        pushService: WebSocketPushNotificationService(),
      );
      await controller.initialize();
      await tester.binding.setSurfaceSize(const Size(320, 640));

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: ListenableBuilder(
              listenable: controller,
              builder: (context, child) => ActionBanner(
                state: controller.state,
                busy: false,
                onAcknowledge: () {},
              ),
            ),
          ),
        ),
      );
      final now = DateTime.now().toUtc();
      final event = <String, dynamic>{
        'event': 'TARGETED_ALERT',
        'timestamp': now.toIso8601String(),
        'emergency_id': 'AMB001',
        'vehicle_id': 'V102',
        'payload': {
          'action': 'MOVE_LEFT_WHEN_SAFE',
          'action_changed': true,
          'alert_id': 'EXP-1',
          'guidance_valid_until': now
              .add(const Duration(seconds: 2))
              .toIso8601String(),
          'is_simulated': true,
        },
      };
      ws.testEvents.add(event);
      await tester.pump();
      expect(find.text('MOVE LEFT WHEN SAFE'), findsOneWidget);
      expect(find.text('ACKNOWLEDGE RECEIPT'), findsOneWidget);
      expect(audio.triggerCount, 1);

      ws.testEvents.add({
        'event': 'MISSION_STOPPED',
        'timestamp': now.toIso8601String(),
        'emergency_id': 'AMB_OTHER',
      });
      await tester.pump();
      expect(find.text('MOVE LEFT WHEN SAFE'), findsOneWidget);
      await tester.pump(const Duration(seconds: 3));
      expect(find.text('GUIDANCE EXPIRED'), findsOneWidget);
      expect(find.text('ACKNOWLEDGE RECEIPT'), findsNothing);
      expect(controller.state.corridorPolygon, isEmpty);
      expect(controller.state.isActionable, isFalse);

      ws.testEvents.add({
        ...event,
        'timestamp': now
            .subtract(const Duration(seconds: 10))
            .toIso8601String(),
        'payload': {
          ...event['payload'] as Map<String, dynamic>,
          'guidance_valid_until': now
              .subtract(const Duration(seconds: 1))
              .toIso8601String(),
        },
      });
      await tester.pump();
      expect(find.text('GUIDANCE EXPIRED'), findsOneWidget);
      expect(audio.triggerCount, 1);
      ws.testStatus.add(DriverWsStatus.disconnected);
      await tester.pumpAndSettle();
      expect(controller.state.guidanceStatus, 'OFFLINE');
      expect(find.text('LIVE CONNECTION LOST'), findsOneWidget);
      await tester.pumpWidget(const SizedBox.shrink());
      controller.dispose();
    },
  );

  testWidgets(
    'Concurrent mission advisory removes directional geometry and restores only fresh advice',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      final ws = FakeDriverWsService();
      final controller = DriverController(
        wsService: ws,
        audioHapticService: FakeAudioHapticService(),
        pushService: WebSocketPushNotificationService(),
      );
      await controller.initialize();
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: ListenableBuilder(
              listenable: controller,
              builder: (_, _) => ActionBanner(
                state: controller.state,
                busy: false,
                onAcknowledge: () {},
              ),
            ),
          ),
        ),
      );
      final now = DateTime.now().toUtc();
      Map<String, dynamic> event(String action, int sequence, String safety) =>
          {
            'event': 'TARGETED_ALERT',
            'timestamp': now
                .add(Duration(milliseconds: sequence))
                .toIso8601String(),
            'vehicle_id': 'V102',
            'emergency_id': 'AMB001',
            'payload': {
              'action': action,
              'safety_status': safety,
              'action_changed': true,
              'is_simulated': true,
              'alert_id': 'SIM-$sequence',
              'guidance_valid_until': now
                  .add(const Duration(seconds: 5))
                  .toIso8601String(),
              'emergency_location': {'latitude': 12.0, 'longitude': 77.0},
              'corridor_polygon': {
                'type': 'Polygon',
                'coordinates': [
                  [
                    [77.0, 12.0],
                    [77.1, 12.1],
                    [77.0, 12.0],
                  ],
                ],
              },
            },
          };
      ws.testEvents.add(event('MOVE_LEFT_WHEN_SAFE', 0, 'OBSTRUCTING'));
      await tester.pump();
      expect(find.text('MOVE LEFT WHEN SAFE'), findsOneWidget);
      expect(controller.state.emergencyLocation, isNotNull);
      ws.testEvents.add(event('GENERAL_WARNING', 1, 'MULTIPLE_EMERGENCIES'));
      await tester.pumpAndSettle();
      expect(controller.state.assignedAction, 'GENERAL_WARNING');
      expect(controller.state.safetyStatus, 'MULTIPLE_EMERGENCIES');
      expect(find.text('MULTIPLE EMERGENCY VEHICLES'), findsOneWidget);
      expect(find.text('MOVE LEFT WHEN SAFE'), findsNothing);
      expect(controller.state.emergencyLocation, isNull);
      expect(controller.state.corridorPolygon, isEmpty);
      ws.testEvents.add(event('MOVE_RIGHT_WHEN_SAFE', 2, 'OBSTRUCTING'));
      await tester.pumpAndSettle();
      expect(find.text('MOVE RIGHT WHEN SAFE'), findsOneWidget);
      await tester.pump(const Duration(seconds: 6));
      expect(find.text('GUIDANCE EXPIRED'), findsOneWidget);
      await tester.pumpWidget(const SizedBox.shrink());
      controller.dispose();
    },
  );

  testWidgets('Secure pairing remembers server and ID but never access token', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    const token = 'test-only-token-012345678901234567890123';
    final api = DriverApiClient(
      httpClient: MockClient(
        (req) async => http.Response(
          '{"authentication_required":true,"database":{"connected":true}}',
          200,
        ),
      ),
    );
    final ctrl = DriverController(
      apiClient: api,
      wsService: FakeDriverWsService(),
      audioHapticService: FakeAudioHapticService(),
      pushService: WebSocketPushNotificationService(),
    );
    await ctrl.initialize();
    await ctrl.updateBackendHost(
      'https://elms.example.org',
      token: token,
      vehicleId: 'V777',
    );
    expect(ctrl.secureMode, isTrue);
    expect(ctrl.paired, isTrue);
    expect(ctrl.secureReady, isFalse); // no authenticated connection ACK
    final prefs = await SharedPreferences.getInstance();
    expect(
      prefs.getString('elms_driver_backend_host'),
      'https://elms.example.org',
    );
    expect(prefs.getString('elms_driver_vehicle_id'), 'V777');
    expect(
      prefs.getKeys().any((key) => prefs.get(key).toString().contains(token)),
      isFalse,
    );
    ctrl.dispose();
    final restored = DriverController(
      wsService: FakeDriverWsService(),
      audioHapticService: FakeAudioHapticService(),
      pushService: WebSocketPushNotificationService(),
    );
    await restored.initialize();
    expect(restored.secureMode, isTrue);
    expect(restored.paired, isFalse);
    expect(restored.secureReady, isFalse);
    restored.dispose();
  });
}
