import 'dart:async';
import 'dart:convert';

import 'package:web_socket_channel/web_socket_channel.dart';
import 'package:driver_app/services/driver_ws_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:driver_app/services/driver_api_client.dart';
import 'package:driver_app/services/server_endpoint.dart';

class _Sink extends Fake implements WebSocketSink {
  final sent = <String>[];
  @override
  void add(dynamic event) => sent.add(event as String);
  @override
  Future<void> close([int? closeCode, String? closeReason]) async {}
}

class _Socket extends Fake implements WebSocketChannel {
  final inbound = StreamController<dynamic>();
  Future<void>? readyOverride;
  @override
  Future<void> get ready => readyOverride ?? Future<void>.value();
  final output = _Sink();
  @override
  Stream<dynamic> get stream => inbound.stream;
  @override
  WebSocketSink get sink => output;
  @override
  int? closeCode;
}

void main() {
  test('Server timeout explains emulator vs physical phone setup', () async {
    final api = DriverApiClient(
      httpClient: MockClient(
        (_) async => throw TimeoutException('test timeout'),
      ),
    );
    final result = await api.testHealth('10.0.2.2:8000');
    expect(result.reachable, isFalse);
    expect(result.message, contains('Android emulators only'));
    expect(result.message, contains('Settings'));
    expect(result.message, isNot(contains('TimeoutException')));
  });

  test(
    'WebSocket ready failure stays offline without uncaught exception',
    () async {
      final socket = _Socket();
      final ready = Completer<void>();
      socket.readyOverride = ready.future;
      final ws = DriverWsService(connectSocket: (_) => socket);
      final statuses = <DriverWsStatus>[];
      final sub = ws.statusStream.listen(statuses.add);
      ws.connect('10.0.2.2:8000', vehicleId: 'V102');
      ready.completeError(StateError('synthetic connection failure'));
      await Future<void>.delayed(Duration.zero);
      expect(statuses.last, DriverWsStatus.disconnected);
      expect(ws.failure, isNull);
      await sub.cancel();
      ws.dispose();
    },
  );

  test('HTTPS preserved; only local private HTTP demo addresses accepted', () {
    expect(
      ServerEndpoint.normalize('https://elms.example.org/'),
      'https://elms.example.org',
    );
    expect(
      ServerEndpoint.normalize('http://192.168.1.25:8000/'),
      '192.168.1.25:8000',
    );
    expect(ServerEndpoint.normalize('http://example.org'), isNull);
    expect(
      ServerEndpoint.normalize('https://user:password@example.org'),
      isNull,
    );
    expect(
      ServerEndpoint.normalize('https://example.org/?token=secret'),
      isNull,
    );
    expect(ServerEndpoint.normalize('http://172.32.1.1'), isNull);
    expect(
      ServerEndpoint.uri(
        'https://elms.example.org',
        '/ws/driver',
        websocket: true,
      ).scheme,
      'wss',
    );
  });

  test(
    'Credential stays on matching HTTPS origin, no redirects, no query token',
    () async {
      const host = 'https://elms.example.org';
      const token = 'synthetic-test-token-only-0123456789012345';
      final api = DriverApiClient(
        httpClient: MockClient((req) async {
          expect(req.url.scheme, 'https');
          expect(req.url.host, 'elms.example.org');
          expect(req.url.query, isEmpty);
          expect(
            req.headers['Authorization'] ?? req.headers['authorization'],
            'Bearer $token',
          );
          expect(req.followRedirects, isFalse);
          return http.Response('{}', 200);
        }),
      );
      api.setCredential(host, token);
      await api.fetchAlerts(host: host, vehicleId: 'V102');
      expect(
        () => api.setCredential('10.0.2.2:8000', token),
        throwsArgumentError,
      );
      api.setCredential(null, null);
      await expectLater(
        api.fetchAlerts(host: host, vehicleId: 'V102'),
        throwsStateError,
      );
    },
  );

  test(
    'Pairing health does not send credential and detects auth-required flag',
    () async {
      const host = 'https://elms.example.org';
      final api = DriverApiClient(
        httpClient: MockClient((req) async {
          expect(req.url.path, '/health');
          expect(req.headers.containsKey('authorization'), isFalse);
          expect(req.headers.containsKey('Authorization'), isFalse);
          return http.Response(
            '{"authentication_required":true,"database":{"connected":true}}',
            200,
          );
        }),
      );
      final res = await api.testHealth(host);
      expect(res.reachable, isTrue);
      expect(res.authenticationRequired, isTrue);
    },
  );

  test(
    'WSS sends AUTH first and only trusts matching connection acknowledgment',
    () async {
      const token = 'synthetic-test-token-only-0123456789012345';
      const host = 'https://elms.example.org';
      final socket = _Socket();
      final ws = DriverWsService(
        connectSocket: (uri) {
          expect(uri.toString(), 'wss://elms.example.org/ws/driver/V102');
          return socket;
        },
      );
      final statuses = <DriverWsStatus>[];
      final sub = ws.statusStream.listen(statuses.add);
      ws.setCredential(host, token);
      ws.connect(host, vehicleId: 'V102');
      expect(jsonDecode(socket.output.sent.single), {
        'type': 'AUTH',
        'token': token,
      });
      socket.inbound.add(jsonEncode({'event': 'TARGETED_ALERT'}));
      socket.inbound.add(
        jsonEncode({
          'event': 'CONNECTION_ACK',
          'payload': {
            'client_type': 'driver',
            'status': 'CONNECTED',
            'client_id': 'WRONG_ID',
          },
        }),
      );
      await Future<void>.delayed(Duration.zero);
      expect(statuses, isNot(contains(DriverWsStatus.connected)));
      socket.inbound.add(
        jsonEncode({
          'event': 'CONNECTION_ACK',
          'payload': {
            'client_type': 'driver',
            'status': 'CONNECTED',
            'client_id': 'V102',
          },
        }),
      );
      await Future<void>.delayed(Duration.zero);
      expect(statuses.last, DriverWsStatus.connected);
      expect(jsonDecode(socket.output.sent.last)['type'], 'PING');
      socket.closeCode = 1008;
      await socket.inbound.close();
      await Future<void>.delayed(Duration.zero);
      expect(statuses.last, DriverWsStatus.disconnected);
      expect(ws.failure, contains('Access denied'));
      await sub.cancel();
      ws.dispose();
    },
  );
}
