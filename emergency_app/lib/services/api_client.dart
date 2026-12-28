import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:latlong2/latlong.dart';

import 'server_endpoint.dart';
import 'connection_help.dart';

import '../models/elms_models.dart';

class EmergencyApiClient {
  EmergencyApiClient({http.Client? httpClient})
    : _client = httpClient ?? http.Client();

  final http.Client _client;
  static const Duration _timeout = Duration(seconds: 6);

  String? _credentialHost;
  String? _credential;

  void setCredential(String? host, String? token) {
    if (token != null &&
        (host == null ||
            !ServerEndpoint.isSecure(host) ||
            !ServerEndpoint.validToken(token))) {
      throw ArgumentError(
        'Secure pairing requires HTTPS and a valid access token.',
      );
    }
    _credentialHost = host;
    _credential = token;
  }

  Uri _uri(String host, String path) => ServerEndpoint.uri(host, path);

  Future<http.Response> _send(
    String method,
    Uri uri, {
    Map<String, String>? headers,
    String? body,
  }) async {
    final request = http.Request(method, uri)..followRedirects = false;
    request.headers.addAll(headers ?? const {});
    if (uri.scheme == 'https' &&
        _credentialHost == 'https://${uri.authority}' &&
        _credential != null &&
        uri.path != '/health') {
      request.headers['Authorization'] = 'Bearer $_credential';
    }
    if (uri.scheme == 'https' &&
        uri.path != '/health' &&
        !request.headers.containsKey('Authorization')) {
      throw StateError('Secure pairing required. Open Settings.');
    }
    if (body != null) request.body = body;
    return http.Response.fromStream(await _client.send(request));
  }

  Future<http.Response> _get(Uri uri) => _send('GET', uri);
  Future<http.Response> _post(
    Uri uri, {
    Map<String, String>? headers,
    String? body,
  }) => _send('POST', uri, headers: headers, body: body);

  Future<HealthCheckResult> testHealth(String host) async {
    final sw = Stopwatch()..start();
    try {
      final resp = await _get(_uri(host, '/health')).timeout(_timeout);
      sw.stop();
      if (resp.statusCode == 200) {
        final data = jsonDecode(resp.body) as Map<String, dynamic>;
        final db = data['database'] as Map<String, dynamic>? ?? {};
        final dbOk = db['connected'] == true;
        return HealthCheckResult(
          reachable: true,
          dbConnected: dbOk,
          authenticationRequired: data['authentication_required'] == true,
          latencyMs: sw.elapsedMilliseconds,
          message: dbOk
              ? 'Backend online · ${data['authentication_required'] == true ? 'secure pairing required' : 'private demo'} (${sw.elapsedMilliseconds} ms)'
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
        message: operationError(e, host),
      );
    }
  }

  Future<EmergencyType> fetchAssignedEmergencyType(
    String host,
    String id,
  ) async {
    final response = await _get(_uri(host, '/api/emergency/$id/profile'))
        .timeout(_timeout);
    if (response.statusCode == 409) {
      throw StateError(
        'The server administrator must assign this vehicle an emergency category.',
      );
    }
    final data = _decodeOrThrow(response);
    for (final type in EmergencyType.values) {
      if (data['emergency_id'] == id && data['emergency_type'] == type.apiValue)
        return type;
    }
    throw StateError('The server did not confirm this vehicle category.');
  }

  Future<Map<String, dynamic>> startEmergency({
    required String host,
    required String emergencyId,
    required EmergencyType emergencyType,
    required double latitude,
    required double longitude,
    required double heading,
    required double speedKmh,
    DateTime? observedAt,
    LatLng? destination,
  }) async {
    final resp = await _post(
      _uri(host, '/api/emergency/start'),
      headers: {'Content-Type': 'application/json'},
      body: jsonEncode({
        'emergency_id': emergencyId,
        'emergency_type': emergencyType.apiValue,
        'latitude': latitude,
        'longitude': longitude,
        'heading': heading,
        'speed_kmh': speedKmh,
        if (destination != null)
          'destination': {
            'latitude': destination.latitude,
            'longitude': destination.longitude,
          },
        if (observedAt != null)
          'client_timestamp': observedAt.toUtc().toIso8601String(),
      }),
    ).timeout(_timeout);
    return _decodeOrThrow(resp);
  }

  Future<Map<String, dynamic>> stopEmergency({
    required String host,
    required String emergencyId,
  }) async {
    final resp = await _post(
      _uri(host, '/api/emergency/stop'),
      headers: {'Content-Type': 'application/json'},
      body: jsonEncode({'emergency_id': emergencyId}),
    ).timeout(_timeout);
    return _decodeOrThrow(resp);
  }

  Future<Map<String, dynamic>> pauseEmergency({
    required String host,
    required String emergencyId,
  }) async {
    final resp = await _post(_uri(host, '/api/emergency/$emergencyId/pause'))
        .timeout(_timeout);
    return _decodeOrThrow(resp);
  }

  Future<Map<String, dynamic>> fetchMission({
    required String host,
    required String emergencyId,
  }) async {
    final resp = await _get(_uri(host, '/api/emergency/$emergencyId/corridor'))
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
    String? resumeGeneration,
  }) async {
    final resp = await _post(
      _uri(host, '/api/emergency/$emergencyId/update'),
      headers: {'Content-Type': 'application/json'},
      body: jsonEncode({
        'emergency_type': emergencyType.apiValue,
        'latitude': latitude,
        'longitude': longitude,
        'heading': heading,
        'speed_kmh': speedKmh,
        'client_timestamp': observedAt.toUtc().toIso8601String(),
        if (resumeGeneration != null) 'resume_generation': resumeGeneration,
      }),
    ).timeout(_timeout);
    return _decodeOrThrow(resp);
  }

  Future<Map<String, dynamic>> startSimulation({
    required String host,
    required String emergencyId,
    required EmergencyType emergencyType,
    required double originLat,
    required double originLon,
  }) async {
    final resp = await _post(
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
    ).timeout(_timeout);
    return _decodeOrThrow(resp);
  }

  Future<Map<String, dynamic>> stopSimulation({required String host}) async {
    final resp = await _post(_uri(host, '/api/sim/stop')).timeout(_timeout);
    return _decodeOrThrow(resp);
  }

  Future<Map<String, dynamic>?> fetchMetricsSummary({
    required String host,
  }) async {
    try {
      final resp = await _get(_uri(host, '/api/metrics/summary'))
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
    if (resp.statusCode >= 200 && resp.statusCode < 300) {
      final body = resp.body.isNotEmpty
          ? jsonDecode(resp.body)
          : <String, dynamic>{};
      return body is Map<String, dynamic>
          ? body
          : <String, dynamic>{'data': body};
    }
    final detail = switch (resp.statusCode) {
      401 => 'Access token rejected. Re-pair in Settings.',
      403 => 'Not authorized for this vehicle or operation.',
      _ => 'Request failed.',
    };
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
