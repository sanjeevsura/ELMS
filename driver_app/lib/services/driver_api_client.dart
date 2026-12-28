import 'dart:convert';

import 'package:http/http.dart' as http;

import 'server_endpoint.dart';
import 'connection_help.dart';

class DriverHealthResult {
  const DriverHealthResult({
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

class DriverApiClient {
  DriverApiClient({http.Client? httpClient})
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

  Future<DriverHealthResult> testHealth(String host) async {
    final sw = Stopwatch()..start();
    try {
      final resp = await _get(_uri(host, '/health')).timeout(_timeout);
      sw.stop();
      if (resp.statusCode == 200) {
        final data = jsonDecode(resp.body) as Map<String, dynamic>;
        final db = data['database'] as Map<String, dynamic>? ?? {};
        final dbOk = db['connected'] == true;
        return DriverHealthResult(
          reachable: true,
          dbConnected: dbOk,
          authenticationRequired: data['authentication_required'] == true,
          latencyMs: sw.elapsedMilliseconds,
          message: dbOk
              ? 'Backend online · ${data['authentication_required'] == true ? 'secure pairing required' : 'private demo'} (${sw.elapsedMilliseconds} ms)'
              : 'Backend reachable, MongoDB disconnected',
        );
      }
      return DriverHealthResult(
        reachable: false,
        dbConnected: false,
        latencyMs: sw.elapsedMilliseconds,
        message: 'HTTP ${resp.statusCode}: ${resp.reasonPhrase ?? 'Error'}',
      );
    } catch (e) {
      sw.stop();
      return DriverHealthResult(
        reachable: false,
        dbConnected: false,
        latencyMs: sw.elapsedMilliseconds,
        message: operationError(e, host),
      );
    }
  }

  Future<Map<String, dynamic>> registerVehicle({
    required String host,
    required String vehicleId,
    required double latitude,
    required double longitude,
    required double heading,
    required double speedKmh,
    required bool locationSharing,
    String? fcmToken,
    bool citizenMode = false,
    DateTime? observedAt,
    String? participationId,
  }) async {
    final resp = await _post(
      _uri(host, '/api/vehicles/register'),
      headers: {'Content-Type': 'application/json'},
      body: jsonEncode({
        'vehicle_id': vehicleId,
        'fcm_token': ?fcmToken,
        'latitude': latitude,
        'longitude': longitude,
        'heading': heading,
        'speed_kmh': speedKmh,
        'vehicle_type': citizenMode ? 'PEDESTRIAN_OR_PASSENGER' : 'CAR',
        'participant_mode': citizenMode ? 'CITIZEN' : 'DRIVER',
        if (observedAt != null)
          'client_timestamp': observedAt.toUtc().toIso8601String(),
        'location_sharing': locationSharing,
        if (participationId != null) ...{
          'participation_consent': true,
          'participation_id': participationId,
        },
      }),
    ).timeout(_timeout);
    return _decodeOrThrow(resp);
  }

  Future<Map<String, dynamic>> updateFcmToken({
    required String host,
    required String vehicleId,
    required String fcmToken,
    String? participationId,
  }) async {
    final resp = await _post(
      _uri(host, '/api/vehicles/$vehicleId/fcm-token'),
      headers: {'Content-Type': 'application/json'},
      body: jsonEncode({
        'fcm_token': fcmToken,
        if (participationId != null) 'participation_id': participationId,
      }),
    ).timeout(_timeout);
    return _decodeOrThrow(resp);
  }

  Future<Map<String, dynamic>> updateVehicleLocation({
    required String host,
    required String vehicleId,
    required double latitude,
    required double longitude,
    required double heading,
    required double speedKmh,
    required bool locationSharing,
    DateTime? observedAt,
    String? participationId,
  }) async {
    final resp = await _post(
      _uri(host, '/api/vehicles/$vehicleId/location'),
      headers: {'Content-Type': 'application/json'},
      body: jsonEncode({
        'latitude': latitude,
        'longitude': longitude,
        'heading': heading,
        'speed_kmh': speedKmh,
        'location_sharing': locationSharing,
        if (participationId != null) 'participation_id': participationId,
        if (observedAt != null)
          'client_timestamp': observedAt.toUtc().toIso8601String(),
      }),
    ).timeout(_timeout);
    return _decodeOrThrow(resp);
  }

  Future<Map<String, dynamic>> leaveParticipation({
    required String host,
    required String vehicleId,
    required String participationId,
  }) async {
    final resp = await _post(
      _uri(host, '/api/vehicles/$vehicleId/leave'),
      headers: {'Content-Type': 'application/json'},
      body: jsonEncode({'participation_id': participationId}),
    ).timeout(_timeout);
    return _decodeOrThrow(resp);
  }

  Future<Map<String, dynamic>> fetchAlerts({
    required String host,
    required String vehicleId,
  }) async {
    final resp = await _get(_uri(host, '/api/alerts/$vehicleId'))
        .timeout(_timeout);
    return _decodeOrThrow(resp);
  }

  Future<Map<String, dynamic>> acknowledgeAlert({
    required String host,
    required String vehicleId,
    String? alertId,
    String? emergencyId,
  }) async {
    final resp = await _post(
      _uri(host, '/api/alerts/$vehicleId/acknowledge'),
      headers: {'Content-Type': 'application/json'},
      body: jsonEncode({
        'alert_id': ?alertId,
        'emergency_id': ?emergencyId,
        'client_acknowledged_at': DateTime.now().toUtc().toIso8601String(),
      }),
    ).timeout(_timeout);
    return _decodeOrThrow(resp);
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
      409 => 'Participation ended or changed. Join again.',
      _ => 'Request failed.',
    };
    throw DriverApiException(resp.statusCode, detail);
  }
}

class DriverApiException implements Exception {
  const DriverApiException(this.statusCode, this.message);
  final int statusCode;
  final String message;
  bool get sessionRejected =>
      statusCode == 401 || statusCode == 403 || statusCode == 409;
  @override
  String toString() => 'HTTP $statusCode: $message';
}
