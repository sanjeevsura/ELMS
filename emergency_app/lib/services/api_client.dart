import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:latlong2/latlong.dart';

import '../models/elms_models.dart';

class EmergencyApiClient {
  EmergencyApiClient({http.Client? httpClient})
      : _client = httpClient ?? http.Client();

  final http.Client _client;
  static const Duration _timeout = Duration(seconds: 6);
  String? _bearerToken;

  String? get bearerToken => _bearerToken;

  Uri _uri(String host, String path) => Uri.parse('http://$host$path');

  Map<String, String> _headers({bool json = true}) => {
        if (json) 'Content-Type': 'application/json',
        if (_bearerToken != null && _bearerToken!.isNotEmpty)
          'Authorization': 'Bearer $_bearerToken',
      };

  Future<String?> createAuthSession({
    required String host,
    required String subjectId,
  }) async {
    try {
      final resp = await _client
          .post(
            _uri(host, '/api/auth/session'),
            headers: const {'Content-Type': 'application/json'},
            body: jsonEncode({'subject_id': subjectId, 'role': 'emergency'}),
          )
          .timeout(_timeout);
      if (resp.statusCode >= 200 && resp.statusCode < 300) {
        final data = jsonDecode(resp.body) as Map<String, dynamic>;
        _bearerToken = data['access_token'] as String?;
        return _bearerToken;
      }
    } catch (_) {}
    return null;
  }

  Future<HealthCheckResult> testHealth(String host) async {
    final sw = Stopwatch()..start();
    try {
      final resp = await _client.get(_uri(host, '/health')).timeout(_timeout);
      sw.stop();
      if (resp.statusCode == 200 || resp.statusCode == 503) {
        final data = jsonDecode(resp.body) as Map<String, dynamic>;
        final db = data['database'] as Map<String, dynamic>? ?? {};
        final notif = data['notifications'] as Map<String, dynamic>? ?? {};
        final dbOk = db['connected'] == true;
        final fcmOk = notif['fcm_initialized'] == true;
        return HealthCheckResult(
          reachable: true,
          dbConnected: dbOk,
          fcmInitialized: fcmOk,
          latencyMs: sw.elapsedMilliseconds,
          message: dbOk
              ? 'Backend & MongoDB online (${sw.elapsedMilliseconds} ms)'
              : 'Backend reachable, MongoDB unavailable',
        );
      }
      return HealthCheckResult(
        reachable: false,
        dbConnected: false,
        latencyMs: sw.elapsedMilliseconds,
        message: 'HTTP ${resp.statusCode}: ${resp.reasonPhrase ?? 'Error'}',
      );
    } catch (e) {
      sw.stop();
      return HealthCheckResult(
        reachable: false,
        dbConnected: false,
        latencyMs: sw.elapsedMilliseconds,
        message: 'Unreachable: $e',
      );
    }
  }

  Future<RoutePreviewModel?> fetchRoutePreview({
    required String host,
    required double originLat,
    required double originLon,
    required double destLat,
    required double destLon,
  }) async {
    final resp = await _client
        .post(
          _uri(host, '/api/emergency/route-preview'),
          headers: _headers(),
          body: jsonEncode({
            'origin_latitude': originLat,
            'origin_longitude': originLon,
            'destination_latitude': destLat,
            'destination_longitude': destLon,
            'use_road_routing': true,
          }),
        )
        .timeout(_timeout);
    if (resp.statusCode >= 200 && resp.statusCode < 300) {
      return RoutePreviewModel.fromJson(jsonDecode(resp.body) as Map<String, dynamic>);
    }
    return null;
  }

  Future<Map<String, dynamic>> startEmergency({
    required String host,
    required String emergencyId,
    required EmergencyType emergencyType,
    required double latitude,
    required double longitude,
    required double heading,
    required double speedKmh,
    double? gpsAccuracyM,
    double? destinationLat,
    double? destinationLon,
  }) async {
    final resp = await _client
        .post(
          _uri(host, '/api/emergency/start'),
          headers: _headers(),
          body: jsonEncode({
            'emergency_id': emergencyId,
            'emergency_type': emergencyType.apiValue,
            'latitude': latitude,
            'longitude': longitude,
            'heading': heading,
            'speed_kmh': speedKmh,
            'gps_accuracy_m': ?gpsAccuracyM,
            'destination_lat': ?destinationLat,
            'destination_lon': ?destinationLon,
          }),
        )
        .timeout(_timeout);
    return _decodeOrThrow(resp);
  }

  Future<Map<String, dynamic>> stopEmergency({
    required String host,
    required String emergencyId,
  }) async {
    final resp = await _client
        .post(
          _uri(host, '/api/emergency/stop'),
          headers: _headers(),
          body: jsonEncode({'emergency_id': emergencyId}),
        )
        .timeout(_timeout);
    return _decodeOrThrow(resp);
  }

  Future<MissionReportModel?> fetchMissionReport({
    required String host,
    required String emergencyId,
  }) async {
    try {
      final resp = await _client
          .get(_uri(host, '/api/emergency/$emergencyId/report'), headers: _headers(json: false))
          .timeout(_timeout);
      if (resp.statusCode == 200) {
        return MissionReportModel.fromJson(jsonDecode(resp.body) as Map<String, dynamic>);
      }
      return null;
    } catch (_) {
      return null;
    }
  }

