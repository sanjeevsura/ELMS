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
  double speechRate = 0.52;
  double speechPitch = 1.0;
  double speechVolume = 1.0;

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
      await _tts.setSpeechRate(speechRate.clamp(0.3, 0.9));
      await _tts.setVolume(speechVolume.clamp(0.0, 1.0));
      await _tts.setPitch(speechPitch.clamp(0.7, 1.4));
      _activeLang = languageCode;
      _initialized = true;
    } catch (e) {
      debugPrint('TTS initialization skipped: $e');
    }
  }

  Future<void> applyVoiceConfig({
    double? rate,
    double? pitch,
    double? volume,
  }) async {
    if (rate != null) speechRate = rate.clamp(0.3, 0.9);
    if (pitch != null) speechPitch = pitch.clamp(0.7, 1.4);
    if (volume != null) speechVolume = volume.clamp(0.0, 1.0);
    _initialized = false;
    await initialize();
  }

  Future<void> speakPhrase(String text) async {
    if (!soundEnabled || text.trim().isEmpty) return;
    try {
      await initialize();
      await _tts.stop();
      await _tts.speak(text);
    } catch (e) {
      debugPrint('TTS speak failed gracefully: $e');
    }
  }

  Future<void> stopSpeaking() async {
    try {
      await _tts.stop();
    } catch (_) {}
  }

  /// Deterministic driver voice assistant parser (no LLM on safety instructions).
  Map<String, dynamic> parseVoiceCommand(
    String rawCommand, {
    required String currentAction,
    required String currentReason,
    required bool wsConnected,
    required double distanceM,
    required double etaSeconds,
  }) {
    final q = rawCommand.trim().toLowerCase();
    if (q.contains('stop voice') || q.contains('mute') || q.contains('quiet')) {
      return {'intent': 'stop_voice', 'reply': 'Voice announcements muted.'};
    }
    if (q.contains('telugu') || q.contains('తెలుగు')) {
      return {'intent': 'change_language', 'lang': 'te', 'reply': 'భాష తెలుగులోకి మార్చబడింది.'};
    }
    if (q.contains('tamil') || q.contains('தமிழ்')) {
      return {'intent': 'change_language', 'lang': 'ta', 'reply': 'மொழி தமிழுக்கு மாற்றப்பட்டது.'};
    }
    if (q.contains('english')) {
      return {'intent': 'change_language', 'lang': 'en', 'reply': 'Language switched to English.'};
    }
    if (q.contains('repeat')) {
      final spoken = ElmsLocalizedPhrases.ttsPhrase(languageCode, currentAction);
      return {
        'intent': 'repeat_advisory',
        'reply': spoken.isNotEmpty
            ? spoken
            : 'No active emergency advisory right now.',
      };
    }
    if (q.contains('why')) {
      return {
        'intent': 'why_advisory',
        'reply': currentAction == 'NO_ALERT'
            ? 'No active advisory is assigned.'
            : '$currentReason Approx ${distanceM.toStringAsFixed(0)} metres away, ETA ${etaSeconds.toStringAsFixed(0)} seconds.',
      };
    }
    if (q.contains('connection') || q.contains('status')) {
      return {
        'intent': 'connection_status',
        'reply': wsConnected
            ? 'Live backend telemetry link is connected.'
            : 'Connection unavailable. Advisories may be delayed or stale.',
      };
    }
    return {
      'intent': 'unknown',
      'reply': 'Try: repeat advisory, why advisory, connection status, or change language.',
    };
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
