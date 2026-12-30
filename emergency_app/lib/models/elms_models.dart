import 'package:latlong2/latlong.dart';

enum EmergencyType {
  ambulance(
    'AMBULANCE',
    'AMBULANCE',
    'Critical medical transport & priority corridor',
  ),
  fire(
    'FIRE',
    'FIRE',
    'Fire & rescue apparatus clearance protocol',
  ),
  police(
    'POLICE',
    'POLICE',
    'Law enforcement rapid response & escort',
  );

  const EmergencyType(this.apiValue, this.displayTitle, this.description);
  final String apiValue;
  final String displayTitle;
  final String description;
}

enum MapLayerStyle {
  standardOsm('Daylight OSM'),
  crispSage('Crisp Sage'),
  lowLightOlive('Low-Light Olive');

  const MapLayerStyle(this.label);
  final String label;
}

enum MissionPhase {
  offline('OFFLINE'),
  connecting('CONNECTING'),
  ready('READY'),
  active('MISSION ACTIVE'),
  paused('MISSION PAUSED'),
  ended('MISSION ENDED');

  const MissionPhase(this.label);
  final String label;
}

class DestinationPreset {
  const DestinationPreset({
    required this.id,
    required this.name,
    required this.subtitle,
    required this.location,
  });

  final String id;
  final String name;
  final String subtitle;
  final LatLng location;

  static const List<DestinationPreset> defaults = [
    DestinationPreset(
      id: 'hosp_east',
      name: 'District General Hospital (East)',
      subtitle: '2.2 km · East Arterial Corridor',
      location: LatLng(12.9716, 77.6146),
    ),
    DestinationPreset(
      id: 'trauma_north',
      name: 'Regional Trauma Center (North)',
      subtitle: '1.8 km · Ring Road Junction',
      location: LatLng(12.9875, 77.5960),
    ),
    DestinationPreset(
      id: 'civic_south',
      name: 'Civil Medical Hub (South)',
      subtitle: '1.5 km · Station Approach',
      location: LatLng(12.9580, 77.5946),
    ),
  ];
}

class RoutePreviewModel {
  const RoutePreviewModel({
    required this.provider,
    required this.roadMatched,
    required this.distanceM,
    required this.durationSec,
    required this.routePoints,
    required this.disclaimer,
  });

  final String provider;
  final bool roadMatched;
  final double distanceM;
  final double durationSec;
  final List<LatLng> routePoints;
  final String disclaimer;

  factory RoutePreviewModel.fromJson(Map<String, dynamic> json) {
    final rawPts = json['route_points'] as List<dynamic>? ?? const [];
    final pts = <LatLng>[];
    for (final pt in rawPts) {
      if (pt is Map<String, dynamic>) {
        pts.add(LatLng((pt['latitude'] as num).toDouble(), (pt['longitude'] as num).toDouble()));
      }
    }
    return RoutePreviewModel(
      provider: json['provider'] as String? ?? 'fallback_geodesic',
      roadMatched: json['road_matched'] == true,
      distanceM: (json['distance_m'] as num?)?.toDouble() ?? 0.0,
      durationSec: (json['duration_sec'] as num?)?.toDouble() ?? 0.0,
      routePoints: pts,
      disclaimer: json['disclaimer'] as String? ?? 'Advisory route preview only.',
    );
  }
}

class MissionReportModel {
  const MissionReportModel({
    required this.emergencyId,
    required this.vehicleId,
    required this.emergencyType,
    required this.status,
    required this.isSimulated,
    required this.durationSec,
    required this.totalAlertsDispatched,
    required this.uniqueInstructedVehicles,
    required this.providerAcceptedCount,
    required this.confirmedDeviceReceipts,
    required this.displayedCount,
    required this.acknowledgedCount,
    this.ackRoundtripMeanMs,
    this.ackRoundtripMaxMs,
    required this.advisoryNote,
    required this.rawJson,
  });

  final String emergencyId;
  final String vehicleId;
  final String emergencyType;
  final String status;
  final bool isSimulated;
  final double durationSec;
  final int totalAlertsDispatched;
  final int uniqueInstructedVehicles;
  final int providerAcceptedCount;
  final int confirmedDeviceReceipts;
  final int displayedCount;
  final int acknowledgedCount;
  final double? ackRoundtripMeanMs;
  final double? ackRoundtripMaxMs;
  final String advisoryNote;
  final Map<String, dynamic> rawJson;

  factory MissionReportModel.fromJson(Map<String, dynamic> json) {
    return MissionReportModel(
      emergencyId: json['emergency_id'] as String? ?? 'AMB001',
      vehicleId: json['vehicle_id'] as String? ?? 'AMB001',
      emergencyType: json['emergency_type'] as String? ?? 'AMBULANCE',
      status: json['status'] as String? ?? 'STOPPED',
      isSimulated: json['is_simulated'] == true,
      durationSec: (json['duration_sec'] as num?)?.toDouble() ?? 0.0,
      totalAlertsDispatched: (json['total_alerts_dispatched'] as num?)?.toInt() ?? 0,
      uniqueInstructedVehicles: (json['unique_instructed_vehicles'] as num?)?.toInt() ?? 0,
      providerAcceptedCount: (json['provider_accepted_count'] as num?)?.toInt() ?? 0,
      confirmedDeviceReceipts: (json['confirmed_device_receipts'] as num?)?.toInt() ?? 0,
      displayedCount: (json['displayed_count'] as num?)?.toInt() ?? 0,
      acknowledgedCount: (json['acknowledged_count'] as num?)?.toInt() ?? 0,
      ackRoundtripMeanMs: (json['ack_roundtrip_mean_ms'] as num?)?.toDouble(),
      ackRoundtripMaxMs: (json['ack_roundtrip_max_ms'] as num?)?.toDouble(),
      advisoryNote: json['advisory_note'] as String? ??
          'Acknowledgements confirm device receipt only, not physical lane clearance.',
      rawJson: json,
    );
  }
}

