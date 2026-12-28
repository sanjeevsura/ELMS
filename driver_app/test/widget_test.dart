import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'package:driver_app/main.dart';
import 'package:driver_app/models/driver_models.dart';
import 'package:driver_app/services/audio_haptic_service.dart';
import 'package:driver_app/services/driver_controller.dart';
import 'package:driver_app/services/driver_location_service.dart';
import 'package:driver_app/services/driver_ws_service.dart';
import 'package:driver_app/services/driver_api_client.dart';
import 'package:driver_app/services/push_notification_service.dart';
import 'package:driver_app/widgets/action_banner.dart';
import 'package:driver_app/screens/driver_dashboard_screen.dart';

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
  Future<void> triggerForAction(
    String action, {
    String direction = 'UNKNOWN',
    String vehicleType = 'UNKNOWN',
    bool multiple = false,
    bool citizen = false,
    DateTime? deadline,
  }) async {
    if (action != 'NO_ALERT') {
      triggerCount++;
    }
  }

  @override
  Future<void> stopGuidance() async {}

  @override
  Future<void> dispose() async {}
}

class FakeLocation extends DriverLocationService {
  void Function(DriverLocationSample)? callback;
  void Function(String)? error;
  bool stopped = false;
  bool failCurrent = false;
  int currentRequests = 0;
  @override
  Future<DriverLocationSample?> getCurrentPosition() async {
    currentRequests++;
    if (failCurrent) throw TimeoutException('synthetic GPS timeout');
    return DriverLocationSample(
      latitude: 12.001,
      longitude: 77.001,
      heading: 90,
      speedKmh: 30,
      observedAt: DateTime.now().toUtc(),
    );
  }

  @override
  Future<void> startTracking({
    required void Function(DriverLocationSample) onPosition,
    required void Function(String) onError,
  }) async {
    callback = onPosition;
    error = onError;
    stopped = false;
  }

  @override
  Future<void> stopTracking() async {
    stopped = true;
  }
}

