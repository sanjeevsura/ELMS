import 'dart:convert';

import 'package:http/http.dart' as http;

class DriverHealthResult {
  const DriverHealthResult({
    required this.reachable,
    required this.dbConnected,
    required this.latencyMs,
    required this.message,
  });

  final bool reachable;
  final bool dbConnected;
  final int latencyMs;
  final String message;
}

class DriverApiClient {
  DriverApiClient({http.Client? httpClient}) : _client = httpClient ?? http.Client();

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
    required String vehicleId,
  }) async {
    try {
      final resp = await _client
          .post(
            _uri(host, '/api/auth/session'),
            headers: const {'Content-Type': 'application/json'},
            body: jsonEncode({'subject_id': vehicleId, 'role': 'driver'}),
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

  Future<DriverHealthResult> testHealth(String host) async {
    final sw = Stopwatch()..start();
    try {
      final resp = await _client.get(_uri(host, '/health')).timeout(_timeout);
      sw.stop();
      if (resp.statusCode == 200 || resp.statusCode == 503) {
        final data = jsonDecode(resp.body) as Map<String, dynamic>;
        final db = data['database'] as Map<String, dynamic>? ?? {};
        final dbOk = db['connected'] == true;
        return DriverHealthResult(
          reachable: true,
          dbConnected: dbOk,
          latencyMs: sw.elapsedMilliseconds,
          message: dbOk
              ? 'Backend & MongoDB online (${sw.elapsedMilliseconds} ms)'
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
        message: 'Unreachable: $e',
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
  }) async {
    final resp = await _client
        .post(
          _uri(host, '/api/vehicles/register'),
          headers: _headers(),
          body: jsonEncode({
            'vehicle_id': vehicleId,
            'fcm_token': ?fcmToken,
            'latitude': latitude,
            'longitude': longitude,
            'heading': heading,
            'speed_kmh': speedKmh,
            'vehicle_type': 'CAR',
            'location_sharing': locationSharing,
          }),
        )
        .timeout(_timeout);
    return _decodeOrThrow(resp);
  }

  Future<Map<String, dynamic>> updateFcmToken({
    required String host,
    required String vehicleId,
    required String fcmToken,
  }) async {
    final resp = await _client
        .post(
          _uri(host, '/api/vehicles/$vehicleId/fcm-token'),
          headers: _headers(),
          body: jsonEncode({'fcm_token': fcmToken}),
        )
        .timeout(_timeout);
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
  }) async {
    final resp = await _client
        .post(
          _uri(host, '/api/vehicles/$vehicleId/location'),
          headers: _headers(),
          body: jsonEncode({
            'latitude': latitude,
            'longitude': longitude,
            'heading': heading,
            'speed_kmh': speedKmh,
            'location_sharing': locationSharing,
            'client_timestamp': DateTime.now().toUtc().toIso8601String(),
          }),
        )
        .timeout(_timeout);
    return _decodeOrThrow(resp);
  }

  Future<Map<String, dynamic>> updateConsent({
    required String host,
    required String vehicleId,
    required bool locationSharing,
    required bool withdrawCompletely,
  }) async {
    final resp = await _client
        .post(
          _uri(host, '/api/vehicles/$vehicleId/consent'),
          headers: _headers(),
          body: jsonEncode({
            'location_sharing': locationSharing,
            'notifications_enabled': true,
            'analytics_consent': !withdrawCompletely,
            'withdraw_completely': withdrawCompletely,
          }),
        )
        .timeout(_timeout);
    return _decodeOrThrow(resp);
  }

  Future<List<Map<String, dynamic>>> fetchConsentHistory({
    required String host,
    required String vehicleId,
  }) async {
    try {
      final resp = await _client
          .get(_uri(host, '/api/vehicles/$vehicleId/consent/history'), headers: _headers(json: false))
          .timeout(_timeout);
      if (resp.statusCode == 200) {
        final data = jsonDecode(resp.body) as Map<String, dynamic>;
        final items = data['events'] as List<dynamic>? ?? const [];
        return items.whereType<Map<String, dynamic>>().toList();
      }
    } catch (_) {}
    return const [];
  }

  Future<Map<String, dynamic>> fetchAlerts({
    required String host,
    required String vehicleId,
  }) async {
    final resp = await _client
        .get(_uri(host, '/api/alerts/$vehicleId'), headers: _headers(json: false))
        .timeout(_timeout);
    return _decodeOrThrow(resp);
  }

  Future<void> confirmAlertReceipt({
    required String host,
    required String vehicleId,
    String? alertId,
    String? emergencyId,
    String status = 'DISPLAYED',
    String channel = 'ws',
  }) async {
    try {
      await _client
          .post(
            _uri(host, '/api/alerts/$vehicleId/receipt'),
            headers: _headers(),
            body: jsonEncode({
              'alert_id': ?alertId,
              'emergency_id': ?emergencyId,
              'status': status,
              'channel': channel,
              'client_received_at': DateTime.now().toUtc().toIso8601String(),
              'client_displayed_at': DateTime.now().toUtc().toIso8601String(),
            }),
          )
          .timeout(_timeout);
    } catch (_) {}
  }

  Future<Map<String, dynamic>> acknowledgeAlert({
    required String host,
    required String vehicleId,
    String? alertId,
    String? emergencyId,
  }) async {
    final resp = await _client
        .post(
          _uri(host, '/api/alerts/$vehicleId/acknowledge'),
          headers: _headers(),
          body: jsonEncode({
            'alert_id': ?alertId,
            'emergency_id': ?emergencyId,
            'client_acknowledged_at': DateTime.now().toUtc().toIso8601String(),
          }),
        )
        .timeout(_timeout);
    return _decodeOrThrow(resp);
  }

  Map<String, dynamic> _decodeOrThrow(http.Response resp) {
    final body = resp.body.isNotEmpty ? jsonDecode(resp.body) : <String, dynamic>{};
    if (resp.statusCode >= 200 && resp.statusCode < 300) {
      return body is Map<String, dynamic> ? body : <String, dynamic>{'data': body};
    }
    final detail = body is Map<String, dynamic> ? (body['detail'] ?? resp.body) : resp.body;
    throw Exception('HTTP ${resp.statusCode}: $detail');
  }
}
