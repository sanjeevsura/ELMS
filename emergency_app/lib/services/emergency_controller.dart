import 'dart:async';

import 'server_endpoint.dart';
import 'connection_help.dart';

import 'package:flutter/foundation.dart';
import 'package:latlong2/latlong.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../models/elms_models.dart';
import 'api_client.dart';
import 'location_service.dart';
import 'ws_service.dart';

class EmergencyController extends ChangeNotifier {
  EmergencyController({
    EmergencyApiClient? apiClient,
    EmergencyWsService? wsService,
    EmergencyLocationService? locationService,
  }) : _api = apiClient ?? EmergencyApiClient(),
       _ws = wsService ?? EmergencyWsService(),
       _location = locationService ?? EmergencyLocationService();

  static const String _prefHostKey = 'elms_backend_host';
  static const String _prefMapLayerKey = 'elms_map_layer';
  static const String defaultHost = '10.0.2.2:8000';
  static const String appVersion = 'v2.0.0';

  final EmergencyApiClient _api;
  final EmergencyWsService _ws;
  final EmergencyLocationService _location;

  StreamSubscription<Map<String, dynamic>>? _wsEventsSub;
  StreamSubscription<WsConnectionStatus>? _wsStatusSub;
  StreamSubscription<int?>? _wsLatencySub;
  Timer? _missionClockTimer;
  Timer? _corridorExpiryTimer;
  DateTime? _corridorDeadline;
  DateTime? _lastServerMutation;
  DateTime? _lastGpsObserved;
  LatLng? _lastDevicePosition;
  DeviceLocationResult? _lastDeviceFix;
  LatLng? get freshDevicePosition {
    final observed = _lastGpsObserved;
    if (!_realGpsEnabled || observed == null || _lastDevicePosition == null)
      return null;
    final age = DateTime.now().toUtc().difference(observed.toUtc());
    return age >= const Duration(seconds: -5) &&
            age <= const Duration(seconds: 15)
        ? _lastDevicePosition
        : null;
  }

  /// Explicit GPS lookup for map browsing; never posts this fix to ELMS.
  Future<LatLng?> lookupDevicePosition() async {
    final fix = await _location.getCurrentPosition();
    if (fix == null) return null;
    final age = DateTime.now().toUtc().difference(fix.observedAt.toUtc());
    if (age < const Duration(seconds: -5) || age > const Duration(seconds: 15))
      return null;
    if (!fix.latitude.isFinite ||
        !fix.longitude.isFinite ||
        fix.latitude.abs() > 90 ||
        fix.longitude.abs() > 180)
      return null;
    return LatLng(fix.latitude, fix.longitude);
  }

  bool _missionKnown = false;
  bool _syncing = false;
  bool _pausePending = false;
  bool _localPause = false;
  bool _serverPaused = false;
  bool _resuming = false;
  bool _locationSyncInFlight = false;
  bool _resumeRequested = false;
  DateTime? get lastGpsObserved => _lastGpsObserved;
  bool get hasKnownPosition =>
      _lastGpsObserved != null || _lastCorridorUpdateAt != null || _simEnabled;
  String? _pauseGeneration;
  bool get missionStatusKnown => !secureMode || _missionKnown;
  bool get syncingMission => _syncing;
  bool get pausePending => _pausePending;
  bool get corridorFresh =>
      _corridor.active &&
      !_localPause &&
      !_serverPaused &&
      _corridorDeadline != null &&
      _corridorDeadline!.isAfter(DateTime.now().toUtc());

  String _backendHost = defaultHost;
  String get backendHost => _backendHost;
  bool get secureMode => ServerEndpoint.isSecure(_backendHost);
  bool _paired = false;
  bool get paired => _paired;
  bool get secureReady =>
      !secureMode ||
      (_paired &&
          _assignedType != null &&
          _wsStatus == WsConnectionStatus.connected);
  String get modeLabel => secureMode
      ? (secureReady ? 'SECURE CONNECTION' : 'PAIR IN SETTINGS')
      : 'PRIVATE DEMO · NOT FOR ROAD USE';

  WsConnectionStatus _wsStatus = WsConnectionStatus.disconnected;
  WsConnectionStatus get wsStatus => _wsStatus;

  int? _wsLatencyMs;
  int? get wsLatencyMs => _wsLatencyMs;

  EmergencyType? _assignedType;
  EmergencyType? get assignedEmergencyType => _assignedType;
  EmergencyType _emergencyType = EmergencyType.ambulance;
  EmergencyType get emergencyType => _emergencyType;
  LatLng? _missionDestination;
  LatLng? get missionDestination => _missionDestination;

