import 'dart:async';

import 'server_endpoint.dart';

import 'package:flutter/widgets.dart';
import 'package:latlong2/latlong.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../models/driver_models.dart';
import 'audio_haptic_service.dart';
import 'driver_api_client.dart';
import 'driver_location_service.dart';
import 'driver_ws_service.dart';
import 'push_notification_service.dart';

class DriverController extends ChangeNotifier with WidgetsBindingObserver {
  DriverController({
    DriverApiClient? apiClient,
    DriverWsService? wsService,
    DriverLocationService? locationService,
    AudioHapticService? audioHapticService,
    PushNotificationService? pushService,
  }) : _api = apiClient ?? DriverApiClient(),
       _ws = wsService ?? DriverWsService(),
       _location = locationService ?? DriverLocationService(),
       _audioHaptic = audioHapticService ?? AudioHapticService(),
       _push = pushService ?? FcmPushNotificationService();

  static const String _prefHostKey = 'elms_driver_backend_host';
  static const String _prefVehicleIdKey = 'elms_driver_vehicle_id';
  static const String _prefHistoryKey = 'elms_driver_alert_history';
  static const String _prefSoundKey = 'elms_driver_sound_enabled';
  static const String _prefHapticsKey = 'elms_driver_haptics_enabled';
  static const String defaultHost = '10.0.2.2:8000';

  final DriverApiClient _api;
  final DriverWsService _ws;
  final DriverLocationService _location;
  final AudioHapticService _audioHaptic;
  final PushNotificationService _push;

  StreamSubscription<Map<String, dynamic>>? _wsEventsSub;
  StreamSubscription<DriverWsStatus>? _wsStatusSub;
  StreamSubscription<int?>? _wsLatencySub;
  StreamSubscription<String>? _fcmTokenSub;
  StreamSubscription<Map<String, dynamic>>? _fcmFgSub;

  String _backendHost = defaultHost;
  String get backendHost => _backendHost;
  bool get secureMode => ServerEndpoint.isSecure(_backendHost);
  bool _paired = false;
  bool get paired => _paired;
  bool get secureReady =>
      !secureMode || (_paired && _wsStatus == DriverWsStatus.connected);
  String get modeLabel => secureMode
      ? (secureReady ? 'SECURE CONNECTION' : 'PAIR IN SETTINGS')
      : 'PRIVATE DEMO · NOT FOR ROAD USE';

  DriverWsStatus _wsStatus = DriverWsStatus.disconnected;
  DriverWsStatus get wsStatus => _wsStatus;

  int? _wsLatencyMs;
  int? get wsLatencyMs => _wsLatencyMs;

  bool _liveGpsEnabled = false;
  bool get liveGpsEnabled => _liveGpsEnabled;

  bool _busy = false;
  bool get busy => _busy;

  String? _errorMessage;
  String? get errorMessage => _errorMessage;

  bool get soundEnabled => _audioHaptic.soundEnabled;
  bool get hapticsEnabled => _audioHaptic.hapticsEnabled;

  DriverGuidanceState _state = DriverGuidanceState.initial();
  DriverGuidanceState get state => _state;

  List<DriverAlertEntry> _history = const [];
  List<DriverAlertEntry> get history => _history;

  String _lastSpokenAction = 'NO_ALERT';
  String? _lastAlertIdSpoken;
  DateTime? _lastGuidanceEventAt;
  DateTime? _guidanceDeadline;
  Timer? _guidanceTimer;
  DateTime? _lastGpsObservedAt;