  Future<Map<String, dynamic>> updateEmergencyLocation({
    required String host,
    required String emergencyId,
    required EmergencyType emergencyType,
    required double latitude,
    required double longitude,
    required double heading,
    required double speedKmh,
    double? gpsAccuracyM,
    double? destinationLat,
    double? destinationLon,
  }) async {
    final resp = await _client
        .post(
          _uri(host, '/api/emergency/$emergencyId/update'),
          headers: _headers(),
          body: jsonEncode({
            'emergency_type': emergencyType.apiValue,
            'latitude': latitude,
            'longitude': longitude,
            'heading': heading,
            'speed_kmh': speedKmh,
            'gps_accuracy_m': ?gpsAccuracyM,
            'destination_lat': ?destinationLat,
            'destination_lon': ?destinationLon,
            'client_timestamp': DateTime.now().toUtc().toIso8601String(),
          }),
        )
        .timeout(_timeout);
    return _decodeOrThrow(resp);
  }

  Future<Map<String, dynamic>> startSimulation({
    required String host,
    required String emergencyId,
    required EmergencyType emergencyType,
    required double originLat,
    required double originLon,
  }) async {
    final resp = await _client
        .post(
          _uri(host, '/api/sim/scenario'),
          headers: _headers(),
          body: jsonEncode({
            'emergency_id': emergencyId,
            'emergency_type': emergencyType.apiValue,
            'auto_drive': true,
            'seed': 42,
            'origin_lat': originLat,
            'origin_lon': originLon,
          }),
        )
        .timeout(_timeout);
    return _decodeOrThrow(resp);
  }

  Future<Map<String, dynamic>> stopSimulation({required String host}) async {
    final resp = await _client
        .post(_uri(host, '/api/sim/stop'), headers: _headers(json: false))
        .timeout(_timeout);
    return _decodeOrThrow(resp);
  }

  Future<Map<String, dynamic>?> fetchMetricsSummary({required String host}) async {
    try {
      final resp = await _client
          .get(_uri(host, '/api/metrics/summary'), headers: _headers(json: false))
          .timeout(_timeout);
      if (resp.statusCode == 200) {
        return jsonDecode(resp.body) as Map<String, dynamic>;
      }
      return null;
    } catch (_) {
      return null;
    }
  }

  Future<List<MissionHistoryEntry>> fetchMissionHistory({required String host, int limit = 40}) async {
    try {
      final resp = await _client
          .get(_uri(host, '/api/emergency/history?limit=$limit'), headers: _headers(json: false))
          .timeout(_timeout);
      if (resp.statusCode == 200) {
        final data = jsonDecode(resp.body) as Map<String, dynamic>;
        final items = data['missions'] as List<dynamic>? ?? const [];
        return items.whereType<Map<String, dynamic>>().map(MissionHistoryEntry.fromJson).toList();
      }
    } catch (_) {}
    return const [];
  }

  Future<Map<String, dynamic>?> lookupEmergencyUnit({
    required String host,
    required String vehicleId,
  }) async {
    try {
      final resp = await _client
          .get(_uri(host, '/api/admin/emergency-vehicles'), headers: _headers(json: false))
          .timeout(_timeout);
      if (resp.statusCode == 200) {
        final data = jsonDecode(resp.body) as Map<String, dynamic>;
        final units = data['emergency_vehicles'] as List<dynamic>? ?? const [];
        for (final u in units) {
          if (u is Map<String, dynamic> &&
              (u['vehicle_id'] as String?)?.toUpperCase() == vehicleId.toUpperCase()) {
            return u;
          }
        }
      }
    } catch (_) {}
    return null;
  }

  Future<Map<String, dynamic>?> checkRouteDeviation({
    required String host,
    required double latitude,
    required double longitude,
    required double destinationLat,
    required double destinationLon,
    required double heading,
    required List<LatLng> routePoints,
  }) async {
    try {
      final resp = await _client
          .post(
            _uri(host, '/api/emergency/reroute-check'),
            headers: _headers(),
            body: jsonEncode({
              'latitude': latitude,
              'longitude': longitude,
              'destination_latitude': destinationLat,
              'destination_longitude': destinationLon,
              'heading': heading,
              'route_points': routePoints
                  .map((pt) => {'latitude': pt.latitude, 'longitude': pt.longitude})
                  .toList(),
            }),
          )
          .timeout(_timeout);
      if (resp.statusCode == 200) {
        return jsonDecode(resp.body) as Map<String, dynamic>;
      }
    } catch (_) {}
    return null;
  }

  Map<String, dynamic> _decodeOrThrow(http.Response resp) {
    final body = resp.body.isNotEmpty ? jsonDecode(resp.body) : <String, dynamic>{};
    if (resp.statusCode >= 200 && resp.statusCode < 300) {
      return body is Map<String, dynamic> ? body : <String, dynamic>{'data': body};
    }
    final detail = body is Map<String, dynamic> ? (body['detail'] ?? resp.body) : resp.body;
    throw HttpExceptionWithCode(resp.statusCode, detail.toString());
  }
}

class HttpExceptionWithCode implements Exception {
  HttpExceptionWithCode(this.statusCode, this.message);
  final int statusCode;
  final String message;

  @override
  String toString() => 'HTTP $statusCode: $message';
}
