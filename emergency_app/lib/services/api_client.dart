import 'dart:convert';

import 'package:http/http.dart' as http;

import '../models/elms_models.dart';

class EmergencyApiClient {
  EmergencyApiClient({http.Client? httpClient})
    : _client = httpClient ?? http.Client();

  final http.Client _client;
  static const Duration _timeout = Duration(seconds: 6);

  Uri _uri(String host, String path) => Uri.parse('http://$host$path');

  Future<HealthCheckResult> testHealth(String host) async {
    final sw = Stopwatch()..start();
    try {
      final resp = await _client.get(_uri(host, '/health')).timeout(_timeout);
      sw.stop();
      if (resp.statusCode == 200) {
        final data = jsonDecode(resp.body) as Map<String, dynamic>;
        final db = data['database'] as Map<String, dynamic>? ?? {};
        final dbOk = db['connected'] == true;
        return HealthCheckResult(
          reachable: true,
          dbConnected: dbOk,
          latencyMs: sw.elapsedMilliseconds,
          message: dbOk
              ? 'Backend & MongoDB online (${sw.elapsedMilliseconds} ms)'
              : 'Backend reachable, MongoDB disconnected',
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

  Future<Map<String, dynamic>> startEmergency({
    required String host,
    required String emergencyId,
    required EmergencyType emergencyType,
    required double latitude,
    required double longitude,
    required double heading,
    required double speedKmh,
  }) async {
    final resp = await _client
        .post(
          _uri(host, '/api/emergency/start'),
          headers: {'Content-Type': 'application/json'},
          body: jsonEncode({
            'emergency_id': emergencyId,
            'emergency_type': emergencyType.apiValue,
            'latitude': latitude,
            'longitude': longitude,
            'heading': heading,
            'speed_kmh': speedKmh,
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
          headers: {'Content-Type': 'application/json'},
          body: jsonEncode({'emergency_id': emergencyId}),
        )
        .timeout(_timeout);
    return _decodeOrThrow(resp);
  }

  Future<Map<String, dynamic>> updateEmergencyLocation({
    required String host,
    required String emergencyId,
    required EmergencyType emergencyType,
    required double latitude,
    required double longitude,
    required double heading,
    required double speedKmh,
    required DateTime observedAt,
  }) async {
    final resp = await _client
        .post(
          _uri(host, '/api/emergency/$emergencyId/update'),
          headers: {'Content-Type': 'application/json'},
          body: jsonEncode({
            'emergency_type': emergencyType.apiValue,
            'latitude': latitude,
            'longitude': longitude,
            'heading': heading,
            'speed_kmh': speedKmh,
            'client_timestamp': observedAt.toUtc().toIso8601String(),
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
          headers: {'Content-Type': 'application/json'},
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
        .post(_uri(host, '/api/sim/stop'))
        .timeout(_timeout);
    return _decodeOrThrow(resp);
  }

  Future<Map<String, dynamic>?> fetchMetricsSummary({
    required String host,
  }) async {
    try {
      final resp = await _client
          .get(_uri(host, '/api/metrics/summary'))
          .timeout(_timeout);
      if (resp.statusCode == 200) {
        return jsonDecode(resp.body) as Map<String, dynamic>;
      }
      return null;
    } catch (_) {
      return null;
    }
  }

  Map<String, dynamic> _decodeOrThrow(http.Response resp) {
    final body = resp.body.isNotEmpty
        ? jsonDecode(resp.body)
        : <String, dynamic>{};
    if (resp.statusCode >= 200 && resp.statusCode < 300) {
      return body is Map<String, dynamic>
          ? body
          : <String, dynamic>{'data': body};
    }
    final detail = body is Map<String, dynamic>
        ? (body['detail'] ?? resp.body)
        : resp.body;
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
