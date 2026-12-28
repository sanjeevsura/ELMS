import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:web_socket_channel/web_socket_channel.dart';

import 'server_endpoint.dart';

enum WsConnectionStatus { disconnected, connecting, connected }

class EmergencyWsService {
  EmergencyWsService({WebSocketChannel Function(Uri)? connectSocket})
    : _connectSocket = connectSocket ?? WebSocketChannel.connect;
  final WebSocketChannel Function(Uri) _connectSocket;
  String? _credentialHost;
  String? _credential;
  bool _acknowledged = false;
  Timer? _ackTimer;
  String? _failure;
  String? get failure => _failure;

  void setCredential(String? host, String? token) {
    _credentialHost = host;
    _credential = token;
  }

  WebSocketChannel? _channel;
  StreamSubscription<dynamic>? _sub;
  Timer? _pingTimer;
  Timer? _reconnectTimer;
  DateTime? _pingSentAt;
  DateTime? _lastPongAt;
  bool _shouldReconnect = false;
  int _backoffSeconds = 1;
  String? _currentHost;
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

  void connect(String host, {String vehicleId = 'AMB001'}) {
    _reconnectTimer?.cancel();
    _failure = null;
    _currentHost = host;
    _vehicleId = vehicleId;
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
      final uri = ServerEndpoint.uri(
        host,
        '/ws/emergency/$_vehicleId',
        websocket: true,
      );
      if (uri.scheme == 'wss' &&
          (_credentialHost != host ||
              _credential == null ||
              !ServerEndpoint.validToken(_credential!))) {
        _failure = 'Secure pairing required. Open Settings.';
        _shouldReconnect = false;
        _scheduleReconnect();
        return;
      }
      final channel = _connectSocket(uri);
      _channel = channel;
      // web_socket_channel reports some connection failures on ready as well
      // as the stream. Handle both paths so offline startup cannot surface an
      // uncaught asynchronous exception. Never discard credentials for a
      // transport-only failure.
      unawaited(
        channel.ready.then<void>(
          (_) {},
          onError: (Object _, StackTrace __) {
            if (identical(_channel, channel)) _scheduleReconnect();
          },
        ),
      );
      _sub = _channel!.stream.listen(
        (raw) {
          if (identical(_channel, channel)) _handleMessage(raw);
        },
        onError: (_) {
          if (identical(_channel, channel)) _scheduleReconnect();
        },
        onDone: () {
          if (!identical(_channel, channel)) return;
          if (channel.closeCode == 1008) {
            _failure = 'Access denied. Check vehicle ID and token in Settings.';
            _shouldReconnect = false;
          }
          _scheduleReconnect();
        },
        cancelOnError: true,
      );

      if (uri.scheme == 'wss') {
        _channel!.sink.add(jsonEncode({'type': 'AUTH', 'token': _credential}));
      }
      _ackTimer = Timer(const Duration(seconds: 7), _scheduleReconnect);
    } catch (_) {
      _scheduleReconnect();
    }
  }

  void _handleMessage(dynamic raw) {
    try {
      final decoded = jsonDecode(raw as String);
      if (decoded is! Map<String, dynamic>) return;
      final event = decoded['event'] as String?;
      if (event == 'CONNECTION_ACK') {
        final payload = decoded['payload'];
        if (payload is! Map ||
            payload['client_id'] != _vehicleId ||
            payload['client_type'] != 'emergency' ||
            payload['status'] != 'CONNECTED')
          return;
        _ackTimer?.cancel();
        _acknowledged = true;
        _lastPongAt = DateTime.now();
        _backoffSeconds = 1;
        _statusController.add(WsConnectionStatus.connected);
        _sendPing();
        _pingTimer?.cancel();
        _pingTimer = Timer.periodic(
          const Duration(seconds: 4),
          (_) => _sendPing(),
        );
        return;
      }
      if (!_acknowledged) return;
      if (event == 'PONG') {
        _lastPongAt = DateTime.now();
        if (_pingSentAt != null) {
          final ms = DateTime.now().difference(_pingSentAt!).inMilliseconds;
          _latencyController.add(ms < 1 ? 1 : ms);
        }
        return;
      }
      _eventsController.add(decoded);
    } catch (_) {}
  }

  void _sendPing() {
    if (_channel == null || !_acknowledged) return;
    final lastPong = _lastPongAt;
    if (lastPong != null &&
        DateTime.now().difference(lastPong) > const Duration(seconds: 12)) {
      _scheduleReconnect();
      return;
    }
    try {
      _pingSentAt = DateTime.now();
      _channel!.sink.add(
        jsonEncode({
          'type': 'PING',
          'client_timestamp': _pingSentAt!.toUtc().toIso8601String(),
        }),
      );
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
    _ackTimer?.cancel();
    _acknowledged = false;
    _lastPongAt = null;
    _pingSentAt = null;
    _pingTimer?.cancel();
    _pingTimer = null;
    final channel = _channel;
    _channel = null;
    _sub?.cancel();
    _sub = null;
    try {
      channel?.sink.close().then<void>(
        (_) {},
        onError: (Object _, StackTrace __) {},
      );
    } catch (_) {}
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
    _credential = null;
    _eventsController.close();
    _statusController.close();
    _latencyController.close();
  }
}
