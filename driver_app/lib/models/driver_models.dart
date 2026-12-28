import 'dart:convert';

import 'package:latlong2/latlong.dart';

class DriverAlertEntry {
  const DriverAlertEntry({
    required this.alertId,
    required this.emergencyId,
    required this.action,
    required this.distanceM,
    required this.etaSeconds,
    required this.obstructionScore,
    required this.safetyStatus,
    required this.reason,
    required this.timestamp,
    this.acknowledged = false,
    this.ackRoundtripMs,
    this.emergencyType = "UNKNOWN",
    this.sourceDirection = "UNKNOWN",
  });

  final String alertId;
  final String emergencyId;
  final String action;
  final double distanceM;
  final double etaSeconds;
  final double obstructionScore;
  final String safetyStatus;
  final String reason;
  final String timestamp;
  final bool acknowledged;
  final double? ackRoundtripMs;
  final String emergencyType;
  final String sourceDirection;

  DriverAlertEntry copyWith({bool? acknowledged, double? ackRoundtripMs}) {
    return DriverAlertEntry(
      alertId: alertId,
      emergencyId: emergencyId,
      action: action,
      distanceM: distanceM,
      etaSeconds: etaSeconds,
      obstructionScore: obstructionScore,
      safetyStatus: safetyStatus,
      reason: reason,
      timestamp: timestamp,
      acknowledged: acknowledged ?? this.acknowledged,
      ackRoundtripMs: ackRoundtripMs ?? this.ackRoundtripMs,
      emergencyType: emergencyType,
      sourceDirection: sourceDirection,
    );
  }

  Map<String, dynamic> toJson() => {
    'alert_id': alertId,
    'emergency_type': emergencyType,
    'source_direction': sourceDirection,
    'emergency_id': emergencyId,
    'assigned_action': action,
    'distance_m': distanceM,
    'eta_seconds': etaSeconds,
    'obstruction_score': obstructionScore,
    'safety_status': safetyStatus,
    'reason': reason,
    'created_at': timestamp,
    'acknowledged': acknowledged,
    'ack_roundtrip_ms': ackRoundtripMs,
  };

  factory DriverAlertEntry.fromJson(Map<String, dynamic> json) {
    return DriverAlertEntry(
      alertId: json['alert_id'] as String? ?? 'LOCAL',
      emergencyType: json['emergency_type'] as String? ?? 'UNKNOWN',
      sourceDirection: json['source_direction'] as String? ?? 'UNKNOWN',
      emergencyId: json['emergency_id'] as String? ?? 'AMB001',
      action:
          (json['assigned_action'] ?? json['action']) as String? ?? 'NO_ALERT',
      distanceM: (json['distance_m'] as num?)?.toDouble() ?? 0.0,
      etaSeconds: (json['eta_seconds'] as num?)?.toDouble() ?? 0.0,
      obstructionScore: (json['obstruction_score'] as num?)?.toDouble() ?? 0.0,
      safetyStatus: json['safety_status'] as String? ?? 'CLEAR',
      reason: json['reason'] as String? ?? '',
      timestamp: (json['created_at'] ?? json['timestamp']) as String? ?? '',
      acknowledged: json['acknowledged'] == true,
      ackRoundtripMs: (json['ack_roundtrip_ms'] as num?)?.toDouble(),
    );
  }

  static String encodeList(List<DriverAlertEntry> items) =>
      jsonEncode(items.map((e) => e.toJson()).toList());

  static List<DriverAlertEntry> decodeList(String raw) {
    final decoded = jsonDecode(raw);
    if (decoded is! List) return const [];
    return decoded
        .whereType<Map<String, dynamic>>()
        .map(DriverAlertEntry.fromJson)
        .toList();
  }
}

class DriverGuidanceState {
  const DriverGuidanceState({
    required this.vehicleId,
    required this.registered,
    required this.driverLocation,
    required this.speedKmh,
    required this.heading,
    required this.locationSharing,
    required this.assignedAction,
    required this.safetyStatus,
    required this.obstructionScore,
    required this.distanceM,
    required this.etaSeconds,
    required this.signedLateralOffsetM,
    required this.reason,
    this.guidanceStatus = "UNAVAILABLE",
    this.emergencyType = "UNKNOWN",
    this.sourceDirection = "UNKNOWN",
    this.citizenMode = false,
    this.activeEmergencyId,
    this.activeAlertId,
    this.acknowledged = false,
    this.lastAckRoundtripMs,
    this.emergencyLocation,
    this.emergencyHeading = 0.0,
    this.corridorPolygon = const [],
    this.predictedPath = const [],
  });

  final String vehicleId;
  final bool registered;
  final LatLng driverLocation;
  final double speedKmh;
  final double heading;
  final bool locationSharing;
  final String assignedAction;
  final String safetyStatus;
  final double obstructionScore;
  final double distanceM;
  final double etaSeconds;
  final double signedLateralOffsetM;
  final String reason;
  final String guidanceStatus;
  final String emergencyType;
  final String sourceDirection;
  final bool citizenMode;
  final String? activeEmergencyId;
  final String? activeAlertId;
  final bool acknowledged;
  final double? lastAckRoundtripMs;
  final LatLng? emergencyLocation;
  final double emergencyHeading;
  final List<LatLng> corridorPolygon;
  final List<LatLng> predictedPath;

