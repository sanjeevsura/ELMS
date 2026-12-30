import 'package:flutter/foundation.dart';
import 'package:flutter_tts/flutter_tts.dart';

enum CommandVoiceIntent {
  startMission,
  stopMission,
  findHospitals,
  showDestination,
  distanceEta,
  connectionStatus,
  changeLanguage,
  stopVoice,
  missionSummary,
  unknown,
}

class VoiceCommandResponse {
  const VoiceCommandResponse({
    required this.intent,
    required this.spokenReply,
    this.requiresConfirmation = false,
    this.languageTarget,
  });

  final CommandVoiceIntent intent;
  final String spokenReply;
  final bool requiresConfirmation;
  final String? languageTarget;
}

class CommandVoiceAssistant {
  CommandVoiceAssistant({FlutterTts? tts}) : _tts = tts ?? FlutterTts();

  final FlutterTts _tts;
  String languageCode = 'en';
  double speechRate = 0.50;
  double pitch = 1.0;
  double volume = 1.0;
  bool muted = false;

  static const Map<String, String> locales = {
    'en': 'en-US',
    'te': 'te-IN',
    'ta': 'ta-IN',
  };

  static const Map<String, String> languageNames = {
    'en': 'English',
    'te': 'తెలుగు (Telugu)',
    'ta': 'தமிழ் (Tamil)',
  };

  Future<void> speak(String text) async {
    if (muted || text.trim().isEmpty) return;
    try {
      final locale = locales[languageCode] ?? 'en-US';
      final avail = await _tts.isLanguageAvailable(locale);
      await _tts.setLanguage((avail == true || avail == 1) ? locale : 'en-US');
      await _tts.setSpeechRate(speechRate.clamp(0.3, 0.9));
      await _tts.setPitch(pitch.clamp(0.7, 1.4));
      await _tts.setVolume(volume.clamp(0.0, 1.0));
      await _tts.stop();
      await _tts.speak(text);
    } catch (e) {
      debugPrint('CommandVoiceAssistant TTS skipped: $e');
    }
  }

  Future<void> stopSpeaking() async {
    try {
      await _tts.stop();
    } catch (_) {}
  }

  Future<void> playSample() async {
    final samples = {
      'en': 'ELMS Command voice guidance ready. Advisory mode active.',
      'te': 'ఈఎల్ఎంఎస్ కమాండ్ వాయిస్ సహాయం సిద్ధంగా ఉంది.',
      'ta': 'ELMS கமாண்ட் குரல் உதவி தயாராக உள்ளது.',
    };
    await speak(samples[languageCode] ?? samples['en']!);
  }

  /// Deterministic command parser: never relies on an LLM for safety or mission control.
  VoiceCommandResponse parseCommand(
    String rawText, {
    required bool missionActive,
    required String vehicleId,
    required bool backendReachable,
    double? destDistanceKm,
    double? destEtaMin,
    String? destinationLabel,
    int? nearbyCount,
    int? obstructingCount,
  }) {
    final q = rawText.trim().toLowerCase();
    if (q.isEmpty) {
      return const VoiceCommandResponse(
        intent: CommandVoiceIntent.unknown,
        spokenReply: 'Please speak or select a command.',
      );
    }

    if (q.contains('stop voice') || q.contains('mute') || q.contains('quiet')) {
      return const VoiceCommandResponse(
        intent: CommandVoiceIntent.stopVoice,
        spokenReply: 'Voice announcements stopped.',
      );
    }
    if (q.contains('telugu') || q.contains('తెలుగు')) {
      return const VoiceCommandResponse(
        intent: CommandVoiceIntent.changeLanguage,
        spokenReply: 'భాష తెలుగులోకి మార్చబడింది.',
        languageTarget: 'te',
      );
    }
    if (q.contains('tamil') || q.contains('தமிழ்')) {
      return const VoiceCommandResponse(
        intent: CommandVoiceIntent.changeLanguage,
        spokenReply: 'மொழி தமிழுக்கு மாற்றப்பட்டது.',
        languageTarget: 'ta',
      );
    }
    if (q.contains('english')) {
      return const VoiceCommandResponse(
        intent: CommandVoiceIntent.changeLanguage,
        spokenReply: 'Language switched to English.',
        languageTarget: 'en',
      );
    }
    if ((q.contains('start') && q.contains('mission')) || q.contains('activate emergency')) {
      return VoiceCommandResponse(
        intent: CommandVoiceIntent.startMission,
        requiresConfirmation: true,
        spokenReply: missionActive
            ? 'Emergency mission for $vehicleId is already active.'
            : 'Confirm activation of emergency mission for $vehicleId.',
      );
    }
    if (q.contains('stop mission') || q.contains('end mission') || q.contains('terminate')) {
      return VoiceCommandResponse(
        intent: CommandVoiceIntent.stopMission,
        requiresConfirmation: true,
        spokenReply: missionActive
            ? 'Confirm stopping emergency mission for $vehicleId.'
            : 'No active mission is currently running.',
      );
    }
    if (q.contains('hospital') || q.contains('nearby') || q.contains('facility')) {
      return const VoiceCommandResponse(
        intent: CommandVoiceIntent.findHospitals,
        spokenReply: 'Showing nearest cached emergency facilities. Verify hospital capacity independently.',
      );
    }
    if (q.contains('eta') || q.contains('how far') || q.contains('distance')) {
      final reply = destDistanceKm != null
          ? 'Destination is ${destDistanceKm.toStringAsFixed(1)} kilometres away, estimated arrival ${destEtaMin?.toStringAsFixed(0) ?? '--'} minutes under current speed assumption.'
          : 'No destination selected; corridor follows current heading.';
      return VoiceCommandResponse(intent: CommandVoiceIntent.distanceEta, spokenReply: reply);
    }
    if (q.contains('destination')) {
      return VoiceCommandResponse(
        intent: CommandVoiceIntent.showDestination,
        spokenReply: destinationLabel != null
            ? 'Current destination: $destinationLabel.'
            : 'No fixed destination set; heading-only prediction.',
      );
    }
    if (q.contains('connection') || q.contains('status') || q.contains('health')) {
      return VoiceCommandResponse(
        intent: CommandVoiceIntent.connectionStatus,
        spokenReply: backendReachable
            ? 'Backend and telemetry link operational for $vehicleId.'
            : 'Backend connection unavailable. Remote drivers will not receive live updates.',
      );
    }
    if (q.contains('summary') || q.contains('report')) {
      return VoiceCommandResponse(
        intent: CommandVoiceIntent.missionSummary,
        spokenReply: missionActive
            ? '$vehicleId mission active. ${nearbyCount ?? 0} nearby participants, ${obstructingCount ?? 0} forward obstructions.'
            : 'No active mission running for $vehicleId.',
      );
    }

    return const VoiceCommandResponse(
      intent: CommandVoiceIntent.unknown,
      spokenReply: 'Command not recognized. Try hospital search, distance, connection status, or change language.',
    );
  }
}
