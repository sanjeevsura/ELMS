import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:latlong2/latlong.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../models/elms_models.dart';
import 'api_client.dart';
import 'facility_repository.dart';
import 'location_service.dart';
import 'voice_assistant_service.dart';
import 'ws_service.dart';

class EmergencyController extends ChangeNotifier {
  EmergencyController({
    EmergencyApiClient? apiClient,
    EmergencyWsService? wsService,
    EmergencyLocationService? locationService,
    FacilityRepository? facilityRepository,
    CommandVoiceAssistant? voiceAssistant,
  })  : _api = apiClient ?? EmergencyApiClient(),
        _ws = wsService ?? EmergencyWsService(),
        _location = locationService ?? EmergencyLocationService(),
        _facilities = facilityRepository ?? FacilityRepository(),
        _voice = voiceAssistant ?? CommandVoiceAssistant();

  static const String _prefHostKey = 'elms_backend_host';
  static const String _prefMapLayerKey = 'elms_map_layer';
  static const String _prefLowLightKey = 'elms_low_light_theme';
  static const String _prefReducedMotionKey = 'elms_reduced_motion';
  static const String _prefVehicleIdKey = 'elms_emergency_vehicle_id';
  static const String defaultHost = '10.0.2.2:8000';
  static const String appVersion = 'v2.1.0';

  final EmergencyApiClient _api;
  final EmergencyWsService _ws;
  final EmergencyLocationService _location;
  final FacilityRepository _facilities;
  final CommandVoiceAssistant _voice;

  FacilityRepository get facilities => _facilities;
  CommandVoiceAssistant get voice => _voice;

  bool? _unitAuthorized;
  bool? get unitAuthorized => _unitAuthorized;
  String? _unitAgencyName;
  String? get unitAgencyName => _unitAgencyName;

  String? _destinationLabel;
  String? get destinationLabel => _destinationLabel;
  List<SavedDestination> _recentDestinations = const [];
  List<SavedDestination> get recentDestinations => _recentDestinations;
  List<SavedDestination> _savedDestinations = const [];
  List<SavedDestination> get savedDestinations => _savedDestinations;

  bool _routeDeviated = false;
  bool get routeDeviated => _routeDeviated;
  double? _lastDeviationM;
  double? get lastDeviationM => _lastDeviationM;
  bool _arrivedAtDestination = false;
  bool get arrivedAtDestination => _arrivedAtDestination;

  StreamSubscription<Map<String, dynamic>>? _wsEventsSub;
  StreamSubscription<WsConnectionStatus>? _wsStatusSub;
  StreamSubscription<int?>? _wsLatencySub;
  Timer? _missionClockTimer;

  String _backendHost = defaultHost;
  String get backendHost => _backendHost;

  bool _lowLightTheme = false;
  bool get lowLightTheme => _lowLightTheme;

  bool _reducedMotion = false;
  bool get reducedMotion => _reducedMotion;

  WsConnectionStatus _wsStatus = WsConnectionStatus.disconnected;
  WsConnectionStatus get wsStatus => _wsStatus;

  int? _wsLatencyMs;
  int? get wsLatencyMs => _wsLatencyMs;

  HealthCheckResult? _lastHealthCheck;
  HealthCheckResult? get lastHealthCheck => _lastHealthCheck;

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

  RoutePreviewModel? _routePreview;
  RoutePreviewModel? get routePreview => _routePreview;

  MissionReportModel? _lastCompletedReport;
  MissionReportModel? get lastCompletedReport => _lastCompletedReport;

  final List<TimelineEventEntry> _timeline = [];
  List<TimelineEventEntry> get timeline => List.unmodifiable(_timeline);

  DateTime? _missionStartedAt;
  DateTime? get missionStartedAt => _missionStartedAt;
  Duration get missionElapsed =>
      _missionStartedAt == null ? Duration.zero : DateTime.now().difference(_missionStartedAt!);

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

  bool get isDataStale {
    if (!_corridor.active || _lastCorridorUpdateAt == null) return false;
    return DateTime.now().difference(_lastCorridorUpdateAt!).inSeconds > 15;
  }

