import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:web_socket_channel/web_socket_channel.dart';

enum WsConnectionStatus { disconnected, connecting, connected }

class EmergencyWsService {
  WebSocketChannel? _channel;
  StreamSubscription<dynamic>? _sub;
  Timer? _pingTimer;
  Timer? _reconnectTimer;
  DateTime? _pingSentAt;
  bool _shouldReconnect = false;
  int _backoffSeconds = 1;
  String? _currentHost;
  String? _authToken;
  String _vehicleId = 'AMB001';

  final StreamController<Map<String, dynamic>> _eventsController =
      StreamController<Map<String, dynamic>>.broadcast();
  final StreamController<WsConnectionStatus> _statusController =
      StreamController<WsConnectionStatus>.broadcast();
  final StreamController<int?> _latencyController =
      StreamController<int?>.broadcast();

  Stream<Map<String, dynamic>> get events => _eventsController.stream;
  Stream<WsConnectionStatus> get statusStream => _statusController.stream;
  Stream<int?> get latencyStream => _latencyController.stream;

  void connect(String host, {String vehicleId = 'AMB001', String? authToken}) {
    _currentHost = host;
    _vehicleId = vehicleId;
    _authToken = authToken;
    _shouldReconnect = true;
    _backoffSeconds = 1;
    _openSocket();
  }

  void _openSocket() {
    _cleanupSocketOnly();
    final host = _currentHost;
    if (host == null || host.isEmpty) return;

    _statusController.add(WsConnectionStatus.connecting);
    try {
      final query = (_authToken != null && _authToken!.isNotEmpty)
          ? '?token=${Uri.encodeQueryComponent(_authToken!)}'
          : '';
      final uri = Uri.parse('ws://$host/ws/emergency/$_vehicleId$query');
      _channel = WebSocketChannel.connect(uri);
      _sub = _channel!.stream.listen(
        (raw) {
          _backoffSeconds = 1;
          _statusController.add(WsConnectionStatus.connected);
          _handleMessage(raw);
        },
        onError: (_) => _scheduleReconnect(),
        onDone: () => _scheduleReconnect(),
        cancelOnError: true,
      );

      _sendPing();
      _pingTimer = Timer.periodic(const Duration(seconds: 4), (_) => _sendPing());
    } catch (_) {
      _scheduleReconnect();
    }
  }

  void _handleMessage(dynamic raw) {
    try {
      final decoded = jsonDecode(raw as String);
      if (decoded is! Map<String, dynamic>) return;
      final event = decoded['event'] as String?;
      if (event == 'PONG') {
        if (_pingSentAt != null) {
          final ms = DateTime.now().difference(_pingSentAt!).inMilliseconds;
          _latencyController.add(ms < 1 ? 1 : ms);
        }
        return;
      }
      if (event == 'CONNECTION_ACK') {
        _statusController.add(WsConnectionStatus.connected);
        return;
      }
      _eventsController.add(decoded);
    } catch (_) {}
  }

  void _sendPing() {
    if (_channel == null) return;
    try {
      _pingSentAt = DateTime.now();
      _channel!.sink.add(jsonEncode({
        'type': 'PING',
        'client_timestamp': _pingSentAt!.toUtc().toIso8601String(),
      }));
    } catch (_) {}
  }

  void _scheduleReconnect() {
    _cleanupSocketOnly();
    _statusController.add(WsConnectionStatus.disconnected);
    _latencyController.add(null);
    if (!_shouldReconnect) return;

    _reconnectTimer?.cancel();
    final delay = _backoffSeconds;
    _backoffSeconds = min(_backoffSeconds * 2, 16);
    _reconnectTimer = Timer(Duration(seconds: delay), _openSocket);
  }

  void _cleanupSocketOnly() {
    _pingTimer?.cancel();
    _pingTimer = null;
    _sub?.cancel();
    _sub = null;
    try {
      _channel?.sink.close();
    } catch (_) {}
    _channel = null;
  }

  void disconnect() {
    _shouldReconnect = false;
    _reconnectTimer?.cancel();
    _reconnectTimer = null;
    _cleanupSocketOnly();
    _statusController.add(WsConnectionStatus.disconnected);
    _latencyController.add(null);
  }

  void dispose() {
    disconnect();
    _eventsController.close();
    _statusController.close();
    _latencyController.close();
  }
}
