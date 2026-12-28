import 'package:latlong2/latlong.dart';

enum EmergencyType {
  ambulance(
    'AMBULANCE',
    'AMBULANCE',
    'Critical medical transport & priority corridor',
  ),
  fire('FIRE', 'FIRE', 'Fire & rescue apparatus clearance protocol'),
  police('POLICE', 'POLICE', 'Law enforcement rapid response & escort');

  const EmergencyType(this.apiValue, this.displayTitle, this.description);
  final String apiValue;
  final String displayTitle;
  final String description;
}

enum MapLayerStyle {
  tacticalDark('Tactical Dark'),
  nightContrast('Night Contrast'),
  standardOsm('Daylight OSM');

  const MapLayerStyle(this.label);
  final String label;
}

enum MissionPhase {
  offline('OFFLINE'),
  connecting('CONNECTING'),
  ready('READY'),
  active('MISSION ACTIVE'),
  paused('MISSION PAUSED'),
  stale('GUIDANCE STALE'),
  checking('CHECK MISSION'),
  ended('MISSION ENDED');

  const MissionPhase(this.label);
  final String label;
}

class WaypointModel {
  const WaypointModel({
    required this.latitude,
    required this.longitude,
    required this.distanceM,
    required this.predictedTimestamp,
  });

  final double latitude;
  final double longitude;
  final double distanceM;
  final String predictedTimestamp;

  LatLng get latLng => LatLng(latitude, longitude);

  factory WaypointModel.fromJson(Map<String, dynamic> json) {
    return WaypointModel(
      latitude: (json['latitude'] as num).toDouble(),
      longitude: (json['longitude'] as num).toDouble(),
      distanceM: (json['distance_m'] as num?)?.toDouble() ?? 0.0,
      predictedTimestamp: json['predicted_timestamp'] as String? ?? '',
    );
  }
}

class TrackedVehicle {
  const TrackedVehicle({
    required this.vehicleId,
    required this.latitude,
    required this.longitude,
    required this.heading,
    required this.speedKmh,
    required this.distanceM,
    required this.etaSec,
    required this.obstructionScore,
    required this.assignedAction,
    required this.safetyStatus,
    required this.reason,
    this.lateralOffsetM = 0.0,
    this.locationSharing = true,
    this.isSimulated = false,
  });

  final String vehicleId;
  final double latitude;
  final double longitude;
  final double heading;
  final double speedKmh;
  final double distanceM;
  final double etaSec;
  final double obstructionScore;
  final String assignedAction;
  final String safetyStatus;
  final String reason;
  final double lateralOffsetM;
  final bool locationSharing;
  final bool isSimulated;

  LatLng get latLng => LatLng(latitude, longitude);

  bool get isObstructing =>
      assignedAction == 'MOVE_LEFT_WHEN_SAFE' ||
      assignedAction == 'MOVE_RIGHT_WHEN_SAFE' ||
      assignedAction == 'SLOW_DOWN_AND_KEEP_CLEAR' ||
      assignedAction == 'GENERAL_WARNING';

  bool get isStayInLane => assignedAction == 'STAY_IN_LANE';

  bool get isInstructed => assignedAction != 'NO_ALERT';

  factory TrackedVehicle.fromJson(Map<String, dynamic> json) {
    return TrackedVehicle(
      vehicleId: json['vehicle_id'] as String? ?? 'UNKNOWN',
      latitude: (json['latitude'] as num).toDouble(),
      longitude: (json['longitude'] as num).toDouble(),
      heading: (json['heading'] as num?)?.toDouble() ?? 0.0,
      speedKmh: (json['speed_kmh'] as num?)?.toDouble() ?? 0.0,
      distanceM: (json['distance_m'] as num?)?.toDouble() ?? 0.0,
      etaSec: (json['eta_sec'] as num?)?.toDouble() ?? 0.0,
      obstructionScore: (json['obstruction_score'] as num?)?.toDouble() ?? 0.0,
      assignedAction: json['assigned_action'] as String? ?? 'NO_ALERT',
      safetyStatus: json['safety_status'] as String? ?? 'CLEAR',
      reason: json['reason'] as String? ?? '',
      lateralOffsetM: (json['lateral_offset_m'] as num?)?.toDouble() ?? 0.0,
      locationSharing: json['location_sharing'] != false,
      isSimulated: json['is_simulated'] == true,
    );
  }
}

