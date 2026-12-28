import 'dart:async';

import 'package:geolocator/geolocator.dart';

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
    await stopTracking();
    final err = await ensurePermissions();
    if (err != null) {
      onError(err);
      return;
    }

    _sub =
        Geolocator.getPositionStream(
          locationSettings: const LocationSettings(
            accuracy: LocationAccuracy.bestForNavigation,
            distanceFilter: 2,
          ),
        ).listen((pos) {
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
        }, onError: (Object e) => onError('GPS stream error: $e'));
  }

  Future<void> stopTracking() async {
    await _sub?.cancel();
    _sub = null;
  }
}
