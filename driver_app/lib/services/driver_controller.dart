import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:latlong2/latlong.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../models/driver_models.dart';
import 'audio_haptic_service.dart';
import 'driver_api_client.dart';
import 'driver_location_service.dart';
import 'driver_ws_service.dart';
import 'offline_sync_queue.dart';
import 'push_notification_service.dart';

class DriverController extends ChangeNotifier {
  DriverController({
    DriverApiClient? apiClient,
    DriverWsService? wsService,
    DriverLocationService? locationService,
    AudioHapticService? audioHapticService,
    PushNotificationService? pushService,
  })  : _api = apiClient ?? DriverApiClient(),
        _ws = wsService ?? DriverWsService(),
        _location = locationService ?? DriverLocationService(),
        _audioHaptic = audioHapticService ?? AudioHapticService(),
        _push = pushService ?? FcmPushNotificationService();

  static const String _prefHostKey = 'elms_driver_backend_host';
  static const String _prefVehicleIdKey = 'elms_driver_vehicle_id';
  static const String _prefHistoryKey = 'elms_driver_alert_history';
  static const String _prefSoundKey = 'elms_driver_sound_enabled';
  static const String _prefHapticsKey = 'elms_driver_haptics_enabled';
  static const String _prefLangKey = 'elms_driver_language';
  static const String _prefLowLightKey = 'elms_driver_low_light';
  static const String _prefReducedMotionKey = 'elms_driver_reduced_motion';
  static const String _prefConsentKey = 'elms_driver_consent_accepted';
  static const String defaultHost = '10.0.2.2:8000';

  final DriverApiClient _api;
  final DriverWsService _ws;
  final DriverLocationService _location;
  final AudioHapticService _audioHaptic;
  final PushNotificationService _push;
  final OfflineSyncQueue _syncQueue = OfflineSyncQueue();

  int get pendingSyncCount => _syncQueue.count;
  double get speechRate => _audioHaptic.speechRate;
  double get speechPitch => _audioHaptic.speechPitch;
  double get speechVolume => _audioHaptic.speechVolume;

  List<Map<String, dynamic>> _consentHistory = const [];
  List<Map<String, dynamic>> get consentHistory => _consentHistory;

  Timer? _syncBackoffTimer;
  int _syncBackoffSec = 2;

  StreamSubscription<Map<String, dynamic>>? _wsEventsSub;
  StreamSubscription<DriverWsStatus>? _wsStatusSub;
  StreamSubscription<int?>? _wsLatencySub;
  StreamSubscription<String>? _fcmTokenSub;
  StreamSubscription<Map<String, dynamic>>? _fcmFgSub;
  Timer? _expiryCheckTimer;

  String _backendHost = defaultHost;
  String get backendHost => _backendHost;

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
  String get languageCode => _audioHaptic.languageCode;

  bool _lowLightTheme = false;
  bool get lowLightTheme => _lowLightTheme;

  bool _reducedMotion = false;
  bool get reducedMotion => _reducedMotion;

  bool _consentAccepted = true;
  bool get consentAccepted => _consentAccepted;

  DriverGuidanceState _state = DriverGuidanceState.initial();
  DriverGuidanceState get state => _state;

  List<DriverAlertEntry> _history = const [];
  List<DriverAlertEntry> get history => _history;

  String _lastSpokenAction = 'NO_ALERT';
  String? _lastAlertIdSpoken;
  bool _initialized = false;