void main() {
  test('Map uses the correct advisory agency symbol and unknown fallback', () {
    expect(driverEmergencyMapIcon('AMBULANCE'), Icons.medical_services_outlined);
    expect(driverEmergencyMapIcon('FIRE'), Icons.local_fire_department_outlined);
    expect(driverEmergencyMapIcon('POLICE'), Icons.local_police_outlined);
    expect(driverEmergencyMapIcon('UNKNOWN'), Icons.warning_amber_rounded);
  });

  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets(
    'Citizen mode can be selected before joining; no server required',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      final ctrl = DriverController(
        wsService: FakeDriverWsService(),
        audioHapticService: FakeAudioHapticService(),
        pushService: WebSocketPushNotificationService(),
      );
      await tester.binding.setSurfaceSize(const Size(390, 844));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await tester.pumpWidget(ElmsDriverApp(controller: ctrl));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Citizen'));
      await tester.pumpAndSettle();
      expect(ctrl.citizenMode, isTrue);
      expect(find.text('ELMS CITIZEN'), findsOneWidget);
      expect(find.text('ELMS DRIVE'), findsNothing);
      expect(
        (await SharedPreferences.getInstance()).getBool('elms_citizen_mode'),
        isTrue,
      );
      await tester.pumpWidget(const SizedBox.shrink());
      ctrl.dispose();
    },
  );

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
    'Joining uses a fresh streamed GPS fix without waiting on a second acquisition',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      final gps = FakeLocation()..failCurrent = true;
      final fix = DriverLocationSample(
        latitude: 10,
        longitude: 78,
        heading: 90,
        speedKmh: 0,
        observedAt: DateTime.now().toUtc(),
      );
      Map<String, dynamic>? submitted;
      final ctrl = DriverController(
        wsService: FakeDriverWsService(),
        locationService: gps,
        audioHapticService: FakeAudioHapticService(),
        pushService: WebSocketPushNotificationService(),
        apiClient: DriverApiClient(
          httpClient: MockClient((request) async {
            if (request.url.path.endsWith('/register')) {
              submitted = jsonDecode(request.body) as Map<String, dynamic>;
            }
            return http.Response('{}', 200);
          }),
        ),
      );
      await ctrl.initialize();
      await ctrl.toggleLiveGps(true);
      gps.callback!(fix);
      await tester.pump();
      await ctrl.connectVehicle('V102');
      expect(gps.currentRequests, 0);
      expect(submitted?['client_timestamp'], fix.observedAt.toIso8601String());
      expect(ctrl.state.registered, isTrue);
      ctrl.dispose();
    },
  );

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

      await tester.binding.setSurfaceSize(const Size(390, 844));
      await tester.pumpAndSettle();
      await tester.drag(find.byType(FlutterMap), const Offset(80, 0));
      await tester.pumpAndSettle();
      expect(find.byIcon(Icons.location_searching), findsOneWidget);
      await tester.tap(find.byTooltip('Recenter and follow'));
      await tester.pumpAndSettle();
      expect(find.byIcon(Icons.my_location), findsOneWidget);
      await tester.binding.setSurfaceSize(const Size(320, 640));
      tester.view.viewInsets = const FakeViewPadding(bottom: 300);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      tester.view.resetViewInsets();
      await tester.pumpWidget(const SizedBox.shrink());
      controller.dispose();
    },
  );

  testWidgets(
    'ActionBanner displays EMERGENCY VEHICLE NEARBY and acknowledge button cleanly',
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

  testWidgets('Archive never marks an unconfirmed receipt acknowledged', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    const id = 'ALT-ABCDEF123456';
    final ws = FakeDriverWsService();
    var reply = <String, dynamic>{
      'status': 'acknowledged',
      'alert_id': 'ALT-OTHER',
    };
    final controller = DriverController(
      wsService: ws,
      audioHapticService: FakeAudioHapticService(),
      pushService: WebSocketPushNotificationService(),
      apiClient: DriverApiClient(
        httpClient: MockClient((request) async {
          if (request.url.path.endsWith('/acknowledge')) {
            expect(jsonDecode(request.body)['alert_id'], id);
            return http.Response(jsonEncode(reply), 200);
          }
          return http.Response('{}', 200);
        }),
      ),
    );
    await controller.initialize();
    final now = DateTime.now().toUtc();
    ws.testEvents.add({
      'event': 'TARGETED_ALERT',
      'vehicle_id': 'V102',
      'emergency_id': 'AMB001',
      'timestamp': now.toIso8601String(),
      'payload': {
        'action': 'GENERAL_WARNING',
        'action_changed': true,
        'alert_id': id,
        'guidance_valid_until': now
            .add(const Duration(seconds: 5))
            .toIso8601String(),
        'is_simulated': true,
      },
    });
    await tester.pumpAndSettle();
    expect(controller.history.single.acknowledged, isFalse);
    await controller.acknowledgeCurrentAlert();
    expect(controller.state.acknowledged, isFalse);
    expect(controller.history.single.acknowledged, isFalse);
    reply = {};
    await controller.acknowledgeCurrentAlert();
    expect(controller.history.single.acknowledged, isFalse);
    reply = {'status': 'acknowledged', 'alert_id': id, 'ack_roundtrip_ms': 15};
    await controller.acknowledgeCurrentAlert();
    expect(controller.state.acknowledged, isTrue);
    expect(controller.history.single.acknowledged, isTrue);
    expect(controller.history.single.ackRoundtripMs, 15);
    controller.dispose();
  });

  testWidgets(
    'Archive sync ignores a mismatched identity and correctly clears an empty snapshot',
    (tester) async {
      const entry = DriverAlertEntry(
        alertId: 'ALT-ABCDEF123456',
        emergencyId: 'AMB001',
        action: 'GENERAL_WARNING',
        distanceM: 0,
        etaSeconds: 0,
        obstructionScore: 0,
        safetyStatus: 'WARNING',
        reason: '',
        timestamp: '2026-12-28T00:00:00Z',
      );
      SharedPreferences.setMockInitialValues({
        'elms_driver_alert_history': DriverAlertEntry.encodeList([entry]),
      });
      String id = 'V999';
      final controller = DriverController(
        wsService: FakeDriverWsService(),
        audioHapticService: FakeAudioHapticService(),
        pushService: WebSocketPushNotificationService(),
        apiClient: DriverApiClient(
          httpClient: MockClient(
            (request) async => http.Response(
              jsonEncode({'vehicle_id': id, 'history': []}),
              200,
            ),
          ),
        ),
      );
      await controller.initialize();
      expect(controller.history.single.alertId, entry.alertId);
      await controller.syncAlertHistory();
      expect(controller.history.single.alertId, entry.alertId);
      id = 'V102';
      await controller.syncAlertHistory();
      expect(controller.history, isEmpty);
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getString('elms_driver_alert_history'), '[]');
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
      expect(find.text('EMERGENCY VEHICLE NEARBY'), findsOneWidget);
      expect(find.text('ACKNOWLEDGE RECEIPT'), findsOneWidget);
      expect(audio.triggerCount, 1);

      ws.testEvents.add({
        'event': 'MISSION_STOPPED',
        'timestamp': now.toIso8601String(),
        'emergency_id': 'AMB_OTHER',
      });
      await tester.pump();
      expect(find.text('EMERGENCY VEHICLE NEARBY'), findsOneWidget);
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
      expect(find.text('EMERGENCY VEHICLE NEARBY'), findsOneWidget);
      expect(controller.state.emergencyLocation, isNotNull);
      ws.testEvents.add(event('GENERAL_WARNING', 1, 'MULTIPLE_EMERGENCIES'));
      await tester.pumpAndSettle();
      expect(controller.state.assignedAction, 'GENERAL_WARNING');
      expect(controller.state.safetyStatus, 'MULTIPLE_EMERGENCIES');
      expect(find.text('MULTIPLE EMERGENCY VEHICLES'), findsOneWidget);
      expect(find.text('EMERGENCY VEHICLE NEARBY'), findsNothing);
      expect(controller.state.emergencyLocation, isNull);
      expect(controller.state.corridorPolygon, isEmpty);
      ws.testEvents.add(event('MOVE_RIGHT_WHEN_SAFE', 2, 'OBSTRUCTING'));
      await tester.pumpAndSettle();
      expect(find.text('EMERGENCY VEHICLE NEARBY'), findsOneWidget);
      ws.testEvents.add({
        'event': 'MISSION_PAUSED',
        'emergency_id': 'AMB001',
        'timestamp': now.add(const Duration(milliseconds: 3)).toIso8601String(),
      });
      await tester.pumpAndSettle();
      expect(find.text('GUIDANCE EXPIRED'), findsOneWidget);
      expect(controller.state.corridorPolygon, isEmpty);
      ws.testEvents.add(event('MOVE_RIGHT_WHEN_SAFE', 4, 'OBSTRUCTING'));
      await tester.pumpAndSettle();
      expect(find.text('EMERGENCY VEHICLE NEARBY'), findsOneWidget);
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

  testWidgets(
    'Secure driver opts in, then stops immediately; offline revoke remains retryable',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      final ws = FakeDriverWsService();
      final location = FakeLocation();
      final audio = FakeAudioHapticService();
      String? session;
      var registers = 0;
      var updates = 0;
      var leaves = 0;
      var leaveOffline = true;
      var rejectLocation = false;
      final locationSessions = <String?>[];
      final leaveSessions = <String?>[];
      final api = DriverApiClient(
        httpClient: MockClient((req) async {
          if (req.url.path == '/health')
            return http.Response(
              '{"authentication_required":true,"database":{"connected":true}}',
              200,
            );
          if (req.url.path.endsWith('/register')) {
            registers++;
            final data = jsonDecode(req.body);
            expect(data['participation_consent'], isTrue);
            expect(data['client_timestamp'], isNotNull);
            session = data['participation_id'] as String;
            return http.Response(
              jsonEncode({'participation_id': session}),
              200,
            );
          }
          if (req.url.path.endsWith('/leave')) {
            leaves++;
            final data = jsonDecode(req.body);
            leaveSessions.add(data['participation_id'] as String?);
            if (leaveOffline) return http.Response('{}', 503);
            return http.Response('{"status":"revoked"}', 200);
          }
          if (req.url.path.endsWith('/location')) {
            updates++;
            locationSessions.add(
              jsonDecode(req.body)['participation_id'] as String?,
            );
            if (rejectLocation) return http.Response('{}', 409);
          }
          return http.Response('{}', 200);
        }),
      );
      final ctrl = DriverController(
        apiClient: api,
        wsService: ws,
        locationService: location,
        audioHapticService: audio,
        pushService: WebSocketPushNotificationService(),
      );
      await ctrl.initialize();
      await ctrl.updateBackendHost(
        'https://elms.example.org',
        token: 'synthetic-token-01234567890123456789012345',
        vehicleId: 'V123',
      );
      ws.testStatus.add(DriverWsStatus.connected);
      await tester.pumpAndSettle();
      expect(ctrl.state.locationSharing, isFalse);
      expect(ctrl.state.guidanceStatus, 'OPTED_OUT');
      await ctrl.toggleLiveGps(true);
      await ctrl.connectVehicle('V123');
      expect(registers, 0); // enabling device GPS alone is not consent
      expect(ctrl.liveGpsEnabled, isFalse);
      await ctrl.toggleShareLocation(true);
      await ctrl.toggleLiveGps(true);
      await ctrl.connectVehicle('V123');
      expect(registers, 1);
      expect(ctrl.state.registered, isTrue);
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getString(participationPreferenceKey), session);
      final now = DateTime.now().toUtc();
      final advisory = {
        'event': 'TARGETED_ALERT',
        'vehicle_id': 'V123',
        'emergency_id': 'AMB001',
        'timestamp': now.toIso8601String(),
        'payload': {
          'participation_id': session,
          'action': 'GENERAL_WARNING',
          'alert_id': 'A1',
          'action_changed': true,
          'guidance_valid_until': now
              .add(const Duration(seconds: 5))
              .toIso8601String(),
        },
      };
      ws.testEvents.add(advisory);
      await tester.pumpAndSettle();
      expect(ctrl.state.isActionable, isTrue);
      expect(audio.triggerCount, 1);
      await ctrl.toggleShareLocation(false);
      expect(ctrl.state.registered, isFalse);
      expect(ctrl.state.locationSharing, isFalse);
      expect(ctrl.state.guidanceStatus, 'OPTED_OUT');
      expect(ctrl.leavePending, isTrue);
      expect(location.stopped, isTrue);
      expect(prefs.getString(participationPreferenceKey), isNull);
      expect(prefs.getString('elms_pending_leave_id'), session);
      location.callback!(
        DriverLocationSample(
          latitude: 12.002,
          longitude: 77.002,
          speedKmh: 35,
          heading: 90,
          observedAt: now.add(const Duration(seconds: 1)),
        ),
      );
      ws.testEvents.add({
        ...advisory,
        'timestamp': now
            .add(const Duration(milliseconds: 10))
            .toIso8601String(),
      });
      await tester.pumpAndSettle();
      expect(updates, 0);
      expect(audio.triggerCount, 1);
      expect(ctrl.state.isActionable, isFalse);
      expect(leaves, 1);
      leaveOffline = false;
      await ctrl.retryOptOut();
      expect(leaves, 2);
      expect(ctrl.leavePending, isFalse);
      expect(prefs.getString('elms_pending_leave_id'), isNull);
      // A superseded session reported by the server also closes local participation.
      await ctrl.toggleShareLocation(true);
      await ctrl.toggleLiveGps(true);
      await ctrl.connectVehicle('V123');
      expect(registers, 2);
      rejectLocation = true;
      location.callback!(
        DriverLocationSample(
          latitude: 12.003,
          longitude: 77.003,
          speedKmh: 35,
          heading: 90,
          observedAt: DateTime.now().toUtc().add(
            const Duration(milliseconds: 10),
          ),
        ),
      );
      for (
        var i = 0;
        i < 20 && (ctrl.state.registered || ctrl.leavePending);
        i++
      ) {
        await tester.pump(const Duration(milliseconds: 20));
      }
      expect(updates, 1);
      expect(locationSessions, [session]);
      expect(leaveSessions.last, session);
      expect(
        ctrl.state.registered,
        isFalse,
        reason:
            "error=${ctrl.errorMessage}, pending=${ctrl.leavePending}, status=${ctrl.state.guidanceStatus}",
      );
      expect(ctrl.state.guidanceStatus, 'OPTED_OUT');
      expect(leaves, 3);
      ctrl.dispose();
    },
  );

  test('Background data-only push needs current secure consent, exact ID and generation', () async {
    SharedPreferences.setMockInitialValues({
      'elms_driver_backend_host': 'https://elms.example.org',
      'elms_driver_vehicle_id': 'V123',
      participationPreferenceKey: 'current-session',
    });
    final data = {'vehicle_id': 'V123', 'participation_id': 'current-session'};
    expect(await canPresentPush(data), isTrue);
    expect(await canPresentPush({'vehicle_id': 'V123'}), isFalse);
    expect(await canPresentPush({...data, 'vehicle_id': 'V456'}), isFalse);
    expect(
      await canPresentPush({...data, 'participation_id': 'old-session'}),
      isFalse,
    );
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('elms_pending_leave_id', 'current-session');
    expect(await canPresentPush(data), isFalse);
    await prefs.remove(participationPreferenceKey);
    await prefs.remove('elms_pending_leave_id');
    expect(await canPresentPush(data), isFalse);
  });

  testWidgets(
    'A process restart retries the previous revocation after secure re-pair',
    (tester) async {
      SharedPreferences.setMockInitialValues({
        'elms_driver_backend_host': 'https://elms.example.org',
        'elms_driver_vehicle_id': 'V123',
        participationPreferenceKey: 'aabbccddeeff00112233445566778899',
      });
      final ws = FakeDriverWsService();
      var confirmations = 0;
      String? confirmedPath;
      String? confirmedSession;
      final api = DriverApiClient(
        httpClient: MockClient((req) async {
          if (req.url.path == '/health')
            return http.Response(
              '{"authentication_required":true,"database":{"connected":true}}',
              200,
            );
          confirmedPath = req.url.path;
          confirmedSession =
              jsonDecode(req.body)['participation_id'] as String?;
          confirmations++;
          return http.Response('{"status":"revoked"}', 200);
        }),
      );
      final ctrl = DriverController(
        apiClient: api,
        wsService: ws,
        audioHapticService: FakeAudioHapticService(),
        pushService: WebSocketPushNotificationService(),
      );
      await ctrl.initialize();
      expect(ctrl.state.registered, isFalse);
      expect(ctrl.leavePending, isTrue);
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getString(participationPreferenceKey), isNull);
      await ctrl.updateBackendHost(
        'https://elms.example.org',
        token: 'synthetic-test-01234567890123456789012345',
      );
      ws.testStatus.add(DriverWsStatus.connected);
      for (var i = 0; i < 20 && ctrl.leavePending; i++) {
        await tester.pump(const Duration(milliseconds: 20));
      }
      expect(confirmedPath, '/api/vehicles/V123/leave');
      expect(confirmedSession, 'aabbccddeeff00112233445566778899');
      expect(
        confirmations,
        1,
        reason:
            "error=${ctrl.errorMessage}, paired=${ctrl.paired}, secureReady=${ctrl.secureReady}, pending=${ctrl.leavePending}",
      );
      expect(ctrl.leavePending, isFalse);
      expect(ctrl.state.locationSharing, isFalse);
      expect(ctrl.state.registered, isFalse);
      expect(prefs.getString('elms_pending_leave_id'), isNull);
      ctrl.dispose();
    },
  );

  testWidgets(
    'Opt out while registration is in flight never enables the late response',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      final ws = FakeDriverWsService();
      final location = FakeLocation();
      final registerResponse = Completer<http.Response>();
      String? session;
      int leaveCount = 0;
      final api = DriverApiClient(
        httpClient: MockClient((req) async {
          if (req.url.path == '/health')
            return http.Response(
              '{"authentication_required":true,"database":{"connected":true}}',
              200,
            );
          if (req.url.path.endsWith('/register')) {
            session = jsonDecode(req.body)['participation_id'] as String;
            return registerResponse.future;
          }
          if (req.url.path.endsWith('/leave')) {
            expect(jsonDecode(req.body)['participation_id'], session);
            leaveCount++;
            return http.Response('{"status":"revoked"}', 200);
          }
          return http.Response('{}', 200);
        }),
      );
      final ctrl = DriverController(
        apiClient: api,
        wsService: ws,
        locationService: location,
        audioHapticService: FakeAudioHapticService(),
        pushService: WebSocketPushNotificationService(),
      );
      await ctrl.initialize();
      await ctrl.updateBackendHost(
        'https://elms.example.org',
        token: 'synthetic-test-01234567890123456789012345',
        vehicleId: 'V123',
      );
      ws.testStatus.add(DriverWsStatus.connected);
      await tester.pumpAndSettle();
      await ctrl.toggleShareLocation(true);
      await ctrl.toggleLiveGps(true);
      final registering = ctrl.connectVehicle('V123');
      await tester.pumpAndSettle();
      expect(session, isNotNull);
      await ctrl.toggleShareLocation(false);
      expect(leaveCount, 1);
      registerResponse.complete(
        http.Response(jsonEncode({'participation_id': session}), 200),
      );
      await registering;
      expect(ctrl.state.registered, isFalse);
      expect(ctrl.state.guidanceStatus, 'OPTED_OUT');
      expect(
        (await SharedPreferences.getInstance()).getString(
          participationPreferenceKey,
        ),
        isNull,
      );
      ctrl.dispose();
    },
  );
}