class CorridorState {
  const CorridorState({
    required this.emergencyId,
    required this.active,
    required this.emergencyLocation,
    required this.heading,
    required this.speedKmh,
    required this.waypoints,
    required this.polygonPoints,
    required this.vehicles,
    this.nearbyCount,
    this.obstructingCount,
    this.instructedCount,
    this.calcTimeMs,
    this.alertReductionPct,
  });

  final String emergencyId;
  final bool active;
  final LatLng emergencyLocation;
  final double heading;
  final double speedKmh;
  final List<WaypointModel> waypoints;
  final List<LatLng> polygonPoints;
  final List<TrackedVehicle> vehicles;
  final int? nearbyCount;
  final int? obstructingCount;
  final int? instructedCount;
  final double? calcTimeMs;
  final double? alertReductionPct;

  factory CorridorState.initial() => const CorridorState(
    emergencyId: 'AMB001',
    active: false,
    emergencyLocation: LatLng(12.9716, 77.5946),
    heading: 90.0,
    speedKmh: 0.0,
    waypoints: [],
    polygonPoints: [],
    vehicles: [],
  );

  CorridorState copyWith({
    String? emergencyId,
    bool? active,
    LatLng? emergencyLocation,
    double? heading,
    double? speedKmh,
    List<WaypointModel>? waypoints,
    List<LatLng>? polygonPoints,
    List<TrackedVehicle>? vehicles,
    int? nearbyCount,
    int? obstructingCount,
    int? instructedCount,
    double? calcTimeMs,
    double? alertReductionPct,
    bool clearMetrics = false,
  }) {
    return CorridorState(
      emergencyId: emergencyId ?? this.emergencyId,
      active: active ?? this.active,
      emergencyLocation: emergencyLocation ?? this.emergencyLocation,
      heading: heading ?? this.heading,
      speedKmh: speedKmh ?? this.speedKmh,
      waypoints: waypoints ?? this.waypoints,
      polygonPoints: polygonPoints ?? this.polygonPoints,
      vehicles: vehicles ?? this.vehicles,
      nearbyCount: clearMetrics ? null : (nearbyCount ?? this.nearbyCount),
      obstructingCount: clearMetrics
          ? null
          : (obstructingCount ?? this.obstructingCount),
      instructedCount: clearMetrics
          ? null
          : (instructedCount ?? this.instructedCount),
      calcTimeMs: clearMetrics ? null : (calcTimeMs ?? this.calcTimeMs),
      alertReductionPct: clearMetrics
          ? null
          : (alertReductionPct ?? this.alertReductionPct),
    );
  }

  static List<LatLng> parsePolygon(Map<String, dynamic>? geoJson) {
    if (geoJson == null) return const [];
    final coords = geoJson['coordinates'];
    if (coords is! List || coords.isEmpty) return const [];
    final ring = coords.first;
    if (ring is! List) return const [];
    final points = <LatLng>[];
    for (final pt in ring) {
      if (pt is List && pt.length >= 2) {
        final lon = (pt[0] as num).toDouble();
        final lat = (pt[1] as num).toDouble();
        points.add(LatLng(lat, lon));
      }
    }
    return points;
  }
}

class HealthCheckResult {
  const HealthCheckResult({
    required this.reachable,
    required this.dbConnected,
    required this.latencyMs,
    required this.message,
    this.authenticationRequired = false,
  });

  final bool reachable;
  final bool dbConnected;
  final int latencyMs;
  final String message;
  final bool authenticationRequired;
}