class TimelineEventEntry {
  const TimelineEventEntry({
    required this.timestamp,
    required this.title,
    required this.detail,
    required this.category,
  });

  final DateTime timestamp;
  final String title;
  final String detail;
  final String category;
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
    this.alertSeverity = 'NOMINAL',
    this.lateralOffsetM = 0.0,
    this.locationSharing = true,
    this.isSimulated = false,
    this.gpsAccuracyM,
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
  final String alertSeverity;
  final double lateralOffsetM;
  final bool locationSharing;
  final bool isSimulated;
  final double? gpsAccuracyM;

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
      alertSeverity: json['alert_severity'] as String? ?? 'NOMINAL',
      lateralOffsetM: (json['lateral_offset_m'] as num?)?.toDouble() ?? 0.0,
      locationSharing: json['location_sharing'] != false,
      isSimulated: json['is_simulated'] == true,
      gpsAccuracyM: (json['gps_accuracy_m'] as num?)?.toDouble(),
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
    this.gpsUncertaintyM,
    this.destination,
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
  final double? gpsUncertaintyM;
  final LatLng? destination;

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
    double? gpsUncertaintyM,
    LatLng? destination,
    bool clearMetrics = false,
    bool clearDestination = false,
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
      obstructingCount: clearMetrics ? null : (obstructingCount ?? this.obstructingCount),
      instructedCount: clearMetrics ? null : (instructedCount ?? this.instructedCount),
      calcTimeMs: clearMetrics ? null : (calcTimeMs ?? this.calcTimeMs),
      alertReductionPct: clearMetrics ? null : (alertReductionPct ?? this.alertReductionPct),
      gpsUncertaintyM: gpsUncertaintyM ?? this.gpsUncertaintyM,
      destination: clearDestination ? null : (destination ?? this.destination),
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
    this.fcmInitialized = false,
  });

  final bool reachable;
  final bool dbConnected;
  final int latencyMs;
  final String message;
  final bool fcmInitialized;
}

class FacilityPlace {
  const FacilityPlace({
    required this.facilityId,
    required this.name,
    required this.facilityType,
    required this.city,
    required this.state,
    required this.location,
    this.distanceKm,
    this.offlineCached = true,
    this.capabilitiesVerified = false,
    this.bedAvailabilityKnown = false,
  });

  final String facilityId;
  final String name;
  final String facilityType;
  final String city;
  final String state;
  final LatLng location;
  final double? distanceKm;
  final bool offlineCached;
  final bool capabilitiesVerified;
  final bool bedAvailabilityKnown;

  factory FacilityPlace.fromJson(Map<String, dynamic> json) {
    return FacilityPlace(
      facilityId: json['facility_id'] as String? ?? 'FAC',
      name: json['name'] as String? ?? 'Emergency Facility',
      facilityType: json['facility_type'] as String? ?? 'HOSPITAL',
      city: json['city'] as String? ?? '',
      state: json['state'] as String? ?? '',
      location: LatLng(
        (json['latitude'] as num).toDouble(),
        (json['longitude'] as num).toDouble(),
      ),
      distanceKm: (json['distance_km'] as num?)?.toDouble(),
      offlineCached: json['offline_cached'] != false,
      capabilitiesVerified: json['capabilities_verified'] == true,
      bedAvailabilityKnown: json['bed_availability_known'] == true,
    );
  }
}

class SavedDestination {
  const SavedDestination({
    required this.name,
    required this.subtitle,
    required this.latitude,
    required this.longitude,
    this.isFavorite = false,
  });

  final String name;
  final String subtitle;
  final double latitude;
  final double longitude;
  final bool isFavorite;

  LatLng get location => LatLng(latitude, longitude);

  Map<String, dynamic> toJson() => {
        'name': name,
        'subtitle': subtitle,
        'latitude': latitude,
        'longitude': longitude,
        'isFavorite': isFavorite,
      };

  factory SavedDestination.fromJson(Map<String, dynamic> json) {
    return SavedDestination(
      name: json['name'] as String? ?? 'Saved Destination',
      subtitle: json['subtitle'] as String? ?? '',
      latitude: (json['latitude'] as num).toDouble(),
      longitude: (json['longitude'] as num).toDouble(),
      isFavorite: json['isFavorite'] == true,
    );
  }
}

class MissionHistoryEntry {
  const MissionHistoryEntry({
    required this.emergencyId,
    required this.vehicleId,
    required this.emergencyType,
    required this.status,
    required this.isSimulated,
    required this.routeVersion,
    this.updatedAt,
    this.createdAt,
    this.stoppedAt,
  });

  final String emergencyId;
  final String vehicleId;
  final String emergencyType;
  final String status;
  final bool isSimulated;
  final int routeVersion;
  final String? updatedAt;
  final String? createdAt;
  final String? stoppedAt;

  factory MissionHistoryEntry.fromJson(Map<String, dynamic> json) {
    return MissionHistoryEntry(
      emergencyId: json['emergency_id'] as String? ?? 'AMB001',
      vehicleId: json['vehicle_id'] as String? ?? (json['emergency_id'] as String? ?? 'AMB001'),
      emergencyType: json['emergency_type'] as String? ?? 'AMBULANCE',
      status: json['status'] as String? ?? 'STOPPED',
      isSimulated: json['is_simulated'] == true,
      routeVersion: (json['route_version'] as num?)?.toInt() ?? 1,
      updatedAt: json['updated_at'] as String?,
      createdAt: json['created_at'] as String?,
      stoppedAt: json['stopped_at'] as String?,
    );
  }
}