  Future<void> initialize() async {
    WidgetsBinding.instance.addObserver(this);
    final prefs = await SharedPreferences.getInstance();
    _backendHost =
        normalizeHost(prefs.getString(_prefHostKey) ?? defaultHost) ??
        defaultHost;
    final savedVehicleId = prefs.getString(_prefVehicleIdKey) ?? 'V102';
    _audioHaptic.soundEnabled = prefs.getBool(_prefSoundKey) ?? true;
    _audioHaptic.hapticsEnabled = prefs.getBool(_prefHapticsKey) ?? true;

    final rawHistory = prefs.getString(_prefHistoryKey);
    if (rawHistory != null && rawHistory.isNotEmpty) {
      try {
        _history = DriverAlertEntry.decodeList(rawHistory);
      } catch (_) {}
    }

    _state = _state.copyWith(vehicleId: savedVehicleId);
    await _push.initialize();
    await _audioHaptic.initialize();

    _fcmTokenSub = _push.tokenStream.listen((token) async {
      if (_state.registered && token.isNotEmpty) {
        try {
          await _api.updateFcmToken(
            host: _backendHost,
            vehicleId: _state.vehicleId,
            fcmToken: token,
          );
        } catch (_) {}
      }
    });
    _fcmFgSub = _push.foregroundAlerts.listen((data) {
      final action = data['action']?.toString() ?? 'NO_ALERT';
      final deadline = parseGuidanceDeadline(data['guidance_valid_until']);
      if (deadline == null ||
          data['vehicle_id'] != _state.vehicleId ||
          !_state.registered) {
        return;
      }
      final alertId = data['alert_id']?.toString();
      if (action != 'NO_ALERT' &&
          (alertId != _lastAlertIdSpoken || action != _lastSpokenAction)) {
        _lastSpokenAction = action;
        _lastAlertIdSpoken = alertId;
        _audioHaptic.triggerForAction(action);
        _push.notify(
          title: "ELMS Alert (${data['emergency_id'] ?? 'nearby'})",
          body: action.replaceAll('_', ' '),
          validUntil: deadline,
        );
      }
    });

    _wsStatusSub = _ws.statusStream.listen((status) {
      _wsStatus = status;
      if (_ws.failure != null) {
        _errorMessage = _ws.failure;
        _paired = false;
        _api.setCredential(null, null);
        _ws.setCredential(null, null);
      }
      if (status != DriverWsStatus.connected) {
        _invalidateGuidance(
          'OFFLINE',
          'Live connection unavailable. Follow road conditions.',
        );
      } else if (_state.guidanceStatus == 'OFFLINE') {
        _invalidateGuidance(
          'UNAVAILABLE',
          'Connection restored. Waiting for fresh guidance.',
        );
      }
      notifyListeners();
    });
    _wsLatencySub = _ws.latencyStream.listen((ms) {
      _wsLatencyMs = ms;
      notifyListeners();
    });
    _wsEventsSub = _ws.events.listen(_handleWsEvent);

    if (!secureMode || _paired)
      _ws.connect(_backendHost, vehicleId: _state.vehicleId);
    notifyListeners();
  }

  static String? normalizeHost(String input) => ServerEndpoint.normalize(input);

  Future<DriverHealthResult> testBackendConnection(String rawHost) async {
    final normalized = normalizeHost(rawHost);
    if (normalized == null) {
      return const DriverHealthResult(
        reachable: false,
        dbConnected: false,
        latencyMs: 0,
        message: 'Invalid host format. Expected host:port',
      );
    }
    return _api.testHealth(normalized);
  }

