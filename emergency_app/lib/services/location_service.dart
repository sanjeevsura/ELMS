import 'dart:async';

import 'package:geolocator/geolocator.dart';
import 'package:flutter/foundation.dart';

import 'fresh_fix_gate.dart';

class DeviceLocationResult {
  const DeviceLocationResult({
    required this.latitude,
    required this.longitude,
    required this.speedKmh,
    required this.heading,
    this.accuracyM,
    required this.observedAt,
  });

  final double latitude;
  final double longitude;
  final double speedKmh;
  final double heading;
  final double? accuracyM;
  final DateTime observedAt;
}

class GpsStatusSnapshot {
  const GpsStatusSnapshot({
    required this.serviceEnabled,
    required this.permissionLabel,
    required this.available,
  });

  final bool serviceEnabled;
  final String permissionLabel;
  final bool available;
}

class EmergencyLocationService {
  StreamSubscription<Position>? _sub;
  Timer? _watchdog;
  int _generation = 0;

  static LocationSettings trackingSettings() {
    if (!kIsWeb && defaultTargetPlatform == TargetPlatform.android) {
      return AndroidSettings(
        accuracy: LocationAccuracy.bestForNavigation,
        distanceFilter: 0,
        intervalDuration: const Duration(seconds: 1),
      );
    }
    return const LocationSettings(
      accuracy: LocationAccuracy.bestForNavigation,
      distanceFilter: 0,
    );
  }

  Future<GpsStatusSnapshot> checkStatus() async {
    try {
      final serviceEnabled = await Geolocator.isLocationServiceEnabled();
      final permission = await Geolocator.checkPermission();
      final label = switch (permission) {
        LocationPermission.always => 'GRANTED (ALWAYS)',
        LocationPermission.whileInUse => 'GRANTED',
        LocationPermission.denied => 'NOT REQUESTED',
        LocationPermission.deniedForever => 'DENIED',
        LocationPermission.unableToDetermine => 'UNKNOWN',
      };
      final available =
          serviceEnabled &&
          (permission == LocationPermission.always ||
              permission == LocationPermission.whileInUse);
      return GpsStatusSnapshot(
        serviceEnabled: serviceEnabled,
        permissionLabel: serviceEnabled ? label : 'GPS OFF',
        available: available,
      );
    } catch (_) {
      return const GpsStatusSnapshot(
        serviceEnabled: false,
        permissionLabel: 'UNAVAILABLE',
        available: false,
      );
    }
  }

  Future<String?> ensurePermissions() async {
    final serviceEnabled = await Geolocator.isLocationServiceEnabled();
    if (!serviceEnabled) {
      return 'Device location services are disabled. Enable GPS in system settings.';
    }

    var permission = await Geolocator.checkPermission();
    if (permission == LocationPermission.denied) {
      permission = await Geolocator.requestPermission();
      if (permission == LocationPermission.denied) {
        return 'Location permission denied.';
      }
    }
    if (permission == LocationPermission.deniedForever) {
      return 'Location permission permanently denied. Enable in app settings.';
    }
    return null;
  }

  Future<DeviceLocationResult?> getCurrentPosition() async {
    final err = await ensurePermissions();
    if (err != null) {
      throw Exception(err);
    }
    final pos = await Geolocator.getCurrentPosition(
      locationSettings: const LocationSettings(
        accuracy: LocationAccuracy.bestForNavigation,
        timeLimit: Duration(seconds: 8),
      ),
    );
    return DeviceLocationResult(
      latitude: pos.latitude,
      longitude: pos.longitude,
      speedKmh: (pos.speed < 0 ? 0.0 : pos.speed) * 3.6,
      heading: pos.heading < 0 ? 0.0 : pos.heading % 360.0,
      accuracyM: pos.accuracy,
      observedAt: pos.timestamp.toUtc(),
    );
  }

  Future<void> startTracking({
    required void Function(DeviceLocationResult) onPosition,
    required void Function(String) onError,
  }) async {
    final generation = _generation + 1;
    await stopTracking();
    if (generation != _generation) return;
    final err = await ensurePermissions();
    if (generation != _generation) return;
    if (err != null) {
      onError(err);
      return;
    }
    final gate = FreshFixGate();
    bool requesting = false;
    final startedAt = DateTime.now().toUtc();

    void deliver(Position pos) {
      if (generation != _generation || !gate.accept(pos.timestamp)) return;
      onPosition(
        DeviceLocationResult(
          latitude: pos.latitude,
          longitude: pos.longitude,
          speedKmh: (pos.speed < 0 ? 0.0 : pos.speed) * 3.6,
          heading: pos.heading < 0 ? 0.0 : pos.heading % 360.0,
          accuracyM: pos.accuracy,
          observedAt: pos.timestamp.toUtc(),
        ),
      );
    }

    void fail(Object error) {
      if (generation != _generation) return;
      unawaited(stopTracking());
      onError('GPS stream error: $error');
    }

    _sub = Geolocator.getPositionStream(locationSettings: trackingSettings())
        .listen(deliver, onError: fail);
    // Some devices suppress callbacks even at zero distance filter. If the
    // stream is quiet, request a fresh position, not a reused cached timestamp.
    _watchdog = Timer.periodic(const Duration(seconds: 3), (_) async {
      if (requesting || generation != _generation) return;
      final last = gate.lastEmission ?? startedAt;
      if (DateTime.now().toUtc().difference(last) < const Duration(seconds: 3))
        return;
      requesting = true;
      try {
        final pos = await Geolocator.getCurrentPosition(
          locationSettings: const LocationSettings(
            accuracy: LocationAccuracy.bestForNavigation,
            timeLimit: Duration(seconds: 5),
          ),
        );
        deliver(pos);
      } on TimeoutException {
        // No observed fix means no update; existing advisory validity expires.
      } catch (e) {
        fail(e);
      } finally {
        requesting = false;
      }
    });
  }

  Future<void> stopTracking() async {
    _generation++;
    _watchdog?.cancel();
    _watchdog = null;
    final existing = _sub;
    _sub = null;
    await existing?.cancel();
  }
}
