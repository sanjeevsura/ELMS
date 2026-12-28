import 'dart:async';
import 'dart:math';

import 'server_endpoint.dart';
import 'connection_help.dart';

import 'package:flutter/widgets.dart';
import 'package:latlong2/latlong.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../models/driver_models.dart';
import '../models/road_advisory.dart';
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
  static const String _prefPendingLeaveKey = 'elms_pending_leave_id';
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
  String? _participationId;
  String? _pendingLeaveId;
  bool _leaving = false;
  bool get leavePending => _pendingLeaveId != null;
  String get modeLabel => secureMode
      ? (leavePending
            ? 'OPTED OUT · SERVER CONFIRMATION PENDING'
            : !secureReady
            ? 'PAIR / RECONNECT IN SETTINGS'
            : _state.registered
            ? 'SECURE · PARTICIPATING'
            : _state.locationSharing
            ? 'READY TO JOIN · CONNECT'
            : 'OPTED OUT · NO LIVE ALERTS')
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
  String get alertLanguage => _audioHaptic.languageCode;
  bool get citizenMode => _state.citizenMode;
  Future<void> setCitizenMode(bool enabled) async {
    if (_state.registered || _busy || _leaving || !canConfigureWhileParked)
      return;
    _state = _state.copyWith(citizenMode: enabled);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool('elms_citizen_mode', enabled);
    notifyListeners();
  }

  bool get canConfigureWhileParked =>
      !_state.isActionable &&
      (!_state.registered || (hasKnownLocation && _state.speedKmh <= 3));

  Future<bool> previewVoice(
    String language, {
    String vehicleType = "AMBULANCE",
  }) async {
    if (!canConfigureWhileParked) return false;
    return _audioHaptic.preview(
      language,
      vehicleType: vehicleType,
      citizen: citizenMode,
    );
  }

  bool _claimAlert(String? id) {
    if (id == null || id.isEmpty || !_presentedAlerts.add(id)) return false;
    if (_presentedAlerts.length > 64)
      _presentedAlerts.remove(_presentedAlerts.first);
    return true;
  }

  DriverGuidanceState _state = DriverGuidanceState.initial();
  DriverGuidanceState get state => _state;

  List<DriverAlertEntry> _history = const [];
  List<DriverAlertEntry> get history => _history;

  final Set<String> _presentedAlerts = <String>{};
  DateTime? _lastGuidanceEventAt;
  DateTime? _guidanceDeadline;
  Timer? _guidanceTimer;
  DateTime? _lastGpsObservedAt;
  DriverLocationSample? _lastDeviceFix;
  bool _locationSyncInFlight = false;
  bool get hasKnownLocation =>
      (!secureMode && _state.registered) ||
      (_lastGpsObservedAt != null &&
          DateTime.now().toUtc().difference(_lastGpsObservedAt!) <=
              const Duration(seconds: 15));

  Future<void> initialize() async {
    WidgetsBinding.instance.addObserver(this);
    final prefs = await SharedPreferences.getInstance();
    _backendHost =
        normalizeHost(prefs.getString(_prefHostKey) ?? defaultHost) ??
        defaultHost;
    final savedVehicleId = prefs.getString(_prefVehicleIdKey) ?? 'V102';
    _audioHaptic.soundEnabled = prefs.getBool(_prefSoundKey) ?? true;
    _audioHaptic.hapticsEnabled = prefs.getBool(_prefHapticsKey) ?? true;
    _audioHaptic.languageCode =
        prefs.getString(alertLanguagePreference) ?? 'en';

    final rawHistory = prefs.getString(_prefHistoryKey);
    if (rawHistory != null && rawHistory.isNotEmpty) {
      try {
        _history = DriverAlertEntry.decodeList(rawHistory);
      } catch (_) {}
    }

    // Process restart never silently resumes participation.
    if (secureMode) {
      _pendingLeaveId =
          prefs.getString(_prefPendingLeaveKey) ??
          prefs.getString(participationPreferenceKey);
      if (_pendingLeaveId != null)
        await prefs.setString(_prefPendingLeaveKey, _pendingLeaveId!);
    }
    await prefs.remove(participationPreferenceKey);
    _state = _state.copyWith(
      vehicleId: savedVehicleId,
      citizenMode: prefs.getBool("elms_citizen_mode") ?? false,
      locationSharing: !secureMode,
    );
    if (secureMode)
      _invalidateGuidance(
        'OPTED_OUT',
        'Join explicitly to receive live alerts.',
      );
    await _push.initialize();
    await _audioHaptic.initialize();

    _fcmTokenSub = _push.tokenStream.listen((token) async {
      if (_state.registered && token.isNotEmpty) {
        final session = _participationId;
        try {
          await _api.updateFcmToken(
            host: _backendHost,
            vehicleId: _state.vehicleId,
            fcmToken: token,
            participationId: session,
          );
        } catch (e) {
          if (secureMode &&
              session == _participationId &&
              e is DriverApiException &&
              e.sessionRejected) {
            await _leaveSecureParticipation();
          }
        }
      }
    });
    _fcmFgSub = _push.foregroundAlerts.listen((data) {
      final action = data['action']?.toString() ?? 'NO_ALERT';
      final deadline = parseGuidanceDeadline(data['guidance_valid_until']);
      final eventAt = DateTime.tryParse(
        data['event_timestamp']?.toString() ?? '',
      );
      if (deadline == null ||
          eventAt == null ||
          !eventAt.isUtc ||
          (_lastGuidanceEventAt != null &&
              eventAt.isBefore(_lastGuidanceEventAt!)) ||
          data['vehicle_id'] != _state.vehicleId ||
          !_state.registered ||
          !_state.locationSharing ||
          (secureMode &&
              (_participationId == null ||
                  data['participation_id'] != _participationId)))
        return;
      final advisory = RoadAdvisory(
        action: action,
        vehicleType: data['emergency_type']?.toString() ?? 'UNKNOWN',
        direction: data['source_direction']?.toString() ?? 'UNKNOWN',
        multiple: data['safety_status'] == 'MULTIPLE_EMERGENCIES',
        citizen: citizenMode,
      );
      final id = data['alert_id']?.toString();
      if (advisory.actionable && _claimAlert(id)) {
        _audioHaptic.triggerForAction(
          action,
          direction: advisory.direction,
          vehicleType: advisory.vehicleType,
          multiple: advisory.multiple,
          citizen: advisory.citizen,
          deadline: deadline,
        );
        _push.notify(
          title: 'ELMS · ${advisory.typeLabel}',
          body: alertLanguage == "en"
              ? advisory.notificationBody
              : advisory.spoken(alertLanguage),
          alertId: id,
          validUntil: deadline,
          participationId: _participationId,
          vehicleId: _state.vehicleId,
        );
      }
    });

    _wsStatusSub = _ws.statusStream.listen((status) {
      _wsStatus = status;
      if (_ws.failure != null) {
        _errorMessage = _ws.failure;
        _paired = false;
        if (secureMode) unawaited(_leaveSecureParticipation());
        _api.setCredential(null, null);
        _ws.setCredential(null, null);
      }
      if (status != DriverWsStatus.connected &&
          (!secureMode || _state.registered)) {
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
      if (status == DriverWsStatus.connected && leavePending)
        unawaited(_retryLeave());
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
    if (sameIdentity && !secure) {
      _errorMessage = null;
      if (_wsStatus != DriverWsStatus.connected) {
        _ws.connect(_backendHost, vehicleId: id);
      }
      notifyListeners();
      return;
    }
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
          health.reachable
              ? 'Server is not ready for secure pairing. Check authentication and database.'
              : health.message,
        );
      }
    }
    if (secureMode && (_participationId != null || leavePending)) {
      // Re-pairing the same identity after a restart is necessary to retry
      // its remembered revocation. Never discard a pending stop by switching IDs.
      if (!sameIdentity || _paired) {
        await _leaveSecureParticipation();
        if (leavePending && !sameIdentity)
          throw StateError(
            'Server has not confirmed opt-out. Re-pair this vehicle and retry before changing vehicle or server.',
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
    _lastGpsObservedAt = null;
    _lastDeviceFix = null;
    _backendHost = normalized;
    _state = _state.copyWith(locationSharing: !secure);
    if (secure)
      _invalidateGuidance(
        'OPTED_OUT',
        'Join explicitly to receive live alerts.',
      );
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
    String? language,
  }) async {
    _audioHaptic.soundEnabled = sound;
    _audioHaptic.hapticsEnabled = haptics;
    if (language != null && RoadAdvisory.languages.containsKey(language))
      _audioHaptic.languageCode = language;
    if (!sound || !haptics) await _audioHaptic.stopGuidance();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_prefSoundKey, sound);
    await prefs.setBool(_prefHapticsKey, haptics);
    await prefs.setString(alertLanguagePreference, _audioHaptic.languageCode);
    notifyListeners();
  }

  void clearError() {
    _errorMessage = null;
    notifyListeners();
  }

  static String _newParticipationId() {
    final random = Random.secure();
    return List.generate(
      16,
      (_) => random.nextInt(256).toRadixString(16).padLeft(2, '0'),
    ).join();
  }

  Future<void> connectVehicle(String rawVehicleId) async {
    if (_busy || _leaving) return;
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
            !_state.locationSharing ||
            leavePending ||
            _state.registered)) {
      _errorMessage = 'Pair this ID, opt in, and enable live GPS. End any previous session first.';
      notifyListeners();
      return;
    }
    _busy = true;
    _errorMessage = null;
    final session = secureMode ? _newParticipationId() : null;
    _participationId = session;
    notifyListeners();

    try {
      final prefs = await SharedPreferences.getInstance();
      // If killed during registration, retry revocation on next secure pairing.
      if (session != null) await prefs.setString(_prefPendingLeaveKey, session);

      var lat = _state.driverLocation.latitude;
      var lon = _state.driverLocation.longitude;
      var heading = _state.heading;
      var speed = _state.speedKmh;
      DateTime? observedAt;

      if (_liveGpsEnabled) {
        try {
          final cached = _lastDeviceFix;
          final age = cached == null
              ? null
              : DateTime.now().toUtc().difference(cached.observedAt.toUtc());
          final sample =
              age != null &&
                  age >= const Duration(seconds: -5) &&
                  age <= const Duration(seconds: 10)
              ? cached
              : await _location.getCurrentPosition();
          if (sample != null) {
            lat = sample.latitude;
            lon = sample.longitude;
            heading = sample.heading;
            speed = sample.speedKmh;
            observedAt = sample.observedAt;
            _lastDeviceFix = sample;
          }
        } on TimeoutException {
          throw StateError(
            'GPS fix timed out. Enable location and retry when parked.',
          );
        }
        if (observedAt == null)
          throw StateError('Waiting for a fresh GPS fix.');
      }

      if ((secureMode || _liveGpsEnabled) &&
          (observedAt == null ||
              DateTime.now().toUtc().difference(observedAt.toUtc()) >
                  const Duration(seconds: 10) ||
              DateTime.now().toUtc().difference(observedAt.toUtc()) <
                  const Duration(seconds: -5))) {
        throw StateError('Waiting for a fresh GPS fix.');
      }
      if (session != null && session != _participationId) return;
      final result = await _api.registerVehicle(
        host: _backendHost,
        vehicleId: vid,
        latitude: lat,
        longitude: lon,
        heading: heading,
        speedKmh: speed,
        locationSharing: _state.locationSharing,
        fcmToken: _push.currentToken,
        citizenMode: citizenMode,
        observedAt: observedAt,
        participationId: session,
      );
      if (session != null) {
        if (session != _participationId) return;
        if (result['participation_id'] != session)
          throw StateError('Server did not confirm participation.');
        await prefs.setString(participationPreferenceKey, session);
        if (session != _participationId) {
          await prefs.remove(participationPreferenceKey);
          return;
        }
        await prefs.remove(_prefPendingLeaveKey);
        if (session != _participationId) {
          if (_pendingLeaveId == session)
            await prefs.setString(_prefPendingLeaveKey, session);
          await prefs.remove(participationPreferenceKey);
          return;
        }
      }

      final fcmToken = _push.currentToken;
      if (fcmToken != null && fcmToken.isNotEmpty) {
        try {
          await _api.updateFcmToken(
            host: _backendHost,
            vehicleId: vid,
            fcmToken: fcmToken,
            participationId: session,
          );
        } catch (_) {}
      }

      if (session != null && session != _participationId) return;
      // An archive belongs to the identity that actually joined, never to
      // an ID merely typed into the form.
      if (vid != _state.vehicleId) {
        _ws.disconnect();
        _state = _state.copyWith(vehicleId: vid, registered: false);
        _invalidateGuidance('UNAVAILABLE', 'Switching vehicle identity.');
        _history = [];
        await _persistHistory();
        await prefs.setString(_prefVehicleIdKey, vid);
      }
      if (session != null && session != _participationId) return;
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

      if (!secureMode) _ws.connect(_backendHost, vehicleId: vid);
      await syncAlertHistory();
    } catch (e) {
      if (session != null && session == _participationId)
        await _leaveSecureParticipation();
      _errorMessage = 'Join not confirmed. ${operationError(e, _backendHost)}';
    } finally {
      _busy = false;
      notifyListeners();
    }
  }

  Future<void> syncAlertHistory() async {
    final host = _backendHost;
    final vehicleId = _state.vehicleId;
    final before = _history.map((entry) => entry.alertId).toSet();
    try {
      final resp = await _api.fetchAlerts(host: host, vehicleId: vehicleId);
      if (_backendHost != host ||
          _state.vehicleId != vehicleId ||
          resp['vehicle_id'] != vehicleId ||
          resp['history'] is! List) {
        return;
      }
      final synced = (resp['history'] as List<dynamic>)
          .whereType<Map<String, dynamic>>()
          .map(DriverAlertEntry.fromJson)
          .toList();
      final syncedIds = synced.map((entry) => entry.alertId).toSet();
      // Keep just-arrived WS events not included in the server snapshot.
      _history = [
        ..._history.where(
          (entry) =>
              !before.contains(entry.alertId) &&
              !syncedIds.contains(entry.alertId),
        ),
        ...synced,
      ].take(50).toList();
      await _persistHistory();
      notifyListeners();
    } catch (_) {}
  }

  Future<void> toggleLiveGps(bool enabled) async {
    _errorMessage = null;
    if (enabled) {
      if (secureMode && (!_state.locationSharing || !secureReady)) {
        _errorMessage = 'Pair and explicitly opt in before enabling live GPS.';
        notifyListeners();
        return;
      }
      _location.keepRunningInBackground = secureMode && _state.locationSharing;
      _liveGpsEnabled = true;
      _lastGpsObservedAt = null;
      _lastDeviceFix = null;
      notifyListeners();
      await _location.startTracking(
        onPosition: (sample) async {
          if (!_liveGpsEnabled ||
              (_lastGpsObservedAt != null &&
                  !sample.observedAt.isAfter(_lastGpsObservedAt!)))
            return;
          _lastGpsObservedAt = sample.observedAt;
          _lastDeviceFix = sample;
          _state = _state.copyWith(
            driverLocation: LatLng(sample.latitude, sample.longitude),
            speedKmh: sample.speedKmh,
            heading: sample.heading,
          );
          notifyListeners();
          if (_state.registered &&
              (!_locationSyncInFlight) &&
              (!secureMode || _state.locationSharing)) {
            _locationSyncInFlight = true;
            final session = _participationId;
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
                participationId: session,
              );
            } catch (e) {
              if (secureMode &&
                  session == _participationId &&
                  e is DriverApiException &&
                  e.sessionRejected) {
                await _leaveSecureParticipation();
                return;
              }
              _errorMessage =
                  'Location not synced. ${operationError(e, _backendHost)}';
              notifyListeners();
            } finally {
              _locationSyncInFlight = false;
            }
          }
        },
        onError: (msg) {
          _liveGpsEnabled = false;
          if (secureMode) unawaited(_leaveSecureParticipation());
          _errorMessage = msg;
          notifyListeners();
        },
      );
    } else {
      if (secureMode) {
        await _leaveSecureParticipation();
        return;
      }
      await _location.stopTracking();
      _liveGpsEnabled = false;
      notifyListeners();
    }
  }

  Future<void> toggleShareLocation(bool share) async {
    if (secureMode) {
      if (share && _busy) return;
      if (!share) {
        await _leaveSecureParticipation();
      } else {
        if (leavePending) await _retryLeave();
        if (leavePending || _leaving) return;
        _state = _state.copyWith(locationSharing: true, registered: false);
        _invalidateGuidance(
          'UNAVAILABLE',
          'Enable GPS and connect to join ELMS.',
        );
        notifyListeners();
      }
      return;
    }
    _state = _state.copyWith(locationSharing: share);
    if (!share) _invalidateGuidance('OPTED_OUT', 'Location sharing stopped.');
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
      _errorMessage =
          'Location sharing not confirmed. ${operationError(e, _backendHost)}';
      notifyListeners();
    }
  }

  Future<void> _leaveSecureParticipation() async {
    final session = _participationId;
    _participationId = null;
    if (session != null) _pendingLeaveId = session;
    _liveGpsEnabled = false;
    _lastGpsObservedAt = null;
    _lastDeviceFix = null;
    _state = _state.copyWith(locationSharing: false, registered: false);
    _invalidateGuidance(
      'OPTED_OUT',
      'No live alerts. Join again only if you choose.',
    );
    notifyListeners();
    final prefs = await SharedPreferences.getInstance();
    if (_pendingLeaveId != null)
      await prefs.setString(_prefPendingLeaveKey, _pendingLeaveId!);
    await prefs.remove(participationPreferenceKey);
    await _location.stopTracking();
    await _push.clearAlerts();
    await _retryLeave();
  }

  Future<void> retryOptOut() => _retryLeave();

  Future<void> _retryLeave() async {
    final pending = _pendingLeaveId;
    if (pending == null || _leaving) return;
    _leaving = true;
    try {
      final result = await _api.leaveParticipation(
        host: _backendHost,
        vehicleId: _state.vehicleId,
        participationId: pending,
      );
      if (result['status'] != 'revoked')
        throw StateError('Participation revocation not confirmed.');
      if (_pendingLeaveId == pending) {
        _pendingLeaveId = null;
        final prefs = await SharedPreferences.getInstance();
        await prefs.remove(_prefPendingLeaveKey);
      }
      _errorMessage = null;
    } catch (_) {
      _errorMessage = 'Location stopped locally. Server confirmation pending; retry when online.';
    } finally {
      _leaving = false;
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
      final ackAlertId = resp['alert_id'] as String?;
      if (ackAlertId != submittedAlertId ||
          !const {
            'acknowledged',
            'already_acknowledged',
          }.contains(resp['status'])) {
        throw StateError('Server did not confirm this alert receipt.');
      }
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
      _errorMessage =
          'Receipt not confirmed. ${operationError(e, _backendHost)}';
    } finally {
      _busy = false;
      notifyListeners();
    }
  }

  void _handleWsEvent(Map<String, dynamic> msg) {
    final event = msg['event'] as String? ?? '';
    final payload = msg['payload'] as Map<String, dynamic>? ?? {};

    if (event == 'PARTICIPATION_ENDED' &&
        secureMode &&
        payload['participation_id'] == _participationId &&
        _participationId != null) {
      unawaited(_leaveSecureParticipation());
      return;
    }
    if (event == 'TARGETED_ALERT' || event == 'DRIVER_TELEMETRY_UPDATE') {
      if (msg['vehicle_id'] != _state.vehicleId) return;
      if (secureMode &&
          (payload['is_simulated'] == true ||
              !_state.registered ||
              _participationId == null ||
              payload['participation_id'] != _participationId))
        return;
      if (!_state.locationSharing ||
          (!_state.registered && payload['is_simulated'] != true))
        return;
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
        emergencyType: payload['emergency_type'] as String? ?? "UNKNOWN",
        sourceDirection: payload['source_direction'] as String? ?? "UNKNOWN",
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
        unawaited(_audioHaptic.stopGuidance());
        unawaited(_push.clearAlerts());
      }

      if (isNewActiveAlert) {
        final advisory = RoadAdvisory(
          action: action,
          vehicleType: _state.emergencyType,
          direction: _state.sourceDirection,
          multiple: multiple,
          citizen: citizenMode,
        );
        // The same server alert may arrive by both WebSocket and FCM.
        // Never announce twice within this process, even after a reconnect.
        if (_claimAlert(alertId)) {
          _audioHaptic.triggerForAction(
            action,
            direction: advisory.direction,
            vehicleType: advisory.vehicleType,
            multiple: multiple,
            citizen: advisory.citizen,
            deadline: deadline,
          );
          _push.notify(
            title: 'ELMS · ${advisory.typeLabel}',
            body: alertLanguage == "en"
                ? advisory.notificationBody
                : advisory.spoken(alertLanguage),
            alertId: alertId,
            validUntil: deadline,
            participationId: _participationId,
            vehicleId: _state.vehicleId,
          );
        }

        final newEntry = DriverAlertEntry(
          alertId: alertId ?? 'WS-${DateTime.now().millisecondsSinceEpoch}',
          emergencyId: emergencyId,
          emergencyType: _state.emergencyType,
          sourceDirection: _state.sourceDirection,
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
    } else if (event == 'MISSION_STOPPED' ||
        event == 'SIMULATION_STOPPED' ||
        event == 'MISSION_PAUSED') {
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
        event == 'MISSION_PAUSED' ? 'STALE' : 'INACTIVE',
        event == 'MISSION_PAUSED'
            ? 'Emergency telemetry paused. Stay aware of road conditions.'
            : 'Emergency mission ended. Stay aware of road conditions.',
      );
      notifyListeners();
    }
  }

  void _invalidateGuidance(String status, String reason) {
    _guidanceTimer?.cancel();
    _guidanceTimer = null;
    _guidanceDeadline = null;
    unawaited(_push.clearAlerts());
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