  bool _realGpsEnabled = false;
  bool get realGpsEnabled => _realGpsEnabled;

  bool _simEnabled = false;
  bool get simEnabled => _simEnabled;

  bool _simPaused = false;
  bool get simPaused => _simPaused;

  bool _busy = false;
  bool get busy => _busy;

  String? _errorMessage;
  String? get errorMessage => _errorMessage;

  CorridorState _corridor = CorridorState.initial();
  CorridorState get corridor => _corridor;

  // Extended operational state
  DateTime? _missionStartedAt;
  DateTime? get missionStartedAt => _missionStartedAt;
  Duration get missionElapsed => _missionStartedAt == null
      ? Duration.zero
      : DateTime.now().difference(_missionStartedAt!);

  bool _missionEndedRecently = false;
  bool get missionEndedRecently => _missionEndedRecently;

  DateTime? _lastCorridorUpdateAt;
  DateTime? get lastCorridorUpdateAt => _lastCorridorUpdateAt;

  double? _gpsAccuracyM;
  double? get gpsAccuracyM => _gpsAccuracyM;

  GpsStatusSnapshot _gpsStatus = const GpsStatusSnapshot(
    serviceEnabled: false,
    permissionLabel: 'CHECKING',
    available: false,
  );
  GpsStatusSnapshot get gpsStatus => _gpsStatus;

  final List<double> _calcTimeHistory = [];
  List<double> get calcTimeHistory => List.unmodifiable(_calcTimeHistory);

  int _nearbyDelta = 0;
  int get nearbyDelta => _nearbyDelta;

  int _resolvedObstructions = 0;
  int get resolvedObstructions => _resolvedObstructions;

  final Set<String> _acknowledgedVehicleIds = {};
  int get acknowledgedCount => _acknowledgedVehicleIds.length;
  int get pendingAckCount {
    final instructed = _corridor.instructedCount ?? 0;
    final acked = _acknowledgedVehicleIds.length;
    return instructed > acked ? instructed - acked : 0;
  }

  String? _selectedVehicleId;
  String? get selectedVehicleId => _selectedVehicleId;
  TrackedVehicle? get selectedVehicle {
    if (_selectedVehicleId == null) return null;
    for (final v in _corridor.vehicles) {
      if (v.vehicleId == _selectedVehicleId) return v;
    }
    return null;
  }

  MapLayerStyle _mapLayer = MapLayerStyle.standardOsm;
  MapLayerStyle get mapLayer => _mapLayer;

  bool _deckExpanded = false;
  bool get deckExpanded => _deckExpanded;

  MissionPhase get missionPhase {
    if (_corridor.active) {
      if (_simPaused || _localPause || _serverPaused)
        return MissionPhase.paused;
      return corridorFresh ? MissionPhase.active : MissionPhase.stale;
    }
    if (secureMode && !_missionKnown) return MissionPhase.checking;
    if (_missionEndedRecently) return MissionPhase.ended;
    return switch (_wsStatus) {
      WsConnectionStatus.connected => MissionPhase.ready,
      WsConnectionStatus.connecting => MissionPhase.connecting,
      WsConnectionStatus.disconnected => MissionPhase.offline,
    };
  }

  Future<void> initialize() async {
    final prefs = await SharedPreferences.getInstance();
    _backendHost =
        normalizeHost(prefs.getString(_prefHostKey) ?? defaultHost) ??
        defaultHost;
    final id = prefs.getString('elms_emergency_vehicle_id');
    if (id != null && ServerEndpoint.validId(id))
      _corridor = _corridor.copyWith(emergencyId: id);
    final layerName = prefs.getString(_prefMapLayerKey);
    if (layerName != null) {
      for (final l in MapLayerStyle.values) {
        if (l.name == layerName) {
          _mapLayer = l;
          break;
        }
      }
    }

    _wsStatusSub = _ws.statusStream.listen((status) {
      _wsStatus = status;
      if (_ws.failure != null) {
        _errorMessage = _ws.failure;
        _paired = false;
        _api.setCredential(null, null);
        _ws.setCredential(null, null);
      }
      if (status != WsConnectionStatus.connected && _corridor.active) {
        _clearLiveCorridor();
      }
      if (status == WsConnectionStatus.connected && secureMode) {
        unawaited(refreshMissionState());
      }
      notifyListeners();
    });
    _wsLatencySub = _ws.latencyStream.listen((ms) {
      _wsLatencyMs = ms;
      notifyListeners();
    });
    _wsEventsSub = _ws.events.listen(_handleWsEvent);

    if (!secureMode || _paired)
      _ws.connect(_backendHost, vehicleId: _corridor.emergencyId);
    await refreshGpsStatus();
    notifyListeners();
  }

