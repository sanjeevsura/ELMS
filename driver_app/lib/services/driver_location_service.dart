import 'dart:async';

import 'package:geolocator/geolocator.dart';

class DriverLocationSample {
  const DriverLocationSample({
    required this.latitude,
    required this.longitude,
    required this.speedKmh,
    required this.heading,
    required this.observedAt,
  });

  final double latitude;
  final double longitude;
  final double speedKmh;
  final double heading;
  final DateTime observedAt;
}

class DriverLocationService {
  StreamSubscription<Position>? _sub;

  Future<String?> ensurePermissions() async {
    final enabled = await Geolocator.isLocationServiceEnabled();
    if (!enabled) {
      return 'Device GPS is turned off. Enable location services in system settings.';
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

  Future<DriverLocationSample?> getCurrentPosition() async {
    final err = await ensurePermissions();
    if (err != null) {
      throw Exception(err);
    }
    final pos = await Geolocator.getCurrentPosition(
      locationSettings: const LocationSettings(
        accuracy: LocationAccuracy.bestForNavigation,
      ),
    );
    return DriverLocationSample(
      latitude: pos.latitude,
      longitude: pos.longitude,
      speedKmh: (pos.speed < 0 ? 0.0 : pos.speed) * 3.6,
      heading: pos.heading < 0 ? 0.0 : pos.heading % 360.0,
      observedAt: pos.timestamp.toUtc(),
    );
  }

  Future<void> startTracking({
    required void Function(DriverLocationSample) onPosition,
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
            DriverLocationSample(
              latitude: pos.latitude,
              longitude: pos.longitude,
              speedKmh: (pos.speed < 0 ? 0.0 : pos.speed) * 3.6,
              heading: pos.heading < 0 ? 0.0 : pos.heading % 360.0,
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