  Future<void> updateBackendHost(
    String rawHost, {
    String? token,
    String? vehicleId,
  }) async {
    if (_busy)
      throw StateError('Finish the current operation before changing pairing.');
    final normalized = normalizeHost(rawHost);
    if (normalized == null) {
      throw ArgumentError(
        'Use HTTPS for secure pairing or a private IP for indoor demo.',
      );
    }
    final secure = ServerEndpoint.isSecure(normalized);
    final id = (vehicleId ?? _state.vehicleId).trim().toUpperCase();
    if (!ServerEndpoint.validId(id))
      throw ArgumentError('Enter a valid vehicle ID.');
    final sameIdentity = _backendHost == normalized && _state.vehicleId == id;
    if (sameIdentity &&
        (!secure || (secureReady && (token == null || token.isEmpty))))
      return;
    if (secure && (token == null || !ServerEndpoint.validToken(token))) {
      throw ArgumentError('Enter the access token issued for this vehicle.');
    }
    if (secure) {
      final health = await _api.testHealth(normalized);
      if (!health.reachable ||
          !health.dbConnected ||
          !health.authenticationRequired) {
        throw StateError(
          'Secure server unavailable or authentication not enabled.',
        );
      }
    }
    _ws.disconnect();
    _wsStatus = DriverWsStatus.disconnected;
    _api.setCredential(null, null);
    _ws.setCredential(null, null);
    _paired = false;
    _errorMessage = null;
    _invalidateGuidance(
      'UNAVAILABLE',
      'Waiting for fresh guidance from this server.',
    );
    _lastGuidanceEventAt = null;
    _state = _state.copyWith(vehicleId: id, registered: false);
    if (!sameIdentity) {
      _history = [];
      await _persistHistory();
    }
    await _location.stopTracking();
    _liveGpsEnabled = false;
    _backendHost = normalized;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_prefHostKey, normalized);
    await prefs.setString(_prefVehicleIdKey, id);
    if (secure) {
      _api.setCredential(normalized, token);
      _ws.setCredential(normalized, token);
      _paired = true;
    }
    _ws.connect(_backendHost, vehicleId: id);
    notifyListeners();
  }

  Future<void> setAudioHapticSettings({
    required bool sound,
    required bool haptics,
  }) async {
    _audioHaptic.soundEnabled = sound;
    _audioHaptic.hapticsEnabled = haptics;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_prefSoundKey, sound);
    await prefs.setBool(_prefHapticsKey, haptics);
    notifyListeners();
  }

  void clearError() {
    _errorMessage = null;
    notifyListeners();
  }

  Future<void> connectVehicle(String rawVehicleId) async {
    final vid = rawVehicleId.trim().toUpperCase();
    if (!ServerEndpoint.validId(vid)) {
      _errorMessage = 'Enter a valid vehicle ID.';
      notifyListeners();
      return;
    }

    if (secureMode &&
        (!secureReady ||
            vid != _state.vehicleId ||
            !_liveGpsEnabled ||
            !_state.locationSharing)) {
      _errorMessage = 'Pair this ID in Settings and enable live location before connecting.';
      notifyListeners();
      return;
    }
    _busy = true;
    _errorMessage = null;
    notifyListeners();

    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_prefVehicleIdKey, vid);

      var lat = _state.driverLocation.latitude;
      var lon = _state.driverLocation.longitude;
      var heading = _state.heading;
      var speed = _state.speedKmh;
      DateTime? observedAt;

      if (_liveGpsEnabled) {
        try {
          final sample = await _location.getCurrentPosition();
          if (sample != null) {
            lat = sample.latitude;
            lon = sample.longitude;
            heading = sample.heading;
            speed = sample.speedKmh;
            observedAt = sample.observedAt;
          }
        } catch (_) {}
      }

      if (secureMode &&
          (observedAt == null ||
              DateTime.now().toUtc().difference(observedAt.toUtc()).inSeconds >
                  10)) {
        throw StateError('Waiting for a fresh GPS fix.');
      }
      await _api.registerVehicle(
        host: _backendHost,
        vehicleId: vid,
        latitude: lat,
        longitude: lon,
        heading: heading,
        speedKmh: speed,
        locationSharing: _state.locationSharing,
        fcmToken: _push.currentToken,
        observedAt: observedAt,
      );

      final fcmToken = _push.currentToken;
      if (fcmToken != null && fcmToken.isNotEmpty) {
        try {
          await _api.updateFcmToken(
            host: _backendHost,
            vehicleId: vid,
            fcmToken: fcmToken,
          );
        } catch (_) {}
      }

      _lastGpsObservedAt = observedAt;
      _invalidateGuidance(
        "UNAVAILABLE",
        "Waiting for fresh guidance for this vehicle.",
      );
      _lastGuidanceEventAt = null;
      _state = _state.copyWith(
        vehicleId: vid,
        registered: true,
        driverLocation: LatLng(lat, lon),
        heading: heading,
        speedKmh: speed,
      );

      _ws.connect(_backendHost, vehicleId: vid);
      await syncAlertHistory();
    } catch (e) {
      _errorMessage = 'Registration failed: $e';
    } finally {
      _busy = false;
      notifyListeners();
    }
  }

  Future<void> syncAlertHistory() async {
    try {
      final resp = await _api.fetchAlerts(
        host: _backendHost,
        vehicleId: _state.vehicleId,
      );
      final rawList = resp['history'] as List<dynamic>? ?? [];
      final synced = rawList
          .whereType<Map<String, dynamic>>()
          .map(DriverAlertEntry.fromJson)
          .toList();
      if (synced.isNotEmpty) {
        _history = synced;
        await _persistHistory();
        notifyListeners();
      }
    } catch (_) {}
  }

  Future<void> toggleLiveGps(bool enabled) async {
    _errorMessage = null;
    if (enabled) {
      _liveGpsEnabled = true;
      notifyListeners();
      await _location.startTracking(
        onPosition: (sample) async {
          _lastGpsObservedAt = sample.observedAt;
          _state = _state.copyWith(
            driverLocation: LatLng(sample.latitude, sample.longitude),
            speedKmh: sample.speedKmh,
            heading: sample.heading,
          );
          notifyListeners();
          if (_state.registered && (!secureMode || _state.locationSharing)) {
            try {
              await _api.updateVehicleLocation(
                host: _backendHost,
                vehicleId: _state.vehicleId,
                latitude: sample.latitude,
                longitude: sample.longitude,
                heading: sample.heading,
                speedKmh: sample.speedKmh,
                locationSharing: _state.locationSharing,
                observedAt: sample.observedAt,
              );
            } catch (e) {
              _errorMessage = 'Location sync failed: $e';
              notifyListeners();
            }
          }
        },
        onError: (msg) {
          _liveGpsEnabled = false;
          _errorMessage = msg;
          notifyListeners();
        },
      );
    } else {
      await _location.stopTracking();
      _liveGpsEnabled = false;
      notifyListeners();
    }
  }

  Future<void> toggleShareLocation(bool share) async {
    if (secureMode) {
      _state = _state.copyWith(locationSharing: share, registered: false);
      _invalidateGuidance(
        'UNAVAILABLE',
        share
            ? 'Connect again with a fresh location fix.'
            : 'Location sharing paused. No live guidance.',
      );
      notifyListeners();
      return;
    }
    _state = _state.copyWith(locationSharing: share);
    _errorMessage = null;
    notifyListeners();

    try {
      await _api.updateVehicleLocation(
        host: _backendHost,
        vehicleId: _state.vehicleId,
        latitude: _state.driverLocation.latitude,
        longitude: _state.driverLocation.longitude,
        heading: _state.heading,
        speedKmh: _state.speedKmh,
        locationSharing: share,
        observedAt: _lastGpsObservedAt,
      );
    } catch (e) {
      _errorMessage = 'Failed to update location sharing preference: $e';
      notifyListeners();
    }
  }

  Future<void> acknowledgeCurrentAlert() async {
    if (_guidanceDeadline == null ||
        !_guidanceDeadline!.isAfter(DateTime.now().toUtc())) {
      _invalidateGuidance(
        'STALE',
        'Guidance expired. Check surroundings, not the old instruction.',
      );
      notifyListeners();
      return;
    }
    if (_busy ||
        _state.acknowledged ||
        !_state.isActionable ||
        _state.activeAlertId == null) {
      return;
    }
    final submittedAlertId = _state.activeAlertId;
    _busy = true;
    _errorMessage = null;
    notifyListeners();

    try {
      final resp = await _api.acknowledgeAlert(
        host: _backendHost,
        vehicleId: _state.vehicleId,
        alertId: _state.activeAlertId,
        emergencyId: _state.activeEmergencyId,
      );
      final rtt = (resp['ack_roundtrip_ms'] as num?)?.toDouble();
      final ackAlertId = resp['alert_id'] as String? ?? submittedAlertId;
      if (_state.activeAlertId == submittedAlertId && _state.isActionable) {
        _state = _state.copyWith(acknowledged: true, lastAckRoundtripMs: rtt);
      }

      _history = [
        for (final entry in _history)
          if (entry.alertId == ackAlertId)
            entry.copyWith(acknowledged: true, ackRoundtripMs: rtt)
          else
            entry,
      ];
      await _persistHistory();
    } catch (e) {
      _errorMessage = 'Acknowledgement failed: $e';
    } finally {
      _busy = false;
      notifyListeners();
    }
  }

  void _handleWsEvent(Map<String, dynamic> msg) {
    final event = msg['event'] as String? ?? '';
    final payload = msg['payload'] as Map<String, dynamic>? ?? {};

    if (event == 'TARGETED_ALERT' || event == 'DRIVER_TELEMETRY_UPDATE') {
      if (msg['vehicle_id'] != _state.vehicleId) return;
      if (secureMode && (payload['is_simulated'] == true || !_state.registered))
        return;
      if (!_state.registered && payload['is_simulated'] != true) return;
      final eventAt = DateTime.tryParse(msg['timestamp']?.toString() ?? '');
      if (eventAt == null ||
          !eventAt.isUtc ||
          (_lastGuidanceEventAt != null &&
              !eventAt.isAfter(_lastGuidanceEventAt!))) {
        return;
      }
      final action = payload['action'] as String?;
      const allowedActions = {
        'NO_ALERT',
        'GENERAL_WARNING',
        'STAY_IN_LANE',
        'MOVE_LEFT_WHEN_SAFE',
        'MOVE_RIGHT_WHEN_SAFE',
        'SLOW_DOWN_AND_KEEP_CLEAR',
      };
      if (action == null || !allowedActions.contains(action)) return;
      final deadline = parseGuidanceDeadline(payload['guidance_valid_until']);
      if (deadline == null) {
        // An old packet must not erase still-valid newer guidance.
        if (_guidanceDeadline == null ||
            !_guidanceDeadline!.isAfter(DateTime.now().toUtc())) {
          _invalidateGuidance(
            'STALE',
            'Guidance unavailable or expired. Follow road conditions.',
          );
          notifyListeners();
        }
        return;
      }
      _lastGuidanceEventAt = eventAt;
      _guidanceDeadline = deadline;
      _guidanceTimer?.cancel();
      _guidanceTimer = Timer(deadline.difference(DateTime.now().toUtc()), () {
        if (_guidanceDeadline != deadline) return;
        _invalidateGuidance(
          'STALE',
          'Guidance expired. Follow road conditions.',
        );
        notifyListeners();
      });
      final actionChanged = payload['action_changed'] == true;
      final alertId = payload['alert_id'] as String?;
      final emergencyId = msg['emergency_id'] as String? ?? 'AMB001';
      final emgLocMap = payload['emergency_location'] as Map<String, dynamic>?;
      final multiple = payload['safety_status'] == 'MULTIPLE_EMERGENCIES';
      final emgLatLng = multiple
          ? null
          : emgLocMap != null
          ? LatLng(
              (emgLocMap['latitude'] as num).toDouble(),
              (emgLocMap['longitude'] as num).toDouble(),
            )
          : _state.emergencyLocation;

      final polygon = DriverGuidanceState.parsePolygon(
        payload['corridor_polygon'] as Map<String, dynamic>?,
      );
      final path = DriverGuidanceState.parsePath(
        payload['predicted_path'] as List<dynamic>?,
      );

      final isNewActiveAlert =
          event == 'TARGETED_ALERT' &&
          actionChanged &&
          action != 'NO_ALERT' &&
          (alertId == null ||
              !_history.any((entry) => entry.alertId == alertId));

      final isSimulated = payload['is_simulated'] == true;
      final vehLocMap = payload['vehicle_location'] as Map<String, dynamic>?;
      final updatedDriverLatLng =
          (!_liveGpsEnabled && isSimulated && vehLocMap != null)
          ? LatLng(
              (vehLocMap['latitude'] as num).toDouble(),
              (vehLocMap['longitude'] as num).toDouble(),
            )
          : _state.driverLocation;
      final updatedSpeedKmh =
          (!_liveGpsEnabled &&
              isSimulated &&
              payload['vehicle_speed_kmh'] != null)
          ? (payload['vehicle_speed_kmh'] as num).toDouble()
          : _state.speedKmh;
      final updatedHeading =
          (!_liveGpsEnabled &&
              isSimulated &&
              payload['vehicle_heading'] != null)
          ? (payload['vehicle_heading'] as num).toDouble()
          : _state.heading;

      _state = _state.copyWith(
        activeEmergencyId: emergencyId,
        activeAlertId: alertId ?? _state.activeAlertId,
        driverLocation: updatedDriverLatLng,
        speedKmh: updatedSpeedKmh,
        heading: updatedHeading,
        assignedAction: action,
        guidanceStatus: action == "NO_ALERT" ? "NO_ALERT" : "ACTIVE",
        safetyStatus: payload['safety_status'] as String? ?? 'CLEAR',
        obstructionScore:
            (payload['obstruction_score'] as num?)?.toDouble() ?? 0.0,
        distanceM: (payload['distance_m'] as num?)?.toDouble() ?? 0.0,
        etaSeconds: (payload['eta_seconds'] as num?)?.toDouble() ?? 0.0,
        signedLateralOffsetM:
            (payload['signed_lateral_offset_m'] as num?)?.toDouble() ?? 0.0,
        reason: payload['reason'] as String? ?? '',
        emergencyLocation: emgLatLng,
        clearGeometry: multiple,
        emergencyHeading:
            (payload['emergency_heading'] as num?)?.toDouble() ??
            _state.emergencyHeading,
        corridorPolygon: polygon,
        predictedPath: path,
        acknowledged: actionChanged ? false : _state.acknowledged,
      );

      if (action == 'NO_ALERT') {
        _lastSpokenAction = 'NO_ALERT';
      }

      if (isNewActiveAlert) {
        if (alertId != _lastAlertIdSpoken || action != _lastSpokenAction) {
          _lastSpokenAction = action;
          _lastAlertIdSpoken = alertId;
          _audioHaptic.triggerForAction(action);
          _push.notify(
            title: 'ELMS Alert ($emergencyId)',
            body: action.replaceAll('_', ' '),
            validUntil: deadline,
          );
        }

        final newEntry = DriverAlertEntry(
          alertId: alertId ?? 'WS-${DateTime.now().millisecondsSinceEpoch}',
          emergencyId: emergencyId,
          action: action,
          distanceM: _state.distanceM,
          etaSeconds: _state.etaSeconds,
          obstructionScore: _state.obstructionScore,
          safetyStatus: _state.safetyStatus,
          reason: _state.reason,
          timestamp:
              msg['timestamp'] as String? ??
              DateTime.now().toUtc().toIso8601String(),
        );
        _history = [newEntry, ..._history].take(50).toList();
        _persistHistory();
      }

      notifyListeners();
    } else if (event == 'MISSION_STOPPED' || event == 'SIMULATION_STOPPED') {
      if (msg['emergency_id'] != _state.activeEmergencyId) return;
      final stoppedAt = DateTime.tryParse(msg['timestamp']?.toString() ?? '');
      if (stoppedAt != null &&
          _lastGuidanceEventAt != null &&
          stoppedAt.isBefore(_lastGuidanceEventAt!)) {
        return;
      }
      if (stoppedAt != null &&
          (_lastGuidanceEventAt == null ||
              stoppedAt.isAfter(_lastGuidanceEventAt!))) {
        _lastGuidanceEventAt = stoppedAt;
      }
      _invalidateGuidance(
        'INACTIVE',
        'Emergency mission ended. Stay aware of road conditions.',
      );
      notifyListeners();
    }
  }

  void _invalidateGuidance(String status, String reason) {
    _guidanceTimer?.cancel();
    _guidanceTimer = null;
    _guidanceDeadline = null;
    _lastSpokenAction = 'NO_ALERT';
    _audioHaptic.stopGuidance();
    _state = _state.copyWith(
      guidanceStatus: status,
      assignedAction: 'NO_ALERT',
      safetyStatus: 'UNKNOWN',
      obstructionScore: 0,
      distanceM: 0,
      etaSeconds: 0,
      signedLateralOffsetM: 0,
      reason: reason,
      clearEmergency: true,
    );
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed &&
        _guidanceDeadline != null &&
        !_guidanceDeadline!.isAfter(DateTime.now().toUtc())) {
      _invalidateGuidance(
        'STALE',
        'Guidance expired while the app was inactive.',
      );
      notifyListeners();
    }
  }

  Future<void> _persistHistory() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(
        _prefHistoryKey,
        DriverAlertEntry.encodeList(_history),
      );
    } catch (_) {}
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _guidanceTimer?.cancel();
    _wsEventsSub?.cancel();
    _wsStatusSub?.cancel();
    _wsLatencySub?.cancel();
    _fcmTokenSub?.cancel();
    _fcmFgSub?.cancel();
    _push.dispose();
    _location.stopTracking();
    _audioHaptic.dispose();
    _api.setCredential(null, null);
    _ws.dispose();
    super.dispose();
  }
}
