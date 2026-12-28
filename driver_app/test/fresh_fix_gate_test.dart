import 'package:flutter_test/flutter_test.dart';
import 'package:flutter/foundation.dart';
import 'package:geolocator/geolocator.dart';
import 'package:driver_app/services/driver_location_service.dart';
import 'package:driver_app/services/fresh_fix_gate.dart';

void main() {
  test('Stationary locations can emit fresh observations but duplicate timestamps cannot', () {
    final gate = FreshFixGate();
    final start = DateTime.utc(2026, 12, 28, 12);
    expect(gate.accept(start, now: start), isTrue);
    expect(
      gate.accept(start, now: start.add(const Duration(seconds: 3))),
      isFalse,
    );
    expect(
      gate.accept(
        start.add(const Duration(seconds: 3)),
        now: start.add(const Duration(seconds: 3)),
      ),
      isTrue,
    );
    expect(
      gate.accept(
        start.add(const Duration(seconds: 2)),
        now: start.add(const Duration(seconds: 4)),
      ),
      isFalse,
    );
  });
  test('Cached and future fixes fail closed; observation and emission rates are bounded', () {
    final gate = FreshFixGate();
    final now = DateTime.utc(2026, 12, 28, 12);
    expect(
      gate.accept(now.subtract(const Duration(seconds: 11)), now: now),
      isFalse,
    );
    expect(gate.accept(now.add(const Duration(seconds: 3)), now: now), isFalse);
    expect(
      gate.accept(now.subtract(const Duration(seconds: 5)), now: now),
      isTrue,
    );
    expect(
      gate.accept(
        now.subtract(const Duration(seconds: 2)),
        now: now.add(const Duration(milliseconds: 200)),
      ),
      isFalse,
    );
    expect(gate.accept(now, now: now.add(const Duration(seconds: 1))), isTrue);
    expect(
      gate.accept(
        now.add(const Duration(milliseconds: 500)),
        now: now.add(const Duration(seconds: 2)),
      ),
      isFalse,
    );
  });

  test(
    'Android tracking requests stationary fixes with one-second interval',
    () {
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      try {
        final settings = DriverLocationService.trackingSettings();
        expect(settings.distanceFilter, 0);
        expect(
          (DriverLocationService.trackingSettings(
            foregroundSession: true,
          ) as AndroidSettings).foregroundNotificationConfig?.setOngoing,
          isTrue,
        );
        expect(settings, isA<AndroidSettings>());
        expect(
          (settings as AndroidSettings).intervalDuration,
          const Duration(seconds: 1),
        );
      } finally {
        debugDefaultTargetPlatformOverride = null;
      }
    },
  );
}