  Future<void> initialize() async {
    if (_initialized || _disposed) return;
    _initialized = true;
    final prefs = await SharedPreferences.getInstance();
    _backendHost = prefs.getString(_prefHostKey) ?? defaultHost;
    final savedVehicleId = prefs.getString(_prefVehicleIdKey) ?? 'V102';
    _audioHaptic.soundEnabled = prefs.getBool(_prefSoundKey) ?? true;
    _audioHaptic.hapticsEnabled = prefs.getBool(_prefHapticsKey) ?? true;
    _audioHaptic.languageCode = prefs.getString(_prefLangKey) ?? 'en';
    _lowLightTheme = prefs.getBool(_prefLowLightKey) ?? false;
    _reducedMotion = prefs.getBool(_prefReducedMotionKey) ?? false;
    _consentAccepted = prefs.getBool(_prefConsentKey) ?? true;

    final rawHistory = prefs.getString(_prefHistoryKey);
    if (rawHistory != null && rawHistory.isNotEmpty) {
      try {
        _history = DriverAlertEntry.decodeList(rawHistory);
      } catch (_) {}
    }

    _state = _state.copyWith(vehicleId: savedVehicleId);
    await _syncQueue.load();
    await _push.initialize();
    await _audioHaptic.initialize();
    if (_disposed) return;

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
      final alertId = data['alert_id']?.toString();
      if (action != 'NO_ALERT' &&
          (alertId != _lastAlertIdSpoken || action != _lastSpokenAction)) {
        _lastSpokenAction = action;
        _lastAlertIdSpoken = alertId;
        _audioHaptic.triggerForAction(action);
        if (alertId != null && alertId.isNotEmpty) {
          _api.confirmAlertReceipt(
            host: _backendHost,
            vehicleId: _state.vehicleId,
            alertId: alertId,
            status: 'DEVICE_RECEIPT_CONFIRMED',
            channel: 'fcm',
          );
        }
      }
    });

    _wsStatusSub = _ws.statusStream.listen((status) {
      _wsStatus = status;
      if (status == DriverWsStatus.connected) {
        _state = _state.copyWith(lastSyncAt: DateTime.now());
        unawaited(flushPendingSyncQueue());
      }
      notifyListeners();
    });
    _wsLatencySub = _ws.latencyStream.listen((ms) {
      _wsLatencyMs = ms;
      if (ms != null) {
        _state = _state.copyWith(lastSyncAt: DateTime.now());
      }
      notifyListeners();
    });
    _wsEventsSub = _ws.events.listen(_handleWsEvent);

    if (_disposed) return;
    _expiryCheckTimer?.cancel();
    _expiryCheckTimer = Timer.periodic(const Duration(seconds: 2), (_) {
      if (_state.isActionable && _state.isExpired) {
        _lastSpokenAction = 'NO_ALERT';
        _state = _state.copyWith(
          assignedAction: 'NO_ALERT',
          alertSeverity: 'EXPIRED',
          safetyStatus: 'EXPIRED',
          obstructionScore: 0.0,
          distanceM: 0.0,
          etaSeconds: 0.0,
          reason: 'Advisory expired awaiting fresh telemetry.',
          clearEmergency: true,
        );
        notifyListeners();
      }
    });

    final token = await _api.createAuthSession(
      host: _backendHost,
      vehicleId: _state.vehicleId,
    );
    _ws.connect(_backendHost, vehicleId: _state.vehicleId, authToken: token);
    notifyListeners();
  }

  static String? normalizeHost(String input) {
    var trimmed = input.trim();
    if (trimmed.isEmpty) return null;
    trimmed = trimmed.replaceFirst(RegExp(r'^https?://', caseSensitive: false), '');
    trimmed = trimmed.replaceFirst(RegExp(r'^wss?://', caseSensitive: false), '');
    if (trimmed.endsWith('/')) {
      trimmed = trimmed.substring(0, trimmed.length - 1);
    }
    if (trimmed.contains('/') || trimmed.contains(' ')) return null;
    final uri = Uri.tryParse('http://$trimmed');
    if (uri == null || uri.host.isEmpty) return null;
    return trimmed;
  }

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

  Future<void> updateBackendHost(String rawHost) async {
    final normalized = normalizeHost(rawHost);
    if (normalized == null) {
      throw ArgumentError('Enter a valid host:port (e.g. 10.0.2.2:8000)');
    }
    _backendHost = normalized;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_prefHostKey, normalized);
    final token = await _api.createAuthSession(
      host: _backendHost,
      vehicleId: _state.vehicleId,
    );
    _ws.connect(_backendHost, vehicleId: _state.vehicleId, authToken: token);
    notifyListeners();
  }

  Future<void> setAudioHapticSettings({
    required bool sound,
    required bool haptics,
    String? lang,
    double? rate,
    double? pitch,
    double? volume,
  }) async {
    _audioHaptic.soundEnabled = sound;
    _audioHaptic.hapticsEnabled = haptics;
    if (lang != null) {
      _audioHaptic.languageCode = lang;
    }
    await _audioHaptic.applyVoiceConfig(rate: rate, pitch: pitch, volume: volume);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_prefSoundKey, sound);
    await prefs.setBool(_prefHapticsKey, haptics);
    if (lang != null) {
      await prefs.setString(_prefLangKey, lang);
    }
    notifyListeners();
  }

  /// Compute Drive Mode hysteresis (`>= 10 km/h` enter, `<= 4 km/h` exit).
  bool _applySpeedHysteresis(double speedKmh) {
    if (_state.driveModeActive) {
      return speedKmh > 4.0;
    }
    return speedKmh >= 10.0;
  }

  void updateSimulatedSpeed(double speedKmh) {
    _state = _state.copyWith(
      speedKmh: speedKmh,
      driveModeActive: _applySpeedHysteresis(speedKmh),
    );
    notifyListeners();
  }

  Future<void> loadConsentHistory() async {
    final remote = await _api.fetchConsentHistory(host: _backendHost, vehicleId: _state.vehicleId);
    if (remote.isNotEmpty) {
      _consentHistory = remote;
    }
    notifyListeners();
  }

  Future<Map<String, dynamic>> runVoiceCommand(String command) async {
    final res = _audioHaptic.parseVoiceCommand(
      command,
      currentAction: _state.assignedAction,
      currentReason: _state.reason,
      wsConnected: _wsStatus == DriverWsStatus.connected,
      distanceM: _state.distanceM,
      etaSeconds: _state.etaSeconds,
    );
    final intent = res['intent'] as String?;
    if (intent == 'stop_voice') {
      await setAudioHapticSettings(sound: false, haptics: hapticsEnabled);
      await _audioHaptic.stopSpeaking();
    } else if (intent == 'change_language' && res['lang'] is String) {
      await setAudioHapticSettings(sound: soundEnabled, haptics: hapticsEnabled, lang: res['lang'] as String);
      await _audioHaptic.speakPhrase(res['reply'] as String? ?? '');
    } else {
      await _audioHaptic.speakPhrase(res['reply'] as String? ?? '');
    }
    return res;
  }

  Future<void> flushPendingSyncQueue() async {
    if (_syncQueue.count == 0) return;
    final items = List<QueuedSyncOp>.from(_syncQueue.pending);
    final remaining = <QueuedSyncOp>[];
    for (final op in items) {
      try {
        if (op.kind == 'acknowledge') {
          await _api.acknowledgeAlert(
            host: _backendHost,
            vehicleId: _state.vehicleId,
            alertId: op.payload['alert_id'] as String?,
            emergencyId: op.payload['emergency_id'] as String?,
          );
        } else if (op.kind == 'consent') {
          await _api.updateConsent(
            host: _backendHost,
            vehicleId: _state.vehicleId,
            locationSharing: op.payload['location_sharing'] == true,
            withdrawCompletely: op.payload['withdraw_completely'] == true,
          );
        } else if (op.kind == 'location') {
          await _api.updateVehicleLocation(
            host: _backendHost,
            vehicleId: _state.vehicleId,
            latitude: (op.payload['latitude'] as num).toDouble(),
            longitude: (op.payload['longitude'] as num).toDouble(),
            heading: (op.payload['heading'] as num).toDouble(),
            speedKmh: (op.payload['speed_kmh'] as num).toDouble(),
            locationSharing: op.payload['location_sharing'] == true,
          );
        }
        _syncBackoffSec = 2;
      } catch (_) {
        remaining.add(op.withAttempt());
      }
    }
    await _syncQueue.replaceAll(remaining);
    if (remaining.isNotEmpty) {
      _syncBackoffTimer?.cancel();
      final wait = _syncBackoffSec;
      _syncBackoffSec = (_syncBackoffSec * 2).clamp(2, 30);
      _syncBackoffTimer = Timer(Duration(seconds: wait), () {
        unawaited(flushPendingSyncQueue());
      });
    }
    notifyListeners();
  }

  Future<void> setAppearanceSettings({
    bool? lowLight,
    bool? reducedMotion,
  }) async {
    final prefs = await SharedPreferences.getInstance();
    if (lowLight != null) {
      _lowLightTheme = lowLight;
      await prefs.setBool(_prefLowLightKey, lowLight);
    }
    if (reducedMotion != null) {
      _reducedMotion = reducedMotion;
      await prefs.setBool(_prefReducedMotionKey, reducedMotion);
    }
    notifyListeners();
  }

  Future<void> previewVoiceAndHaptics() async {
    await _audioHaptic.previewAlertSample();
  }

  void clearError() {
    _errorMessage = null;
    notifyListeners();
  }

  Future<void> acceptConsent(bool accepted) async {
    _consentAccepted = accepted;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_prefConsentKey, accepted);
    notifyListeners();
  }

  Future<void> withdrawConsentAndReset() async {
    _busy = true;
    _errorMessage = null;
    notifyListeners();
    try {
      await _location.stopTracking();
      _liveGpsEnabled = false;
      await _api.updateConsent(
        host: _backendHost,
        vehicleId: _state.vehicleId,
        locationSharing: false,
        withdrawCompletely: true,
      );
      _consentAccepted = false;
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool(_prefConsentKey, false);
      _state = DriverGuidanceState.initial().copyWith(vehicleId: _state.vehicleId);
      _history = const [];
      await _persistHistory();
    } catch (e) {
      _errorMessage = 'Consent withdrawal error: $e';
    } finally {
      _busy = false;
      notifyListeners();
    }
  }

  Future<void> connectVehicle(String rawVehicleId) async {
    final vid = rawVehicleId.trim().toUpperCase();
    if (vid.isEmpty) {
      _errorMessage = 'Vehicle ID cannot be empty.';
      notifyListeners();
      return;
    }

    _busy = true;
    _errorMessage = null;
    notifyListeners();

    try {
      _consentAccepted = true;
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_prefVehicleIdKey, vid);
      await prefs.setBool(_prefConsentKey, true);

      final token = await _api.createAuthSession(host: _backendHost, vehicleId: vid);

      var lat = _state.driverLocation.latitude;
      var lon = _state.driverLocation.longitude;
      var heading = _state.heading;
      var speed = _state.speedKmh;

      if (_liveGpsEnabled) {
        try {
          final sample = await _location.getCurrentPosition();
          if (sample != null) {
            lat = sample.latitude;
            lon = sample.longitude;
            heading = sample.heading;
            speed = sample.speedKmh;
          }
        } catch (_) {}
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

      _state = _state.copyWith(
        vehicleId: vid,
        registered: true,
        driverLocation: LatLng(lat, lon),
        heading: heading,
        speedKmh: speed,
        lastSyncAt: DateTime.now(),
      );

      _ws.connect(_backendHost, vehicleId: vid, authToken: token);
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
      final resp = await _api.fetchAlerts(host: _backendHost, vehicleId: _state.vehicleId);
      final rawList = resp['history'] as List<dynamic>? ?? [];
      final synced = rawList
          .whereType<Map<String, dynamic>>()
          .map(DriverAlertEntry.fromJson)
          .toList();
      _state = _state.copyWith(lastSyncAt: DateTime.now());
      if (synced.isNotEmpty) {
        _history = synced;
        await _persistHistory();
      }
      notifyListeners();
    } catch (_) {}
  }

  Future<void> toggleLiveGps(bool enabled) async {
    _errorMessage = null;
    if (enabled) {
      _liveGpsEnabled = true;
      notifyListeners();
      await _location.startTracking(
        onPosition: (sample) async {
          _state = _state.copyWith(
            driverLocation: LatLng(sample.latitude, sample.longitude),
            speedKmh: sample.speedKmh,
            heading: sample.heading,
            driveModeActive: _applySpeedHysteresis(sample.speedKmh),
          );
          notifyListeners();
          if (_state.registered && _state.locationSharing) {
            try {
              await _api.updateVehicleLocation(
                host: _backendHost,
                vehicleId: _state.vehicleId,
                latitude: sample.latitude,
                longitude: sample.longitude,
                heading: sample.heading,
                speedKmh: sample.speedKmh,
                locationSharing: _state.locationSharing,
              );
              _state = _state.copyWith(lastSyncAt: DateTime.now());
              await flushPendingSyncQueue();
            } catch (e) {
              await _syncQueue.enqueue(
                QueuedSyncOp(
                  id: 'loc_${_state.vehicleId}',
                  kind: 'location',
                  payload: {
                    'latitude': sample.latitude,
                    'longitude': sample.longitude,
                    'heading': sample.heading,
                    'speed_kmh': sample.speedKmh,
                    'location_sharing': _state.locationSharing,
                  },
                  createdAtIso: DateTime.now().toUtc().toIso8601String(),
                ),
              );
              _errorMessage = 'Offline queued (${_syncQueue.count} pending): $e';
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
    _state = _state.copyWith(locationSharing: share);
    _errorMessage = null;
    if (!share) {
      await _location.stopTracking();
      _liveGpsEnabled = false;
    }
    notifyListeners();

    try {
      await _api.updateConsent(
        host: _backendHost,
        vehicleId: _state.vehicleId,
        locationSharing: share,
        withdrawCompletely: false,
      );
      _state = _state.copyWith(lastSyncAt: DateTime.now());
    } catch (e) {
      _errorMessage = 'Failed to update location sharing preference: $e';
      notifyListeners();
    }
  }

  Future<void> acknowledgeCurrentAlert() async {
    if (_busy || _state.acknowledged || !_state.isActionable) return;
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
      final ackAlertId = resp['alert_id'] as String? ?? _state.activeAlertId;
      _state = _state.copyWith(
        acknowledged: true,
        lastAckRoundtripMs: rtt,
      );

      _history = [
        for (final entry in _history)
          if (entry.alertId == ackAlertId)
            entry.copyWith(acknowledged: true, ackRoundtripMs: rtt)
          else
            entry,
      ];
      await _persistHistory();
    } catch (e) {
      await _syncQueue.enqueue(
        QueuedSyncOp(
          id: 'ack_${_state.activeAlertId ?? 'current'}',
          kind: 'acknowledge',
          payload: {
            'alert_id': _state.activeAlertId,
            'emergency_id': _state.activeEmergencyId,
          },
          createdAtIso: DateTime.now().toUtc().toIso8601String(),
        ),
      );
      _errorMessage = 'Acknowledgement queued offline (${_syncQueue.count} pending): $e';
    } finally {
      _busy = false;
      notifyListeners();
    }
  }

  void _handleWsEvent(Map<String, dynamic> msg) {
    final event = msg['event'] as String? ?? '';
    final payload = msg['payload'] as Map<String, dynamic>? ?? {};

    if (event == 'SNAPSHOT_SYNC') {
      final action = payload['current_action'] as String? ?? 'NO_ALERT';
      final severity = payload['current_severity'] as String? ?? 'NOMINAL';
      final activeAlert = payload['active_alert'] as Map<String, dynamic>?;
      _state = _state.copyWith(
        assignedAction: action,
        alertSeverity: severity,
        activeEmergencyId: msg['emergency_id'] as String?,
        activeAlertId: activeAlert?['alert_id'] as String?,
        distanceM: (activeAlert?['distance_m'] as num?)?.toDouble() ?? _state.distanceM,
        etaSeconds: (activeAlert?['eta_seconds'] as num?)?.toDouble() ?? _state.etaSeconds,
        obstructionScore: (activeAlert?['obstruction_score'] as num?)?.toDouble() ?? _state.obstructionScore,
        lastSyncAt: DateTime.now(),
      );
      notifyListeners();
      return;
    }

    if (event == 'TARGETED_ALERT' || event == 'DRIVER_TELEMETRY_UPDATE') {
      final action = payload['action'] as String? ?? 'NO_ALERT';
      final actionChanged = payload['action_changed'] == true;
      final alertId = payload['alert_id'] as String?;
      final emergencyId = msg['emergency_id'] as String? ?? 'AMB001';
      final emgType = payload['emergency_type'] as String?;
      final severity = payload['alert_severity'] as String? ?? 'WARNING';
      final advisoryMessage = payload['advisory_message'] as String? ?? '';
      final expiresRaw = payload['expires_at'] as String?;
      final expiresAt = expiresRaw != null ? DateTime.tryParse(expiresRaw)?.toUtc() : null;
      final why = (payload['why_advisory'] as Map<String, dynamic>?) ?? const {};

      final emgLocMap = payload['emergency_location'] as Map<String, dynamic>?;
      final emgLatLng = emgLocMap != null
          ? LatLng(
              (emgLocMap['latitude'] as num).toDouble(),
              (emgLocMap['longitude'] as num).toDouble(),
            )
          : _state.emergencyLocation;

      final polygon = DriverGuidanceState.parsePolygon(
        payload['corridor_polygon'] as Map<String, dynamic>?,
      );
      final path = DriverGuidanceState.parsePath(payload['predicted_path'] as List<dynamic>?);

      final isNewActiveAlert = event == 'TARGETED_ALERT' &&
          actionChanged &&
          action != 'NO_ALERT' &&
          (alertId != _lastAlertIdSpoken || action != _lastSpokenAction);

      final isSimulated = payload['is_simulated'] == true;
      final vehLocMap = payload['vehicle_location'] as Map<String, dynamic>?;
      final updatedDriverLatLng = (!_liveGpsEnabled && isSimulated && vehLocMap != null)
          ? LatLng(
              (vehLocMap['latitude'] as num).toDouble(),
              (vehLocMap['longitude'] as num).toDouble(),
            )
          : _state.driverLocation;
      final updatedSpeedKmh = (!_liveGpsEnabled && isSimulated && payload['vehicle_speed_kmh'] != null)
          ? (payload['vehicle_speed_kmh'] as num).toDouble()
          : _state.speedKmh;
      final updatedHeading = (!_liveGpsEnabled && isSimulated && payload['vehicle_heading'] != null)
          ? (payload['vehicle_heading'] as num).toDouble()
          : _state.heading;

      _state = _state.copyWith(
        activeEmergencyId: emergencyId,
        activeEmergencyType: emgType,
        activeAlertId: alertId ?? _state.activeAlertId,
        driverLocation: updatedDriverLatLng,
        speedKmh: updatedSpeedKmh,
        heading: updatedHeading,
        assignedAction: action,
        alertSeverity: severity,
        advisoryMessage: advisoryMessage,
        expiresAt: expiresAt,
        lastSyncAt: DateTime.now(),
        whyAdvisory: why,
        safetyStatus: payload['safety_status'] as String? ?? 'CLEAR',
        obstructionScore: (payload['obstruction_score'] as num?)?.toDouble() ?? 0.0,
        distanceM: (payload['distance_m'] as num?)?.toDouble() ?? 0.0,
        etaSeconds: (payload['eta_seconds'] as num?)?.toDouble() ?? 0.0,
        signedLateralOffsetM: (payload['signed_lateral_offset_m'] as num?)?.toDouble() ?? 0.0,
        reason: payload['reason'] as String? ?? '',
        emergencyLocation: emgLatLng,
        emergencyHeading: (payload['emergency_heading'] as num?)?.toDouble() ?? _state.emergencyHeading,
        corridorPolygon: polygon,
        predictedPath: path,
        acknowledged: actionChanged ? false : _state.acknowledged,
      );

      if (action == 'NO_ALERT') {
        _lastSpokenAction = 'NO_ALERT';
      }

      if (isNewActiveAlert) {
        _lastSpokenAction = action;
        _lastAlertIdSpoken = alertId;
        _audioHaptic.triggerForAction(action);
        _push.notify(title: 'ELMS Alert ($emergencyId)', body: action);
        if (alertId != null) {
          _api.confirmAlertReceipt(
            host: _backendHost,
            vehicleId: _state.vehicleId,
            alertId: alertId,
            emergencyId: emergencyId,
            status: 'DISPLAYED',
            channel: 'ws',
          );
        }

        final newEntry = DriverAlertEntry(
          alertId: alertId ?? 'WS-${DateTime.now().millisecondsSinceEpoch}',
          emergencyId: emergencyId,
          action: action,
          alertSeverity: severity,
          distanceM: _state.distanceM,
          etaSeconds: _state.etaSeconds,
          obstructionScore: _state.obstructionScore,
          safetyStatus: _state.safetyStatus,
          reason: _state.reason,
          whyAdvisory: why,
          timestamp: msg['timestamp'] as String? ?? DateTime.now().toUtc().toIso8601String(),
        );
        _history = [newEntry, ..._history].take(50).toList();
        _persistHistory();
      }

      notifyListeners();
    } else if (event == 'CORRIDOR_CLEARED' ||
        event == 'MISSION_STOPPED' ||
        event == 'SIMULATION_STOPPED') {
      final stoppedId = msg['emergency_id'] as String?;
      if (stoppedId == null ||
          _state.activeEmergencyId == null ||
          stoppedId == _state.activeEmergencyId) {
        _lastSpokenAction = 'NO_ALERT';
        _state = _state.copyWith(
          assignedAction: 'NO_ALERT',
          alertSeverity: 'CLEARED',
          safetyStatus: 'CLEARED',
          obstructionScore: 0.0,
          distanceM: 0.0,
          etaSeconds: 0.0,
          lastSyncAt: DateTime.now(),
          reason: 'Emergency advisory ended.',
          clearEmergency: true,
        );
        notifyListeners();
      }
    }
  }

  Future<void> _persistHistory() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_prefHistoryKey, DriverAlertEntry.encodeList(_history));
    } catch (_) {}
  }

  bool _disposed = false;

  @override
  void notifyListeners() {
    if (!_disposed) {
      super.notifyListeners();
    }
  }

  @override
  void dispose() {
    _disposed = true;
    _expiryCheckTimer?.cancel();
    _syncBackoffTimer?.cancel();
    _wsEventsSub?.cancel();
    _wsStatusSub?.cancel();
    _wsLatencySub?.cancel();
    _fcmTokenSub?.cancel();
    _fcmFgSub?.cancel();
    _push.dispose();
    _location.stopTracking();
    _audioHaptic.dispose();
    _ws.dispose();
    super.dispose();
  }
}
