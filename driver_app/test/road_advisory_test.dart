import 'package:flutter_test/flutter_test.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:driver_app/services/audio_haptic_service.dart';
import 'package:driver_app/services/place_directory.dart';
import 'package:driver_app/models/road_advisory.dart';
import 'package:driver_app/services/push_notification_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test(
    'offline station lookup on citizen/driver app uses real map records',
    () async {
      final directory = await PlaceDirectory.load();
      expect(
        directory
            .search('Madurai Airport Fire Station')
            .any((p) => p.kind == 'fire_station'),
        isTrue,
      );
      expect(
        directory
            .search('Anna Nagar Police Station')
            .any((p) => p.kind == 'police'),
        isTrue,
      );
    },
  );
  test('Android focus denial suppresses speech, granted focus uses correct type and releases', () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    final spoken = <String>[];
    final focusCalls = <String>[];
    var grant = false;
    messenger.setMockMethodCallHandler(const MethodChannel('flutter_tts'), (
      call,
    ) async {
      if (call.method == 'speak') {
        final arg = call.arguments;
        spoken.add(arg is Map ? arg['text'].toString() : arg.toString());
      }
      return call.method == 'isLanguageAvailable' ? true : 1;
    });
    messenger.setMockMethodCallHandler(const MethodChannel('elms/road_audio'), (
      call,
    ) async {
      focusCalls.add(call.method);
      return call.method == 'acquire' ? grant : null;
    });
    final service = AudioHapticService()..hapticsEnabled = false;
    try {
      await service.triggerForAction('GENERAL_WARNING', vehicleType: 'FIRE');
      expect(spoken, isEmpty);
      grant = true;
      await service.triggerForAction(
        'GENERAL_WARNING',
        vehicleType: 'POLICE',
        direction: 'BEHIND',
      );
      expect(spoken.single, contains('Police vehicle'));
      expect(spoken.single, contains('behind'));
      expect(focusCalls, contains('release'));
      final previous = spoken.length;
      await service.triggerForAction(
        'GENERAL_WARNING',
        deadline: DateTime.now().toUtc().subtract(const Duration(seconds: 1)),
      );
      expect(spoken.length, previous);
    } finally {
      await service.dispose();
      messenger.setMockMethodCallHandler(
        const MethodChannel('flutter_tts'),
        null,
      );
      messenger.setMockMethodCallHandler(
        const MethodChannel('elms/road_audio'),
        null,
      );
      debugDefaultTargetPlatformOverride = null;
    }
  });
  test('ambulance, fire and police names are differentiated across all alert channels', () {
    for (final item in {
      'AMBULANCE': 'Ambulance',
      'FIRE': 'Fire engine',
      'POLICE': 'Police vehicle',
    }.entries) {
      final advisory = RoadAdvisory(
        action: 'MOVE_LEFT_WHEN_SAFE',
        vehicleType: item.key,
        direction: 'BEHIND',
      );
      expect(advisory.headline, contains(item.value.toUpperCase()));
      expect(advisory.spoken('en'), contains(item.value));
      expect(advisory.spoken('en'), contains('approximately behind you'));
      for (final lang in RoadAdvisory.languages.keys) {
        expect(advisory.spoken(lang), isNotEmpty);
      }
      expect(advisory.notificationBody, contains('Give way only when safe'));
      expect(advisory.spoken('en'), isNot(contains('Move left')));
    }
  });
  test('multiple or unknown source never displays a directional command', () {
    const multiple = RoadAdvisory(
      action: 'GENERAL_WARNING',
      vehicleType: 'FIRE',
      direction: 'AHEAD',
      multiple: true,
    );
    expect(multiple.sourceLabel, isEmpty);
    expect(multiple.typeLabel, 'Emergency vehicles');
    expect(multiple.spoken('en'), isNot(contains('ahead')));
    const unknown = RoadAdvisory(
      action: 'MOVE_RIGHT_WHEN_SAFE',
      direction: 'garbage',
    );
    expect(unknown.typeLabel, 'Emergency vehicle');
    expect(unknown.sourceLabel, isEmpty);
    expect(unknown.spoken('en'), isNot(contains('right')));
    expect(const RoadAdvisory(action: 'NO_ALERT').spoken('en'), isEmpty);
  });
  test(
    'notification identifier stable and alert modes respect preferences',
    () {
      expect(
        notificationIdForAlert('ALT-123'),
        notificationIdForAlert('ALT-123'),
      );
      expect(
        notificationIdForAlert('ALT-123'),
        isNot(notificationIdForAlert('ALT-124')),
      );
      final quiet = roadAlertChannel(sound: false, haptic: false);
      expect(quiet.playSound, isFalse);
      expect(quiet.enableVibration, isFalse);
      final audible = roadAlertChannel(sound: true, haptic: true);
      expect(audible.id, isNot(quiet.id));
      expect(audible.playSound, isTrue);
      expect(audible.enableVibration, isTrue);
    },
  );
}
