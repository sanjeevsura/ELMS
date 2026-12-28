import 'dart:async';

import 'package:geolocator/geolocator.dart';
import 'package:flutter/foundation.dart';

import 'fresh_fix_gate.dart';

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
  Timer? _watchdog;
  int _generation = 0;

  bool keepRunningInBackground = false;

  static LocationSettings trackingSettings({bool foregroundSession = false}) {
    if (!kIsWeb && defaultTargetPlatform == TargetPlatform.android) {
      return AndroidSettings(
        accuracy: LocationAccuracy.bestForNavigation,
        distanceFilter: 0,
        intervalDuration: const Duration(seconds: 1),
        foregroundNotificationConfig: foregroundSession
            ? const ForegroundNotificationConfig(
                notificationTitle: "ELMS live location",
                notificationText:
                    "Location sharing is active. Open ELMS to stop.",
                notificationChannelName: "ELMS location session",
                setOngoing: true,
              )
            : null,
      );
    }
    return const LocationSettings(
      accuracy: LocationAccuracy.bestForNavigation,
      distanceFilter: 0,
    );
  }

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
        timeLimit: Duration(seconds: 8),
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
        DriverLocationSample(
          latitude: pos.latitude,
          longitude: pos.longitude,
          speedKmh: (pos.speed < 0 ? 0.0 : pos.speed) * 3.6,
          heading: pos.heading < 0 ? 0.0 : pos.heading % 360.0,
          observedAt: pos.timestamp.toUtc(),
        ),
      );
    }

    void fail(Object error) {
      if (generation != _generation) return;
      unawaited(stopTracking());
      onError('GPS stream error: $error');
    }

    _sub = Geolocator.getPositionStream(
      locationSettings: trackingSettings(
        foregroundSession: keepRunningInBackground,
      ),
    ).listen(deliver, onError: fail);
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
