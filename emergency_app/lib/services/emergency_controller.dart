import 'dart:async';

import 'server_endpoint.dart';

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

  String _backendHost = defaultHost;
  String get backendHost => _backendHost;
  bool get secureMode => ServerEndpoint.isSecure(_backendHost);
  bool _paired = false;
  bool get paired => _paired;
  bool get secureReady =>
      !secureMode || (_paired && _wsStatus == WsConnectionStatus.connected);
  String get modeLabel => secureMode
      ? (secureReady ? 'SECURE CONNECTION' : 'PAIR IN SETTINGS')
      : 'PRIVATE DEMO · NOT FOR ROAD USE';

  WsConnectionStatus _wsStatus = WsConnectionStatus.disconnected;
  WsConnectionStatus get wsStatus => _wsStatus;

  int? _wsLatencyMs;
  int? get wsLatencyMs => _wsLatencyMs;

  EmergencyType _emergencyType = EmergencyType.ambulance;
  EmergencyType get emergencyType => _emergencyType;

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

  bool _deckExpanded = true;
  bool get deckExpanded => _deckExpanded;

  MissionPhase get missionPhase {
    if (_corridor.active) {
      return _simPaused ? MissionPhase.paused : MissionPhase.active;
    }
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
    if (_busy || _corridor.active)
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
    _wsStatus = WsConnectionStatus.disconnected;
    _api.setCredential(null, null);
    _ws.setCredential(null, null);
    _paired = false;
    _errorMessage = null;
    await _location.stopTracking();
    _realGpsEnabled = false;
    _corridor = CorridorState.initial().copyWith(emergencyId: id);
    _backendHost = normalized;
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
    _emergencyType = type;
    notifyListeners();
  }

  void clearError() {
    _errorMessage = null;
    notifyListeners();
  }

  Future<void> startMissionWithType(EmergencyType type) async {
    _emergencyType = type;
    await startMission();
  }

  Future<void> startMission() async {
    if (_busy || _corridor.active) return;
    if (secureMode && (!secureReady || !_realGpsEnabled)) {
      _errorMessage = 'Pair in Settings and enable live GPS before starting.';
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
        final pos = await _location.getCurrentPosition();
        if (pos != null) {
          lat = pos.latitude;
          lon = pos.longitude;
          heading = pos.heading;
          speed = pos.speedKmh;
          _gpsAccuracyM = pos.accuracyM;
          observedAt = pos.observedAt;
        }
      }

      if (secureMode &&
          (observedAt == null ||
              DateTime.now().toUtc().difference(observedAt.toUtc()).inSeconds >
                  10)) {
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
      );
      _startMissionClock();
      _applyCorridorResponse(
        resp['corridor'] as Map<String, dynamic>?,
        active: true,
      );
    } catch (e) {
      _errorMessage = 'Failed to start mission: $e';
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
      await _api.stopEmergency(
        host: _backendHost,
        emergencyId: _corridor.emergencyId,
      );
      _handleMissionStoppedState();
    } catch (e) {
      _errorMessage = 'Failed to stop mission: $e';
    } finally {
      _busy = false;
      notifyListeners();
    }
  }

  Future<void> toggleRealGps(bool enabled) async {
    _errorMessage = null;
    if (enabled) {
      if (_simEnabled) {
        await toggleSimulation(false);
      }
      _realGpsEnabled = true;
      notifyListeners();
      await _location.startTracking(
        onPosition: (pos) async {
          _gpsAccuracyM = pos.accuracyM;
          _lastCorridorUpdateAt = DateTime.now();
          _corridor = _corridor.copyWith(
            emergencyLocation: LatLng(pos.latitude, pos.longitude),
            heading: pos.heading,
            speedKmh: pos.speedKmh,
          );
          await refreshGpsStatus();
          notifyListeners();
          if (_corridor.active && !_simEnabled) {
            try {
              await _api.updateEmergencyLocation(
                host: _backendHost,
                emergencyId: _corridor.emergencyId,
                emergencyType: _emergencyType,
                latitude: pos.latitude,
                longitude: pos.longitude,
                heading: pos.heading,
                speedKmh: pos.speedKmh,
                observedAt: pos.observedAt,
              );
            } catch (e) {
              _errorMessage = 'GPS update sync failed: $e';
              notifyListeners();
            }
          }
        },
        onError: (msg) async {
          _realGpsEnabled = false;
          _errorMessage = msg;
          await refreshGpsStatus();
          notifyListeners();
        },
      );
    } else {
      await _location.stopTracking();
      _realGpsEnabled = false;
      await refreshGpsStatus();
      notifyListeners();
    }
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
        _applyCorridorResponse(
          resp['corridor'] as Map<String, dynamic>?,
          active: true,
        );
        final initialEvals = resp['initial_evaluation'] as List<dynamic>? ?? [];
        if (initialEvals.isNotEmpty) {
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
      _errorMessage = 'Simulation control failed: $e';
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

  void _handleMissionStoppedState() {
    _missionClockTimer?.cancel();
    _missionClockTimer = null;
    _missionStartedAt = null;
    _missionEndedRecently = true;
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
    if (secureMode && msg['emergency_id'] != _corridor.emergencyId) return;

    if (event == 'CORRIDOR_UPDATE') {
      final corridorJson = payload['corridor'] as Map<String, dynamic>?;
      final vehiclesJson = payload['vehicles'] as List<dynamic>? ?? [];
      final summary = payload['summary'] as Map<String, dynamic>? ?? {};

      final vehicles = vehiclesJson
          .map((e) => TrackedVehicle.fromJson(e as Map<String, dynamic>))
          .toList();

      final prevObstructing = _corridor.obstructingCount ?? 0;
      final newObstructing = (summary['obstructing_count'] as num?)?.toInt();
      if (newObstructing != null && prevObstructing > newObstructing) {
        _resolvedObstructions += (prevObstructing - newObstructing);
      }

      final prevNearby = _corridor.nearbyCount;
      final newNearby = (summary['nearby_count'] as num?)?.toInt();
      if (prevNearby != null && newNearby != null) {
        _nearbyDelta = newNearby - prevNearby;
      } else {
        _nearbyDelta = 0;
      }

      final calcMs = (summary['calc_time_ms'] as num?)?.toDouble();
      if (calcMs != null) {
        _calcTimeHistory.add(calcMs);
        if (_calcTimeHistory.length > 24) {
          _calcTimeHistory.removeAt(0);
        }
      }

      final active = (payload['status'] as String?) == 'ACTIVE';
      if (active) {
        _missionEndedRecently = false;
        _startMissionClock();
      }
      _lastCorridorUpdateAt = DateTime.now();

      _applyCorridorResponse(
        corridorJson,
        active: active,
        vehicles: vehicles,
        nearbyCount: newNearby,
        obstructingCount: newObstructing,
        instructedCount: (summary['instructed_count'] as num?)?.toInt(),
        calcTimeMs: calcMs,
        alertReductionPct: (summary['alert_reduction_pct'] as num?)?.toDouble(),
      );
      notifyListeners();
    } else if (event == 'ALERT_ACKNOWLEDGED') {
      final vid = msg['vehicle_id'] as String?;
      if (vid != null && vid.isNotEmpty) {
        _acknowledgedVehicleIds.add(vid);
        notifyListeners();
      }
    } else if (event == 'MISSION_STOPPED' || event == 'SIMULATION_STOPPED') {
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
    _wsEventsSub?.cancel();
    _wsStatusSub?.cancel();
    _wsLatencySub?.cancel();
    _location.stopTracking();
    _api.setCredential(null, null);
    _ws.dispose();
    super.dispose();
  }
}