  Future<void> refreshGpsStatus() async {
    _gpsStatus = await _location.checkStatus();
    notifyListeners();
  }

  Future<void> setMapLayer(MapLayerStyle style) async {
    _mapLayer = style;
    notifyListeners();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_prefMapLayerKey, style.name);
  }

  void cycleMapLayer() {
    final values = MapLayerStyle.values;
    final next = values[(_mapLayer.index + 1) % values.length];
    setMapLayer(next);
  }

  void toggleDeckExpanded() {
    _deckExpanded = !_deckExpanded;
    notifyListeners();
  }

  void selectVehicle(String? vehicleId) {
    _selectedVehicleId = _selectedVehicleId == vehicleId ? null : vehicleId;
    notifyListeners();
  }

  Future<void> updateBackendHost(
    String rawHost, {
    String? token,
    String? vehicleId,
  }) async {
    if (_busy || _syncing)
      throw StateError('Finish the current operation before changing pairing.');
    final normalized = normalizeHost(rawHost);
    if (normalized == null) {
      throw ArgumentError(
        'Use HTTPS for secure pairing or a private IP for indoor demo.',
      );
    }
    final secure = ServerEndpoint.isSecure(normalized);
    final id = (vehicleId ?? _corridor.emergencyId).trim().toUpperCase();
    if (!ServerEndpoint.validId(id))
      throw ArgumentError('Enter a valid vehicle ID.');
    final sameIdentity =
        _backendHost == normalized && _corridor.emergencyId == id;
    if ((_corridor.active || _pausePending) && !sameIdentity)
      throw StateError('Stop the current mission before changing identity.');
    if (sameIdentity && !secure) {
      _errorMessage = null;
      if (_wsStatus != WsConnectionStatus.connected) {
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
    // A category is provisioned by the server, not self-declared by the unit.
    EmergencyType? assigned;
    if (secure) {
      // This temporary client use cannot transmit a token to any other host.
      // If profile verification fails, clear local pairing rather than retain
      // a mismatched credential or label.
      _api.setCredential(normalized, token);
      try {
        assigned = await _api.fetchAssignedEmergencyType(normalized, id);
      } catch (_) {
        _api.setCredential(null, null);
        _ws.disconnect();
        _ws.setCredential(null, null);
        _paired = false;
        _assignedType = null;
        notifyListeners();
        rethrow;
      }
    }
    _ws.disconnect();
    _wsStatus = WsConnectionStatus.disconnected;
    _api.setCredential(null, null);
    _ws.setCredential(null, null);
    _paired = false;
    _errorMessage = null;
    await _location.stopTracking();
    _realGpsEnabled = false;
    _lastGpsObserved = null;
    _lastDeviceFix = null;
    _missionKnown = false;
    _clearLiveCorridor();
    if (!sameIdentity) {
      _corridor = CorridorState.initial().copyWith(emergencyId: id);
      _lastServerMutation = null;
      _lastCorridorUpdateAt = null;
      _missionDestination = null;
      _serverPaused = false;
      _localPause = false;
      _pauseGeneration = null;
    }
    _backendHost = normalized;
    _assignedType = assigned;
    if (assigned != null) _emergencyType = assigned;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_prefHostKey, normalized);
    await prefs.setString('elms_emergency_vehicle_id', id);
    if (secure) {
      _api.setCredential(normalized, token);
      _ws.setCredential(normalized, token);
      _paired = true;
    }
    _ws.connect(_backendHost, vehicleId: id);
    notifyListeners();
  }

  static String? normalizeHost(String input) => ServerEndpoint.normalize(input);

  Future<HealthCheckResult> testBackendConnection(String candidateHost) async {
    final normalized = normalizeHost(candidateHost);
    if (normalized == null) {
      return const HealthCheckResult(
        reachable: false,
        dbConnected: false,
        latencyMs: 0,
        message: 'Invalid host format. Expected host:port',
      );
    }
    return _api.testHealth(normalized);
  }

  void setEmergencyType(EmergencyType type) {
    if (secureMode) return;
    _emergencyType = type;
    notifyListeners();
  }

  void clearError() {
    _errorMessage = null;
    notifyListeners();
  }

  Future<void> startMissionWithType(
    EmergencyType type, {
    LatLng? destination,
  }) async {
    if (secureMode && _assignedType == null) {
      _errorMessage = "Pair your assigned emergency vehicle first.";
      notifyListeners();
      return;
    }
    _emergencyType = _assignedType ?? type;
    await startMission(destination: destination);
  }

  Future<void> startMission({LatLng? destination}) async {
    if (_busy || _corridor.active) return;
    if (secureMode &&
        (!secureReady || !_realGpsEnabled || !_missionKnown || _syncing)) {
      _errorMessage =
          'Pair, check mission status and enable live GPS before starting.';
      notifyListeners();
      return;
    }
    _busy = true;
    _errorMessage = null;
    _missionEndedRecently = false;
    notifyListeners();

    try {
      var lat = _corridor.emergencyLocation.latitude;
      var lon = _corridor.emergencyLocation.longitude;
      var heading = _corridor.heading;
      var speed = _corridor.speedKmh;

      DateTime? observedAt;
      if (_realGpsEnabled) {
        final cached = _lastDeviceFix;
        final age = cached == null
            ? null
            : DateTime.now().toUtc().difference(cached.observedAt.toUtc());
        final DeviceLocationResult? pos;
        try {
          pos =
              age != null &&
                  age >= const Duration(seconds: -5) &&
                  age <= const Duration(seconds: 10)
              ? cached
              : await _location.getCurrentPosition();
        } on TimeoutException {
          throw StateError(
            'GPS fix timed out. Enable location, move to a clear area while parked and retry.',
          );
        }
        if (pos == null) throw StateError('Waiting for a fresh GPS fix.');
        {
          lat = pos.latitude;
          lon = pos.longitude;
          heading = pos.heading;
          speed = pos.speedKmh;
          _gpsAccuracyM = pos.accuracyM;
          observedAt = pos.observedAt;
          _lastDevicePosition = LatLng(pos.latitude, pos.longitude);
          _lastDeviceFix = pos;
        }
      }

      if ((secureMode || _realGpsEnabled) &&
          (observedAt == null ||
              DateTime.now().toUtc().difference(observedAt.toUtc()) >
                  const Duration(seconds: 10) ||
              DateTime.now().toUtc().difference(observedAt.toUtc()) <
                  const Duration(seconds: -5))) {
        throw StateError('Waiting for a fresh GPS fix.');
      }
      _calcTimeHistory.clear();
      _acknowledgedVehicleIds.clear();
      _resolvedObstructions = 0;

      final resp = await _api.startEmergency(
        host: _backendHost,
        emergencyId: _corridor.emergencyId,
        emergencyType: _emergencyType,
        latitude: lat,
        longitude: lon,
        heading: heading,
        speedKmh: speed,
        observedAt: observedAt,
        destination: destination,
      );
      if (resp['status'] != 'ACTIVE')
        throw StateError('Server did not confirm active mission.');
      _missionKnown = true;
      _missionDestination = destination;
      _lastGpsObserved = observedAt;
      _startMissionClock();
      _applyLiveResponse(resp, active: true);
      if (secureMode && !_realGpsEnabled) await _requestMissionPause();
    } catch (e) {
      _errorMessage = 'Start not confirmed. ${operationError(e, _backendHost)}';
      if (secureMode) {
        _missionKnown = false;
        await refreshMissionState();
      }
    } finally {
      _busy = false;
      notifyListeners();
    }
  }

  Future<void> stopMission() async {
    if (_busy) return;
    _busy = true;
    _errorMessage = null;
    notifyListeners();

    try {
      if (_simEnabled) {
        await _api.stopSimulation(host: _backendHost);
        _simEnabled = false;
        _simPaused = false;
      }
      final result = await _api.stopEmergency(
        host: _backendHost,
        emergencyId: _corridor.emergencyId,
      );
      if (result['status'] != 'STOPPED')
        throw StateError('Server did not confirm mission stop.');
      if (_acceptMutation(result['stopped_at'])) _handleMissionStoppedState();
    } catch (e) {
      _errorMessage = 'Stop not confirmed. ${operationError(e, _backendHost)}';
      if (secureMode) {
        _missionKnown = false;
        _clearLiveCorridor();
      }
    } finally {
      _busy = false;
      notifyListeners();
    }
  }

  Future<void> toggleRealGps(bool enabled) async {
    _errorMessage = null;
    if (enabled) {
      if (_pausePending) {
        _errorMessage =
            'Confirm the pause with the server before resuming GPS.';
        notifyListeners();
        return;
      }
      if (_simEnabled) await toggleSimulation(false);
      _realGpsEnabled = true;
      _resumeRequested = _serverPaused;
      _localPause = false;
      _lastGpsObserved = null;
      _lastDeviceFix = null;
      notifyListeners();
      await _location.startTracking(
        onPosition: (pos) async {
          if (!_realGpsEnabled ||
              (_lastGpsObserved != null &&
                  !pos.observedAt.isAfter(_lastGpsObserved!)))
            return;
          _lastGpsObserved = pos.observedAt;
          _lastDevicePosition = LatLng(pos.latitude, pos.longitude);
          _lastDeviceFix = pos;
          _gpsAccuracyM = pos.accuracyM;
          // The device fix is not a server-confirmed corridor.
          if (!_corridor.active) {
            _corridor = _corridor.copyWith(
              emergencyLocation: LatLng(pos.latitude, pos.longitude),
              heading: pos.heading,
              speedKmh: pos.speedKmh,
            );
          }
          notifyListeners();
          if (_corridor.active &&
              !_simEnabled &&
              !_pausePending &&
              !_resuming &&
              !_locationSyncInFlight) {
            final generation = _serverPaused ? _pauseGeneration : null;
            if (_serverPaused && (generation == null || !_resumeRequested))
              return;
            if (generation != null) _resuming = true;
            _locationSyncInFlight = true;
            try {
              final response = await _api.updateEmergencyLocation(
                host: _backendHost,
                emergencyId: _corridor.emergencyId,
                emergencyType: _emergencyType,
                latitude: pos.latitude,
                longitude: pos.longitude,
                heading: pos.heading,
                speedKmh: pos.speedKmh,
                observedAt: pos.observedAt,
                resumeGeneration: generation,
              );
              if (_realGpsEnabled && !_localPause && _corridor.active) {
                _applyLiveResponse(response, active: true);
                notifyListeners();
              }
            } catch (e) {
              if (_realGpsEnabled) {
                _errorMessage =
                    'GPS update not confirmed. ${operationError(e, _backendHost)}';
                _clearLiveCorridor();
                notifyListeners();
              }
            } finally {
              _locationSyncInFlight = false;
              _resuming = false;
            }
          }
        },
        onError: (msg) async {
          _realGpsEnabled = false;
          _resumeRequested = false;
          unawaited(_location.stopTracking());
          _errorMessage = msg;
          if (_corridor.active && !_simEnabled) await _requestMissionPause();
          await refreshGpsStatus();
          notifyListeners();
        },
      );
    } else {
      _realGpsEnabled = false;
      _resumeRequested = false;
      _lastGpsObserved = null;
      _lastDeviceFix = null;
      if (_corridor.active && !_simEnabled) {
        _localPause = true;
        _clearLiveCorridor();
      }
      notifyListeners();
      await _location.stopTracking();
      if (_corridor.active && !_simEnabled) await _requestMissionPause();
      await refreshGpsStatus();
    }
  }

  Future<void> _requestMissionPause() async {
    _localPause = true;
    _resumeRequested = false;
    _clearLiveCorridor();
    _pausePending = true;
    notifyListeners();
    try {
      final result = await _api.pauseEmergency(
        host: _backendHost,
        emergencyId: _corridor.emergencyId,
      );
      if (result['telemetry_status'] != 'PAUSED')
        throw StateError('Pause not confirmed.');
      if (!_acceptMutation(result['mission_updated_at'])) {
        _pausePending = false;
        notifyListeners();
        return;
      }
      _serverPaused = true;
      _pauseGeneration = result['pause_generation'] as String?;
      _pausePending = false;
      _missionKnown = true;
    } catch (_) {
      _errorMessage = 'GPS stopped locally. Server pause unconfirmed; retry after connection restores.';
    }
    notifyListeners();
  }

  Future<void> refreshMissionState() async {
    if (_syncing || (secureMode && !_paired)) return;
    _syncing = true;
    notifyListeners();
    try {
      final snapshot = await _api.fetchMission(
        host: _backendHost,
        emergencyId: _corridor.emergencyId,
      );
      _missionKnown = true;
      if (_acceptMutation(snapshot['mission_updated_at'])) {
        final active = snapshot['status'] == 'ACTIVE';
        if (!active) {
          _handleMissionStoppedState();
        } else {
          _corridor = _corridor.copyWith(active: true);
          final started = _parseUtc(snapshot['mission_started_at']);
          if (started != null) _missionStartedAt = started;
          _startMissionClock();
          final dest = snapshot['destination'] as Map<String, dynamic>?;
          final destCoords = dest?['coordinates'] as List<dynamic>?;
          _missionDestination = destCoords != null && destCoords.length == 2
              ? LatLng(
                  (destCoords[1] as num).toDouble(),
                  (destCoords[0] as num).toDouble(),
                )
              : null;
          final location = snapshot['location'] as Map<String, dynamic>?;
          final coordinates = location?['coordinates'] as List<dynamic>?;
          final geometry = {
            'smoothed_location': coordinates != null && coordinates.length == 2
                ? {'latitude': coordinates[1], 'longitude': coordinates[0]}
                : null,
            'effective_heading': snapshot['heading'],
            'speed_kmh': snapshot['speed_kmh'],
            'waypoints': snapshot['predicted_path'] ?? [],
            'corridor_polygon': snapshot['corridor_polygon'],
          };
          if (coordinates != null && coordinates.length == 2) {
            _corridor = _corridor.copyWith(
              emergencyLocation: LatLng(
                (coordinates[1] as num).toDouble(),
                (coordinates[0] as num).toDouble(),
              ),
            );
          }
          _applyLiveResponse(
            {...snapshot, 'corridor': geometry},
            active: true,
            acceptStamp: false,
            resetVehicles: true,
          );
        }
      }
      if (_pausePending && _corridor.active) await _requestMissionPause();
    } on HttpExceptionWithCode catch (e) {
      if (e.statusCode == 404) {
        _missionKnown = true;
        _handleMissionStoppedState(markEnded: false);
      } else {
        _missionKnown = false;
        _clearLiveCorridor();
        _errorMessage = 'Mission status unavailable. Retry before starting.';
      }
    } catch (_) {
      _missionKnown = false;
      _clearLiveCorridor();
      _errorMessage = 'Mission status unavailable. Retry before starting.';
    } finally {
      _syncing = false;
      notifyListeners();
    }
  }

  static DateTime? _parseUtc(Object? value) {
    if (value is! String) return null;
    final result = DateTime.tryParse(value);
    return result != null && result.isUtc ? result : null;
  }

  bool _acceptMutation(Object? value) {
    final stamp = _parseUtc(value);
    if (stamp == null) return !secureMode;
    if (_lastServerMutation != null && stamp.isBefore(_lastServerMutation!))
      return false;
    _lastServerMutation = stamp;
    return true;
  }

  void _clearLiveCorridor() {
    _corridorExpiryTimer?.cancel();
    _corridorDeadline = null;
    _selectedVehicleId = null;
    _nearbyDelta = 0;
    _acknowledgedVehicleIds.clear();
    _corridor = _corridor.copyWith(
      waypoints: const [],
      polygonPoints: const [],
      vehicles: const [],
      clearMetrics: true,
    );
  }

  void _applyLiveResponse(
    Map<String, dynamic> response, {
    required bool active,
    bool acceptStamp = true,
    bool resetVehicles = false,
  }) {
    if (acceptStamp && !_acceptMutation(response['mission_updated_at'])) return;
    _corridor = _corridor.copyWith(active: active);
    final kind =
        response['emergency_type'] ??
        (response['corridor'] as Map<String, dynamic>?)?['emergency_type'];
    if (kind is String) {
      for (final type in EmergencyType.values) {
        if (type.apiValue == kind && (!secureMode || type == _assignedType))
          _emergencyType = type;
      }
    }
    _missionKnown = true;
    _serverPaused = response['telemetry_status'] == 'PAUSED';
    if (_serverPaused && !_resumeRequested) {
      _realGpsEnabled = false;
      _localPause = true;
      unawaited(_location.stopTracking());
    }
    if (!_serverPaused) _resumeRequested = false;
    _lastCorridorUpdateAt =
        _parseUtc(response['location_observed_at']) ?? _lastCorridorUpdateAt;
    _pauseGeneration = response['pause_generation'] as String?;
    if (_serverPaused) _pausePending = false;
    final deadline = _parseUtc(response['corridor_valid_until']);
    final now = DateTime.now().toUtc();
    if (!active ||
        response['telemetry_status'] != 'FRESH' ||
        response['corridor'] is! Map<String, dynamic> ||
        _localPause ||
        _serverPaused ||
        deadline == null ||
        !deadline.isAfter(now) ||
        deadline.difference(now) > const Duration(seconds: 30) ||
        (secureMode && _wsStatus != WsConnectionStatus.connected)) {
      _clearLiveCorridor();
      return;
    }
    _corridorExpiryTimer?.cancel();
    _corridorDeadline = deadline;
    _lastCorridorUpdateAt = _parseUtc(response['location_observed_at']);
    _corridorExpiryTimer = Timer(deadline.difference(now), () {
      if (_corridorDeadline == deadline) {
        _clearLiveCorridor();
        notifyListeners();
      }
    });
    final summary = response['summary'] as Map<String, dynamic>? ?? {};
    final vehicles = response['vehicles'] ?? response['evaluations'];
    _applyCorridorResponse(
      response['corridor'] as Map<String, dynamic>?,
      active: active,
      vehicles: vehicles is List
          ? vehicles
                .whereType<Map<String, dynamic>>()
                .map(TrackedVehicle.fromJson)
                .toList()
          : resetVehicles
          ? const []
          : null,
      nearbyCount: (summary['nearby_count'] as num?)?.toInt(),
      obstructingCount: (summary['obstructing_count'] as num?)?.toInt(),
      instructedCount: (summary['instructed_count'] as num?)?.toInt(),
      calcTimeMs: (summary['calc_time_ms'] as num?)?.toDouble(),
      alertReductionPct: (summary['alert_reduction_pct'] as num?)?.toDouble(),
    );
  }

  Future<void> toggleSimulation(bool enabled) async {
    if (secureMode) {
      _errorMessage = 'Simulation is only available in private demo mode.';
      notifyListeners();
      return;
    }
    if (_busy) return;
    _busy = true;
    _errorMessage = null;
    _missionEndedRecently = false;
    notifyListeners();

    try {
      if (enabled) {
        if (_realGpsEnabled) {
          await _location.stopTracking();
          _realGpsEnabled = false;
        }
        try {
          await _api.stopSimulation(host: _backendHost);
        } catch (_) {}

        _calcTimeHistory.clear();
        _acknowledgedVehicleIds.clear();
        _resolvedObstructions = 0;

        final resp = await _api.startSimulation(
          host: _backendHost,
          emergencyId: _corridor.emergencyId,
          emergencyType: _emergencyType,
          originLat: _corridor.emergencyLocation.latitude,
          originLon: _corridor.emergencyLocation.longitude,
        );
        _simEnabled = true;
        _simPaused = false;
        _startMissionClock();
        _applyLiveResponse(resp, active: true);
        final initialEvals = resp['initial_evaluation'] as List<dynamic>? ?? [];
        if (corridorFresh && initialEvals.isNotEmpty) {
          final vehicles = initialEvals
              .map((e) => TrackedVehicle.fromJson(e as Map<String, dynamic>))
              .toList();
          _corridor = _corridor.copyWith(vehicles: vehicles);
        }
      } else {
        await _api.stopSimulation(host: _backendHost);
        _simEnabled = false;
        _simPaused = false;
        _handleMissionStoppedState();
      }
    } catch (e) {
      _simEnabled = false;
      _errorMessage =
          'Simulation not confirmed. ${operationError(e, _backendHost)}';
    } finally {
      _busy = false;
      notifyListeners();
    }
  }

  void _startMissionClock() {
    _missionStartedAt ??= DateTime.now();
    _missionClockTimer?.cancel();
    _missionClockTimer = Timer.periodic(const Duration(seconds: 1), (_) {
      if (_corridor.active) notifyListeners();
    });
  }

  void _handleMissionStoppedState({bool markEnded = true}) {
    _missionDestination = null;
    _clearLiveCorridor();
    _missionKnown = true;
    _localPause = false;
    _pausePending = false;
    _serverPaused = false;
    _resumeRequested = false;
    _pauseGeneration = null;
    _missionClockTimer?.cancel();
    _missionClockTimer = null;
    _missionStartedAt = null;
    _missionEndedRecently = markEnded;
    _selectedVehicleId = null;
    _acknowledgedVehicleIds.clear();
    _corridor = _corridor.copyWith(
      active: false,
      waypoints: const [],
      polygonPoints: const [],
      vehicles: const [],
      clearMetrics: true,
    );
  }

  void _handleWsEvent(Map<String, dynamic> msg) {
    final event = msg['event'] as String? ?? '';
    final payload = msg['payload'] as Map<String, dynamic>? ?? {};
    if (msg['emergency_id'] != _corridor.emergencyId) return;

    if (event == 'CORRIDOR_UPDATE') {
      if (!_acceptMutation(payload['mission_updated_at'])) return;
      final active = payload['status'] == 'ACTIVE';
      if (active) {
        _missionEndedRecently = false;
        _startMissionClock();
      }
      final oldNearby = _corridor.nearbyCount;
      final oldObstructing = _corridor.obstructingCount;
      _applyLiveResponse(payload, active: active, acceptStamp: false);
      if (corridorFresh) {
        final nowNearby = _corridor.nearbyCount;
        final nowObstructing = _corridor.obstructingCount;
        _nearbyDelta = oldNearby != null && nowNearby != null
            ? nowNearby - oldNearby
            : 0;
        if (oldObstructing != null &&
            nowObstructing != null &&
            oldObstructing > nowObstructing) {
          _resolvedObstructions += oldObstructing - nowObstructing;
        }
        if (_corridor.calcTimeMs != null) {
          _calcTimeHistory.add(_corridor.calcTimeMs!);
          if (_calcTimeHistory.length > 24) _calcTimeHistory.removeAt(0);
        }
      }
      notifyListeners();
    } else if (event == 'MISSION_PAUSED') {
      if (!_acceptMutation(payload['mission_updated_at'])) return;
      if (_serverPaused &&
          _resumeRequested &&
          payload['pause_generation'] == _pauseGeneration)
        return;
      _corridor = _corridor.copyWith(active: true);
      _serverPaused = true;
      _pausePending = false;
      _resumeRequested = false;
      _realGpsEnabled = false;
      _localPause = true;
      unawaited(_location.stopTracking());
      _pauseGeneration = payload['pause_generation'] as String?;
      _clearLiveCorridor();
      notifyListeners();
    } else if (event == 'ALERT_ACKNOWLEDGED') {
      final vid = msg['vehicle_id'] as String?;
      if (vid != null && vid.isNotEmpty) {
        _acknowledgedVehicleIds.add(vid);
        notifyListeners();
      }
    } else if (event == 'MISSION_STOPPED' || event == 'SIMULATION_STOPPED') {
      if (!_acceptMutation(payload['stopped_at'] ?? msg['timestamp'])) return;
      if (event == 'SIMULATION_STOPPED') {
        _simEnabled = false;
        _simPaused = false;
      }
      _handleMissionStoppedState();
      notifyListeners();
    } else if (event == 'SIMULATION_STARTED') {
      _simEnabled = true;
      _simPaused = false;
      _missionEndedRecently = false;
      _startMissionClock();
      notifyListeners();
    }
  }

  void _applyCorridorResponse(
    Map<String, dynamic>? corridorJson, {
    required bool active,
    List<TrackedVehicle>? vehicles,
    int? nearbyCount,
    int? obstructingCount,
    int? instructedCount,
    double? calcTimeMs,
    double? alertReductionPct,
  }) {
    if (corridorJson == null) return;
    final smoothed = corridorJson['smoothed_location'] as Map<String, dynamic>?;
    final lat =
        (smoothed?['latitude'] as num?)?.toDouble() ??
        _corridor.emergencyLocation.latitude;
    final lon =
        (smoothed?['longitude'] as num?)?.toDouble() ??
        _corridor.emergencyLocation.longitude;
    final heading =
        (corridorJson['effective_heading'] as num?)?.toDouble() ??
        _corridor.heading;
    final speedKmh =
        (corridorJson['speed_kmh'] as num?)?.toDouble() ?? _corridor.speedKmh;

    final rawWps = corridorJson['waypoints'] as List<dynamic>? ?? [];
    final waypoints = rawWps
        .map((e) => WaypointModel.fromJson(e as Map<String, dynamic>))
        .toList();
    final poly = CorridorState.parsePolygon(
      corridorJson['corridor_polygon'] as Map<String, dynamic>?,
    );

    _corridor = _corridor.copyWith(
      active: active,
      emergencyLocation: LatLng(lat, lon),
      heading: heading,
      speedKmh: speedKmh,
      waypoints: waypoints,
      polygonPoints: poly,
      vehicles: vehicles ?? _corridor.vehicles,
      nearbyCount: nearbyCount,
      obstructingCount: obstructingCount,
      instructedCount: instructedCount,
      calcTimeMs: calcTimeMs,
      alertReductionPct: alertReductionPct,
    );
  }

  @override
  void dispose() {
    _missionClockTimer?.cancel();
    _corridorExpiryTimer?.cancel();
    _wsEventsSub?.cancel();
    _wsStatusSub?.cancel();
    _wsLatencySub?.cancel();
    _location.stopTracking();
    _api.setCredential(null, null);
    _ws.dispose();
    super.dispose();
  }
}