  bool get isUrgentAction =>
      assignedAction == 'MOVE_LEFT_WHEN_SAFE' ||
      assignedAction == 'MOVE_RIGHT_WHEN_SAFE' ||
      assignedAction == 'SLOW_DOWN_AND_KEEP_CLEAR' ||
      assignedAction == 'GENERAL_WARNING';

  bool get isActionable =>
      guidanceStatus == 'ACTIVE' && assignedAction != 'NO_ALERT';

  factory DriverGuidanceState.initial() => const DriverGuidanceState(
    vehicleId: 'V102',
    registered: false,
    driverLocation: LatLng(12.9716, 77.5958),
    speedKmh: 0.0,
    heading: 90.0,
    locationSharing: true,
    assignedAction: 'NO_ALERT',
    safetyStatus: 'UNKNOWN',
    obstructionScore: 0.0,
    distanceM: 0.0,
    etaSeconds: 0.0,
    signedLateralOffsetM: 0.0,
    reason: 'Waiting for fresh emergency guidance. Stay alert.',
  );

  DriverGuidanceState copyWith({
    String? vehicleId,
    bool? registered,
    LatLng? driverLocation,
    double? speedKmh,
    double? heading,
    bool? locationSharing,
    String? assignedAction,
    String? safetyStatus,
    double? obstructionScore,
    double? distanceM,
    double? etaSeconds,
    double? signedLateralOffsetM,
    String? reason,
    String? guidanceStatus,
    String? emergencyType,
    String? sourceDirection,
    bool? citizenMode,
    String? activeEmergencyId,
    String? activeAlertId,
    bool? acknowledged,
    double? lastAckRoundtripMs,
    LatLng? emergencyLocation,
    double? emergencyHeading,
    List<LatLng>? corridorPolygon,
    List<LatLng>? predictedPath,
    bool clearEmergency = false,
    bool clearGeometry = false,
  }) {
    return DriverGuidanceState(
      vehicleId: vehicleId ?? this.vehicleId,
      registered: registered ?? this.registered,
      driverLocation: driverLocation ?? this.driverLocation,
      speedKmh: speedKmh ?? this.speedKmh,
      heading: heading ?? this.heading,
      locationSharing: locationSharing ?? this.locationSharing,
      assignedAction: assignedAction ?? this.assignedAction,
      safetyStatus: safetyStatus ?? this.safetyStatus,
      obstructionScore: obstructionScore ?? this.obstructionScore,
      distanceM: distanceM ?? this.distanceM,
      etaSeconds: etaSeconds ?? this.etaSeconds,
      signedLateralOffsetM: signedLateralOffsetM ?? this.signedLateralOffsetM,
      reason: reason ?? this.reason,
      guidanceStatus: guidanceStatus ?? this.guidanceStatus,
      emergencyType: (clearEmergency || clearGeometry)
          ? "UNKNOWN"
          : (emergencyType ?? this.emergencyType),
      citizenMode: citizenMode ?? this.citizenMode,
      sourceDirection: (clearEmergency || clearGeometry)
          ? "UNKNOWN"
          : (sourceDirection ?? this.sourceDirection),
      activeEmergencyId: clearEmergency
          ? null
          : (activeEmergencyId ?? this.activeEmergencyId),
      activeAlertId: clearEmergency
          ? null
          : (activeAlertId ?? this.activeAlertId),
      acknowledged: clearEmergency
          ? false
          : (acknowledged ?? this.acknowledged),
      lastAckRoundtripMs: clearEmergency
          ? null
          : (lastAckRoundtripMs ?? this.lastAckRoundtripMs),
      emergencyLocation: (clearEmergency || clearGeometry)
          ? null
          : (emergencyLocation ?? this.emergencyLocation),
      emergencyHeading: (clearEmergency || clearGeometry)
          ? 0.0
          : (emergencyHeading ?? this.emergencyHeading),
      corridorPolygon: (clearEmergency || clearGeometry)
          ? const []
          : (corridorPolygon ?? this.corridorPolygon),
      predictedPath: (clearEmergency || clearGeometry)
          ? const []
          : (predictedPath ?? this.predictedPath),
    );
  }

  static List<LatLng> parsePolygon(Map<String, dynamic>? geoJson) {
    if (geoJson == null) return const [];
    final coords = geoJson['coordinates'];
    if (coords is! List || coords.isEmpty) return const [];
    final ring = coords.first;
    if (ring is! List) return const [];
    return [
      for (final pt in ring)
        if (pt is List && pt.length >= 2)
          LatLng((pt[1] as num).toDouble(), (pt[0] as num).toDouble()),
    ];
  }

  static List<LatLng> parsePath(List<dynamic>? rawWps) {
    if (rawWps == null) return const [];
    return [
      for (final wp in rawWps)
        if (wp is Map<String, dynamic>)
          LatLng(
            (wp['latitude'] as num).toDouble(),
            (wp['longitude'] as num).toDouble(),
          ),
    ];
  }
}
