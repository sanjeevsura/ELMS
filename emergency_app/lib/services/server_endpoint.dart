/// Local demo transport is restricted to loopback/private IPv4 hosts.
/// HTTPS is mandatory for credentials; URL paths and embedded secrets are rejected.
class ServerEndpoint {
  static String? normalize(String raw) {
    final value = raw.trim();
    if (value.isEmpty || RegExp(r'\s').hasMatch(value)) return null;
    try {
      final uri = Uri.parse(value.contains('://') ? value : 'http://$value');
      if (!['http', 'https'].contains(uri.scheme) ||
          uri.host.isEmpty ||
          uri.userInfo.isNotEmpty ||
          uri.hasQuery ||
          uri.hasFragment ||
          (uri.path.isNotEmpty && uri.path != '/') ||
          uri.port < 1 ||
          uri.port > 65535)
        return null;
      if (uri.scheme == 'http' && !_privateHost(uri.host)) return null;
      return uri.scheme == 'https' ? 'https://${uri.authority}' : uri.authority;
    } catch (_) {
      return null;
    }
  }

  static bool _privateHost(String host) {
    if (host == 'localhost' || host == '::1') return true;
    final parts = host.split('.').map(int.tryParse).toList();
    if (parts.length != 4 || parts.any((p) => p == null || p < 0 || p > 255)) {
      return false;
    }
    return parts[0] == 10 ||
        parts[0] == 127 ||
        (parts[0] == 192 && parts[1] == 168) ||
        (parts[0] == 172 && parts[1]! >= 16 && parts[1]! <= 31);
  }

  static bool isSecure(String host) => host.startsWith('https://');

  static Uri uri(String host, String path, {bool websocket = false}) {
    final normalized = normalize(host);
    if (normalized == null) throw ArgumentError('Invalid ELMS server address.');
    final secure = isSecure(normalized);
    final base = Uri.parse(secure ? normalized : 'http://$normalized');
    return base.replace(
      scheme: websocket ? (secure ? 'wss' : 'ws') : base.scheme,
      path: path,
    );
  }

  static bool validToken(String token) =>
      token.length >= 32 &&
      token.length <= 512 &&
      RegExp(r'^[!-~]+$').hasMatch(token);

  static bool validId(String id) =>
      RegExp(r'^[A-Za-z0-9_-]{1,64}$').hasMatch(id);
}
