import 'dart:async';

import 'package:http/http.dart' as http;

/// Give the person a recoverable explanation instead of a raw socket exception.
String connectionHelp(String host) {
  if (host.trim() == '10.0.2.2:8000') {
    return 'Server unavailable. 10.0.2.2 is for Android emulators only. On a phone, open Settings and use your reachable ELMS server or private Wi-Fi backend.';
  }
  return 'ELMS server unavailable. Check internet, the server address and backend status in Settings. No live guidance until connected.';
}

String operationError(Object error, String host) {
  if (error is TimeoutException || error is http.ClientException) {
    return connectionHelp(host);
  }
  // Preserve actionable validation and authorization errors, but not stack traces.
  final msg = error.toString().replaceFirst(
    RegExp(r'^(Bad state|Exception|Invalid argument\(s\)): '),
    '',
  );
  return msg.length > 240 ? '${msg.substring(0, 237)}…' : msg;
}
