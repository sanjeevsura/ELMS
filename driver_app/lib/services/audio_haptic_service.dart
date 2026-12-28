import 'package:flutter/foundation.dart';
import 'package:flutter_tts/flutter_tts.dart';
import 'package:vibration/vibration.dart';

import '../widgets/elms_components.dart';

class AudioHapticService {
  AudioHapticService({FlutterTts? tts}) : _tts = tts ?? FlutterTts();

  final FlutterTts _tts;
  bool _initialized = false;
  String _activeLang = 'en';

  bool soundEnabled = true;
  bool hapticsEnabled = true;
  String languageCode = 'en';

  Future<void> initialize() async {
    if (_initialized && _activeLang == languageCode) return;
    try {
      final locale = ElmsLocalizedPhrases.ttsLocales[languageCode] ?? 'en-US';
      final avail = await _tts.isLanguageAvailable(locale);
      if (avail == true || avail == 1) {
        await _tts.setLanguage(locale);
      } else {
        await _tts.setLanguage('en-US');
      }
      await _tts.setSpeechRate(0.52);
      await _tts.setVolume(1.0);
      await _tts.setPitch(1.0);
      _activeLang = languageCode;
      _initialized = true;
    } catch (e) {
      debugPrint('TTS initialization skipped: $e');
    }
  }

  Future<void> triggerForAction(String action) async {
    if (action == 'NO_ALERT') return;

    if (soundEnabled) {
      await _speakAction(action);
    }
    if (hapticsEnabled) {
      await _vibrateAction(action);
    }
  }

  Future<void> previewAlertSample() async {
    await triggerForAction('GENERAL_WARNING');
  }

  Future<void> _speakAction(String action) async {
    var phrase = ElmsLocalizedPhrases.ttsPhrase(languageCode, action);
    if (phrase.isEmpty) {
      phrase = ElmsLocalizedPhrases.ttsPhrase('en', action);
    }
    if (phrase.isEmpty) return;
    try {
      await initialize();
      await _tts.stop();
      await _tts.speak(phrase);
    } catch (e) {
      debugPrint('TTS speak failed gracefully: $e');
    }
  }

  Future<void> _vibrateAction(String action) async {
    try {
      final hasVibrator = await Vibration.hasVibrator();
      if (hasVibrator != true) return;

      switch (action) {
        case 'SLOW_DOWN_AND_KEEP_CLEAR':
          await Vibration.vibrate(pattern: [0, 350, 120, 350, 120, 400]);
        case 'MOVE_LEFT_WHEN_SAFE':
        case 'MOVE_RIGHT_WHEN_SAFE':
          await Vibration.vibrate(pattern: [0, 260, 140, 260]);
        case 'GENERAL_WARNING':
          await Vibration.vibrate(pattern: [0, 220, 150, 220]);
        case 'STAY_IN_LANE':
          await Vibration.vibrate(duration: 180);
      }
    } catch (e) {
      debugPrint('Vibration skipped gracefully: $e');
    }
  }

  Future<void> dispose() async {
    try {
      await _tts.stop();
    } catch (_) {}
  }
}
