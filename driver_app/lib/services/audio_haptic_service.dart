import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_tts/flutter_tts.dart';
import 'package:vibration/vibration.dart';

import '../models/road_advisory.dart';

const alertLanguagePreference = 'elms_driver_alert_language';
const alertSoundPreference = 'elms_driver_sound_enabled';
const alertHapticsPreference = 'elms_driver_haptics_enabled';

class AudioHapticService {
  AudioHapticService({FlutterTts? tts}) : _tts = tts ?? FlutterTts();

  final FlutterTts _tts;
  static const _focus = MethodChannel('elms/road_audio');
  bool _initialized = false;
  int _generation = 0;
  int? _focusToken;
  Timer? _expiry;
  String languageCode = 'en';
  String _spokenLanguage = 'en';
  bool soundEnabled = true;
  bool hapticsEnabled = true;

  bool get _isAndroid =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

  Future<void> initialize() async {
    if (_initialized) return;
    try {
      await _tts.setSpeechRate(0.49);
      await _tts.setPitch(1.0);
      await _tts.setVolume(1.0);
      await _tts.awaitSpeakCompletion(true);
      if (_isAndroid) {
        await _tts.setAudioAttributesForNavigation();
        _focus.setMethodCallHandler((call) async {
          if (call.method == 'focusLost' && call.arguments == _focusToken) {
            await stopGuidance();
          }
        });
      }
      _initialized = true;
    } catch (e) {
      debugPrint('Voice setup unavailable: $e');
    }
  }

  Future<bool> _selectLanguage(String requested) async {
    final locale = RoadAdvisory.locales[requested] ?? 'en-IN';
    final available = await _tts.isLanguageAvailable(locale);
    if (available == true || available == 1) {
      final result = await _tts.setLanguage(locale);
      if (result == 1 || result == true) {
        _spokenLanguage = requested;
        return true;
      }
    }
    final fallback = await _tts.setLanguage('en-US');
    _spokenLanguage = 'en';
    return fallback == 1 || fallback == true;
  }

  bool _fresh(int generation, DateTime deadline) =>
      generation == _generation && deadline.isAfter(DateTime.now().toUtc());

  Future<void> triggerForAction(
    String action, {
    String direction = 'UNKNOWN',
    String vehicleType = 'UNKNOWN',
    bool multiple = false,
    bool citizen = false,
    DateTime? deadline,
  }) async {
    final advisory = RoadAdvisory(
      action: action,
      direction: direction,
      vehicleType: vehicleType,
      multiple: multiple,
      citizen: citizen,
    );
    final expires =
        deadline ?? DateTime.now().toUtc().add(const Duration(seconds: 10));
    if (!advisory.actionable || !expires.isAfter(DateTime.now().toUtc()))
      return;
    final generation = ++_generation;
    await _cancelOutput();
    if (!_fresh(generation, expires)) return;
    _expiry = Timer(expires.difference(DateTime.now().toUtc()), () {
      if (generation == _generation) unawaited(stopGuidance());
    });
    if (hapticsEnabled)
      unawaited(_vibrateAction(advisory, generation, expires));
    if (soundEnabled) {
      await _speak(advisory, languageCode, generation, expires);
    }
  }

  /// Tells the parked user whether the current audio path played a test
  /// utterance. A successful platform call does not prove sound reached a
  /// particular headset, vehicle or wearable.
  Future<bool> preview(
    String language, {
    String vehicleType = "AMBULANCE",
    bool citizen = false,
  }) async {
    final generation = ++_generation;
    await _cancelOutput();
    final expires = DateTime.now().toUtc().add(const Duration(seconds: 12));
    return _speak(
      RoadAdvisory(
        action: 'GENERAL_WARNING',
        vehicleType: vehicleType,
        citizen: citizen,
      ),
      language,
      generation,
      expires,
      preview: true,
    );
  }

  Future<bool> _speak(
    RoadAdvisory advisory,
    String language,
    int generation,
    DateTime expires, {
    bool preview = false,
  }) async {
    try {
      await initialize().timeout(const Duration(seconds: 3));
      if (!_fresh(generation, expires)) return false;
      if (!await _selectLanguage(language).timeout(const Duration(seconds: 3)))
        return false;
      if (!_fresh(generation, expires)) return false;
      if (_isAndroid) {
        // Android must grant transient ducking focus. The TTS plugin itself
        // does not verify whether focus was actually granted.
        final granted = await _focus.invokeMethod<bool>('acquire', generation);
        if (granted != true) return false;
        if (!_fresh(generation, expires)) {
          await _focus.invokeMethod<void>('release', generation);
          return false;
        }
        _focusToken = generation;
      }
      final phrase = advisory.spoken(_spokenLanguage);
      if (phrase.isEmpty) return false;
      final result = await _tts
          .speak(preview ? 'ELMS test. $phrase' : phrase)
          .timeout(expires.difference(DateTime.now().toUtc()));
      return result == 1 || result == true;
    } catch (e) {
      debugPrint('Voice alert not delivered: $e');
      if (generation == _generation) {
        try {
          await _tts.stop();
        } catch (_) {}
      }
      return false;
    } finally {
      if (_isAndroid) {
        try {
          await _focus.invokeMethod<void>('release', generation);
        } catch (_) {}
        if (_focusToken == generation) _focusToken = null;
      }
    }
  }

  Future<void> _vibrateAction(
    RoadAdvisory advisory,
    int generation,
    DateTime expires,
  ) async {
    try {
      if (await Vibration.hasVibrator() != true ||
          !_fresh(generation, expires) ||
          !hapticsEnabled)
        return;
      await Vibration.vibrate(
        pattern: advisory.critical ? [0, 350, 120, 350] : [0, 230, 140, 230],
      );
    } catch (e) {
      debugPrint('Vibration unavailable: $e');
    }
  }

  Future<void> _cancelOutput() async {
    _expiry?.cancel();
    _expiry = null;
    final token = _focusToken;
    _focusToken = null;
    try {
      await _tts.stop();
    } catch (_) {}
    try {
      await Vibration.cancel();
    } catch (_) {}
    if (_isAndroid && token != null) {
      try {
        await _focus.invokeMethod<void>('release', token);
      } catch (_) {}
    }
  }

  Future<void> stopGuidance() async {
    _generation++;
    await _cancelOutput();
  }

  Future<void> dispose() async {
    await stopGuidance();
    if (_isAndroid) _focus.setMethodCallHandler(null);
  }
}