  Future<void> initialize() async {
    final prefs = await SharedPreferences.getInstance();
    _backendHost = prefs.getString(_prefHostKey) ?? defaultHost;
    _lowLightTheme = prefs.getBool(_prefLowLightKey) ?? false;
    _reducedMotion = prefs.getBool(_prefReducedMotionKey) ?? false;
    final savedVid = prefs.getString(_prefVehicleIdKey);
    if (savedVid != null && savedVid.isNotEmpty) {
      _corridor = _corridor.copyWith(emergencyId: savedVid);
    }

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
      notifyListeners();
    });
    _wsLatencySub = _ws.latencyStream.listen((ms) {
      _wsLatencyMs = ms;
      notifyListeners();
    });
    _wsEventsSub = _ws.events.listen(_handleWsEvent);

    await refreshReadiness();
    final token = await _api.createAuthSession(
      host: _backendHost,
      subjectId: _corridor.emergencyId,
    );
    _ws.connect(_backendHost, vehicleId: _corridor.emergencyId, authToken: token);
    _recentDestinations = await _facilities.loadRecents();
    _savedDestinations = await _facilities.loadSavedFavorites();
    await _lookupUnitAuthorization(_corridor.emergencyId);
    notifyListeners();
  }

  Future<void> _lookupUnitAuthorization(String vehicleId) async {
    final unit = await _api.lookupEmergencyUnit(host: _backendHost, vehicleId: vehicleId);
    if (unit != null) {
      _unitAuthorized = unit['authorized'] == true;
      _unitAgencyName = unit['agency_name'] as String?;
      final dtype = (unit['dispatch_type'] as String? ?? '').toUpperCase();
      for (final t in EmergencyType.values) {
        if (t.apiValue == dtype) {
          _emergencyType = t;
          break;
        }
      }
    } else {
      _unitAuthorized = null;
      _unitAgencyName = null;
    }
  }

  Future<void> refreshReadiness() async {
    await refreshGpsStatus();
    _lastHealthCheck = await _api.testHealth(_backendHost);
    notifyListeners();
  }

  Future<void> refreshGpsStatus() async {
    _gpsStatus = await _location.checkStatus();
    notifyListeners();
  }

  Future<void> setThemeLowLight(bool value) async {
    _lowLightTheme = value;
    notifyListeners();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_prefLowLightKey, value);
  }

  Future<void> setReducedMotion(bool value) async {
    _reducedMotion = value;
    notifyListeners();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_prefReducedMotionKey, value);
  }

  Future<void> setUnitVehicleId(String rawId) async {
    if (_corridor.active) return;
    final clean = rawId.trim().toUpperCase();
    if (clean.length < 2) return;
    _corridor = _corridor.copyWith(emergencyId: clean);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_prefVehicleIdKey, clean);
    final token = await _api.createAuthSession(host: _backendHost, subjectId: clean);
    _ws.connect(_backendHost, vehicleId: clean, authToken: token);
    await _lookupUnitAuthorization(clean);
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

  Future<void> selectDestination(LatLng? destination, {String? label}) async {
    _arrivedAtDestination = false;
    _routeDeviated = false;
    _lastDeviationM = null;
    if (destination == null) {
      _destinationLabel = null;
      _corridor = _corridor.copyWith(clearDestination: true);
      _routePreview = null;
      notifyListeners();
      return;
    }
    _destinationLabel = label ??
        '${destination.latitude.toStringAsFixed(4)}, ${destination.longitude.toStringAsFixed(4)}';
    _corridor = _corridor.copyWith(destination: destination);
    final savedEntry = SavedDestination(
      name: _destinationLabel!,
      subtitle: 'Selected emergency destination',
      latitude: destination.latitude,
      longitude: destination.longitude,
    );
    await _facilities.recordRecent(savedEntry);
    _recentDestinations = await _facilities.loadRecents();
    notifyListeners();
    try {
      _routePreview = await _api.fetchRoutePreview(
        host: _backendHost,
        originLat: _corridor.emergencyLocation.latitude,
        originLon: _corridor.emergencyLocation.longitude,
        destLat: destination.latitude,
        destLon: destination.longitude,
      );
      notifyListeners();
    } catch (_) {}
  }

  Future<void> toggleSavedDestination(SavedDestination dest) async {
    await _facilities.toggleSavedFavorite(dest);
    _savedDestinations = await _facilities.loadSavedFavorites();
    notifyListeners();
  }

  Future<List<MissionHistoryEntry>> loadMissionHistory({int limit = 40}) {
    return _api.fetchMissionHistory(host: _backendHost, limit: limit);
  }

  Future<MissionReportModel?> loadReportForMission(String emergencyId) {
    return _api.fetchMissionReport(host: _backendHost, emergencyId: emergencyId);
  }

  Future<void> updateBackendHost(String rawHost) async {
    final normalized = normalizeHost(rawHost);
    if (normalized == null) {
      throw ArgumentError('Enter a valid host:port (e.g. 10.0.2.2:8000 or 192.168.1.50:8000)');
    }
    _backendHost = normalized;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_prefHostKey, normalized);
    final token = await _api.createAuthSession(
      host: _backendHost,
      subjectId: _corridor.emergencyId,
    );
    _ws.connect(_backendHost, vehicleId: _corridor.emergencyId, authToken: token);
    await refreshReadiness();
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

  void _addTimeline(String title, String detail, String category) {
    _timeline.insert(
      0,
      TimelineEventEntry(
        timestamp: DateTime.now(),
        title: title,
        detail: detail,
        category: category,
      ),
    );
    if (_timeline.length > 60) {
      _timeline.removeRange(60, _timeline.length);
    }
  }

  Future<void> startMissionWithType(
    EmergencyType type, {
    bool simulationMode = false,
  }) async {
    _emergencyType = type;
    if (simulationMode) {
      await toggleSimulation(true);
    } else {
      await startMission();
    }
  }

  Future<void> startMission() async {
    if (_busy || _corridor.active) return;
    _busy = true;
    _errorMessage = null;
    _missionEndedRecently = false;
    _lastCompletedReport = null;
    notifyListeners();

    try {
      await _api.createAuthSession(host: _backendHost, subjectId: _corridor.emergencyId);
      var lat = _corridor.emergencyLocation.latitude;
      var lon = _corridor.emergencyLocation.longitude;
      var heading = _corridor.heading;
      var speed = _corridor.speedKmh;

      if (_realGpsEnabled) {
        final pos = await _location.getCurrentPosition();
        if (pos != null) {
          lat = pos.latitude;
          lon = pos.longitude;
          heading = pos.heading;
          speed = pos.speedKmh;
          _gpsAccuracyM = pos.accuracyM;
        }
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
        gpsAccuracyM: _gpsAccuracyM,
        destinationLat: _corridor.destination?.latitude,
        destinationLon: _corridor.destination?.longitude,
      );
      _startMissionClock();
      _addTimeline(
        'Mission Activated',
        '${_corridor.emergencyId} (${_emergencyType.apiValue}) live corridor started',
        'MISSION',
      );
      _applyCorridorResponse(resp['corridor'] as Map<String, dynamic>?, active: true);
    } catch (e) {
      _errorMessage = 'Failed to start mission: $e';
    } finally {
      _busy = false;
      notifyListeners();
    }
  }

  Future<MissionReportModel?> stopMission() async {
    if (_busy) return null;
    _busy = true;
    _errorMessage = null;
    notifyListeners();

    MissionReportModel? report;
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
      report = await _api.fetchMissionReport(
        host: _backendHost,
        emergencyId: _corridor.emergencyId,
      );
      _lastCompletedReport = report;
      _addTimeline(
        'Mission Stopped',
        '${_corridor.emergencyId} corridor cleared & report generated',
        'MISSION',
      );
      _handleMissionStoppedState();
    } catch (e) {
      _errorMessage = 'Failed to stop mission: $e';
    } finally {
      _busy = false;
      notifyListeners();
    }
    return report;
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
            gpsUncertaintyM: pos.accuracyM,
          );
          await refreshGpsStatus();
          if (_corridor.active && _corridor.destination != null) {
            const dist = Distance();
            final remM = dist.as(
              LengthUnit.Meter,
              LatLng(pos.latitude, pos.longitude),
              _corridor.destination!,
            );
            if (remM <= 80.0 && !_arrivedAtDestination) {
              _arrivedAtDestination = true;
              _addTimeline('Destination Proximity', 'Within 80 m of ${_destinationLabel ?? 'destination'}', 'NAV');
              unawaited(_voice.speak('Approaching destination within 80 metres.'));
            }
            if (_routePreview != null && _routePreview!.routePoints.length >= 2) {
              final dev = await _api.checkRouteDeviation(
                host: _backendHost,
                latitude: pos.latitude,
                longitude: pos.longitude,
                destinationLat: _corridor.destination!.latitude,
                destinationLon: _corridor.destination!.longitude,
                heading: pos.heading,
                routePoints: _routePreview!.routePoints,
              );
              if (dev != null) {
                _routeDeviated = dev['deviated'] == true;
                _lastDeviationM = (dev['deviation_m'] as num?)?.toDouble();
                if (_routeDeviated && dev['route'] is Map<String, dynamic>) {
                  _routePreview = RoutePreviewModel.fromJson(dev['route'] as Map<String, dynamic>);
                  _addTimeline('Route Recalculated', 'Deviation ${_lastDeviationM?.toStringAsFixed(0)} m detected', 'NAV');
                }
              }
            }
          }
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
                gpsAccuracyM: pos.accuracyM,
                destinationLat: _corridor.destination?.latitude,
                destinationLon: _corridor.destination?.longitude,
              );
            } catch (e) {
              _errorMessage = 'GPS update sync failed: $e';
              notifyListeners();
            }
          }
          if (_corridor.active && _corridor.destination != null) {
            const dist = Distance();
            final remM = dist.as(
              LengthUnit.Meter,
              LatLng(pos.latitude, pos.longitude),
              _corridor.destination!,
            );
            if (remM <= 80.0 && !_arrivedAtDestination) {
              _arrivedAtDestination = true;
              _addTimeline('Destination Proximity', 'Within 80 m of ${_destinationLabel ?? 'destination'}', 'NAV');
              unawaited(_voice.speak('Approaching destination within 80 metres.'));
            }
            if (_routePreview != null && _routePreview!.routePoints.length >= 2) {
              final dev = await _api.checkRouteDeviation(
                host: _backendHost,
                latitude: pos.latitude,
                longitude: pos.longitude,
                destinationLat: _corridor.destination!.latitude,
                destinationLon: _corridor.destination!.longitude,
                heading: pos.heading,
                routePoints: _routePreview!.routePoints,
              );
              if (dev != null) {
                _routeDeviated = dev['deviated'] == true;
                _lastDeviationM = (dev['deviation_m'] as num?)?.toDouble();
                if (_routeDeviated && dev['route'] is Map<String, dynamic>) {
                  _routePreview = RoutePreviewModel.fromJson(dev['route'] as Map<String, dynamic>);
                  _addTimeline('Route Recalculated', 'Deviation ${_lastDeviationM?.toStringAsFixed(0)} m detected', 'NAV');
                }
              }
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
    if (_busy) return;
    _busy = true;
    _errorMessage = null;
    _missionEndedRecently = false;
    notifyListeners();

    try {
      if (enabled) {
        await _api.createAuthSession(host: _backendHost, subjectId: _corridor.emergencyId);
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
        _addTimeline(
          'Research Simulation Started',
          '4-vehicle deterministic scenario active for ${_corridor.emergencyId}',
          'SIMULATION',
        );
        _applyCorridorResponse(resp['corridor'] as Map<String, dynamic>?, active: true);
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
        _addTimeline('Simulation Stopped', 'Synthetic vehicles cleaned up', 'SIMULATION');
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
        final rtt = (payload['ack_roundtrip_ms'] as num?)?.toDouble();
        _addTimeline(
          'Advisory Acknowledged ($vid)',
          'Receipt confirmed${rtt != null ? ' in ${rtt.toStringAsFixed(0)} ms' : ''}',
          'ACK',
        );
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
    final lat = (smoothed?['latitude'] as num?)?.toDouble() ?? _corridor.emergencyLocation.latitude;
    final lon = (smoothed?['longitude'] as num?)?.toDouble() ?? _corridor.emergencyLocation.longitude;
    final heading = (corridorJson['effective_heading'] as num?)?.toDouble() ?? _corridor.heading;
    final speedKmh = (corridorJson['speed_kmh'] as num?)?.toDouble() ?? _corridor.speedKmh;
    final uncert = (corridorJson['gps_uncertainty_m'] as num?)?.toDouble();

    final rawWps = corridorJson['waypoints'] as List<dynamic>? ?? [];
    final waypoints = rawWps
        .map((e) => WaypointModel.fromJson(e as Map<String, dynamic>))
        .toList();
    final poly = CorridorState.parsePolygon(corridorJson['corridor_polygon'] as Map<String, dynamic>?);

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
      gpsUncertaintyM: uncert,
    );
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
    _missionClockTimer?.cancel();
    _wsEventsSub?.cancel();
    _wsStatusSub?.cancel();
    _wsLatencySub?.cancel();
    _location.stopTracking();
    _ws.dispose();
    super.dispose();
  }
}
