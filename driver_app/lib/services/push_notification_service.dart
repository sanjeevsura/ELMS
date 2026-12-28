import 'dart:async';

import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'audio_haptic_service.dart';
import '../models/road_advisory.dart';

/// Reject missing, malformed or expired deadlines before playing any advisory.
DateTime? parseGuidanceDeadline(Object? raw, {DateTime? now}) {
  if (raw is! String) return null;
  final deadline = DateTime.tryParse(raw);
  final current = (now ?? DateTime.now()).toUtc();
  if (deadline == null || !deadline.isUtc || !deadline.isAfter(current)) {
    return null;
  }
  // Fail closed on implausible clock skew. The backend default is 15 seconds;
  // this client-side cap is an additional conservative safeguard.
  if (deadline.difference(current) > const Duration(seconds: 30)) {
    return null;
  }
  return deadline;
}

const String participationPreferenceKey = 'elms_active_participation_id';

/// The session ID is a non-secret generation marker, not an access token.
/// Reload preferences in a background isolate before showing a data-only push.
Future<bool> canPresentPush(Map<String, dynamic> data) async {
  final prefs = await SharedPreferences.getInstance();
  await prefs.reload();
  final secure = (prefs.getString('elms_driver_backend_host') ?? '').startsWith(
    'https://',
  );
  final sessionId = data['participation_id'];
  if (secure || sessionId != null) {
    return sessionId is String &&
        sessionId.isNotEmpty &&
        prefs.getString('elms_pending_leave_id') == null &&
        sessionId == prefs.getString(participationPreferenceKey) &&
        data['vehicle_id'] == prefs.getString('elms_driver_vehicle_id');
  }
  return true; // private legacy demo; deadline checks still apply
}

const String elmsCriticalChannelId = 'elms_critical_alerts';
const String elmsCriticalChannelName = 'ELMS Critical Corridor Alerts';

const AndroidNotificationChannel _elmsChannel = AndroidNotificationChannel(
  elmsCriticalChannelId,
  elmsCriticalChannelName,
  description: 'High-priority emergency vehicle advisories.',
  importance: Importance.max,
  playSound: true,
  enableVibration: true,
);

// Stable across the foreground and Firebase background isolates/processes.
int notificationIdForAlert(String alertId) {
  var hash = 0;
  for (final unit in alertId.codeUnits) {
    hash = ((hash * 31) + unit) & 0x7fffffff;
  }
  return hash;
}

AndroidNotificationChannel roadAlertChannel({
  required bool sound,
  required bool haptic,
}) => AndroidNotificationChannel(
  'elms_road_v17_${sound ? "sound" : "silent"}_${haptic ? "vibrate" : "still"}',
  'ELMS road alerts (${sound ? "sound" : "quiet"}, ${haptic ? "vibration" : "no vibration"})',
  description: 'Emergency vehicle awareness. Respect device audio settings.',
  importance: Importance.high,
  playSound: sound,
  enableVibration: haptic,
);

@pragma('vm:entry-point')
Future<void> elmsFirebaseBackgroundHandler(RemoteMessage message) async {
  try {
    if (Firebase.apps.isEmpty) await Firebase.initializeApp();
    final data = message.data;
    final deadline = parseGuidanceDeadline(data['guidance_valid_until']);
    final id = data['alert_id']?.toString();
    // The legacy private demo has no revocable participation marker. Never
    // present background alerts from this mode.
    if (deadline == null ||
        id == null ||
        id.isEmpty ||
        data['participation_id'] == null ||
        !await canPresentPush(data))
      return;
    final advisory = RoadAdvisory(
      action: data['action']?.toString() ?? 'NO_ALERT',
      vehicleType: data['emergency_type']?.toString() ?? 'UNKNOWN',
      direction: data['source_direction']?.toString() ?? 'UNKNOWN',
      multiple: data['safety_status'] == 'MULTIPLE_EMERGENCIES',
      citizen: data['participant_mode'] == 'CITIZEN',
    );
    if (!advisory.actionable) return;
    final prefs = await SharedPreferences.getInstance();
    await prefs.reload();
    final sound = prefs.getBool(alertSoundPreference) ?? true;
    final haptic = prefs.getBool(alertHapticsPreference) ?? true;
    final language = prefs.getString(alertLanguagePreference) ?? "en";
    final channel = roadAlertChannel(sound: sound, haptic: haptic);
    final plugin = FlutterLocalNotificationsPlugin();
    await plugin.initialize(
      const InitializationSettings(
        android: AndroidInitializationSettings('ic_elms_notification'),
      ),
    );
    await plugin
        .resolvePlatformSpecificImplementation<
          AndroidFlutterLocalNotificationsPlugin
        >()
        ?.createNotificationChannel(channel);
    if (!deadline.isAfter(DateTime.now().toUtc()) ||
        !await canPresentPush(data))
      return;
    final notificationId = notificationIdForAlert(id);
    await plugin.show(
      notificationId,
      'ELMS · ${advisory.typeLabel}',
      language == "en" ? advisory.notificationBody : advisory.spoken(language),
      NotificationDetails(
        android: AndroidNotificationDetails(
          channel.id,
          channel.name,
          importance: Importance.high,
          priority: Priority.high,
          enableVibration: haptic,
          playSound: sound,
          onlyAlertOnce: true,
          timeoutAfter: deadline
              .difference(DateTime.now().toUtc())
              .inMilliseconds
              .clamp(1, 2147483647)
              .toInt(),
        ),
      ),
    );
    if (!await canPresentPush(data)) await plugin.cancel(notificationId);
    // Do not speak from a detached Firebase isolate: Android audio focus may
    // be denied, and an expired utterance could distract a driver. A live
    // opted-in foreground location session can speak via the main engine.
  } catch (e) {
    debugPrint('Background alert unavailable: $e');
  }
}

/// Push notification abstraction for ELMS Driver Co-Pilot.
abstract class PushNotificationService {
  String? get currentToken;
  Stream<String> get tokenStream;
  Stream<Map<String, dynamic>> get foregroundAlerts;

  Future<void> initialize();

  Future<void> notify({
    required String title,
    required String body,
    String? alertId,
    required DateTime validUntil,
    String? participationId,
    String? vehicleId,
  });

  Future<void> clearAlerts();

  void dispose();
}

/// Firebase Cloud Messaging + flutter_local_notifications implementation.
class FcmPushNotificationService implements PushNotificationService {
  FcmPushNotificationService({
    FlutterLocalNotificationsPlugin? localNotifications,
  }) : _local = localNotifications ?? FlutterLocalNotificationsPlugin();

  final FlutterLocalNotificationsPlugin _local;
  final StreamController<String> _tokenController =
      StreamController<String>.broadcast();
  final StreamController<Map<String, dynamic>> _fgAlertsController =
      StreamController<Map<String, dynamic>>.broadcast();
  StreamSubscription<String>? _tokenRefreshSub;
  StreamSubscription<RemoteMessage>? _fgMessageSub;

  String? _currentToken;
  bool _initialized = false;

  @override
  String? get currentToken => _currentToken;

  @override
  Stream<String> get tokenStream => _tokenController.stream;

  @override
  Stream<Map<String, dynamic>> get foregroundAlerts =>
      _fgAlertsController.stream;

  @override
  Future<void> initialize() async {
    if (_initialized) return;
    _initialized = true;

    try {
      const initSettings = InitializationSettings(
        android: AndroidInitializationSettings('ic_elms_notification'),
      );
      await _local.initialize(initSettings);
      final androidLocal = _local
          .resolvePlatformSpecificImplementation<
            AndroidFlutterLocalNotificationsPlugin
          >();
      await androidLocal?.createNotificationChannel(_elmsChannel);
      await androidLocal?.requestNotificationsPermission();
    } catch (e) {
      debugPrint('Local notifications setup skipped: $e');
    }

    try {
      if (Firebase.apps.isEmpty) {
        await Firebase.initializeApp();
      }
      FirebaseMessaging.onBackgroundMessage(elmsFirebaseBackgroundHandler);

      final messaging = FirebaseMessaging.instance;
      await messaging.requestPermission(
        alert: true,
        badge: true,
        sound: true,
        criticalAlert: false,
      );

      _currentToken = await messaging.getToken();
      if (_currentToken != null && _currentToken!.isNotEmpty) {
        _tokenController.add(_currentToken!);
      }

      _tokenRefreshSub = messaging.onTokenRefresh.listen((newToken) {
        _currentToken = newToken;
        _tokenController.add(newToken);
      });

      _fgMessageSub = FirebaseMessaging.onMessage.listen((message) {
        final data = message.data;
        if (parseGuidanceDeadline(data['guidance_valid_until']) == null) return;
        if (data['action'] == 'NO_ALERT') return;
        // Controller verifies the vehicle ID and deduplicates WS/FCM presentation.
        _fgAlertsController.add(Map<String, dynamic>.from(data));
      });
    } catch (e) {
      debugPrint(
        'Firebase Messaging initialization skipped (check google-services.json): $e',
      );
    }
  }

  @override
  Future<void> notify({
    required String title,
    required String body,
    String? alertId,
    required DateTime validUntil,
    String? participationId,
    String? vehicleId,
  }) async {
    final remaining = validUntil
        .difference(DateTime.now().toUtc())
        .inMilliseconds;
    final consent = {
      'participation_id': participationId,
      'vehicle_id': vehicleId,
    };
    if (remaining <= 0 || !await canPresentPush(consent)) return;
    try {
      final channel = roadAlertChannel(sound: false, haptic: false);
      await _local
          .resolvePlatformSpecificImplementation<
            AndroidFlutterLocalNotificationsPlugin
          >()
          ?.createNotificationChannel(channel);
      if (!validUntil.isAfter(DateTime.now().toUtc()) ||
          !await canPresentPush(consent))
        return;
      final notificationId = notificationIdForAlert(alertId ?? '$title:$body');
      await _local.show(
        notificationId,
        title,
        body,
        NotificationDetails(
          android: AndroidNotificationDetails(
            channel.id,
            channel.name,
            importance: Importance.high,
            priority: Priority.high,
            enableVibration: false,
            playSound: false,
            onlyAlertOnce: true,
            timeoutAfter: remaining.clamp(1, 2147483647).toInt(),
          ),
        ),
      );
      if (!await canPresentPush(consent)) await _local.cancel(notificationId);
    } catch (e) {
      debugPrint('Heads-up notification skipped: $e');
    }
  }

  @override
  Future<void> clearAlerts() async {
    try {
      await _local.cancelAll();
    } catch (_) {}
  }

  @override
  void dispose() {
    _tokenRefreshSub?.cancel();
    _fgMessageSub?.cancel();
    _tokenController.close();
    _fgAlertsController.close();
  }
}

class WebSocketPushNotificationService implements PushNotificationService {
  final StreamController<String> _tokenController =
      StreamController<String>.broadcast();
  final StreamController<Map<String, dynamic>> _fgController =
      StreamController<Map<String, dynamic>>.broadcast();

  @override
  String? get currentToken => null;

  @override
  Stream<String> get tokenStream => _tokenController.stream;

  @override
  Stream<Map<String, dynamic>> get foregroundAlerts => _fgController.stream;

  @override
  Future<void> initialize() async {}

  @override
  Future<void> notify({
    required String title,
    required String body,
    String? alertId,
    required DateTime validUntil,
    String? participationId,
    String? vehicleId,
  }) async {}

  @override
  Future<void> clearAlerts() async {}

  @override
  void dispose() {
    _tokenController.close();
    _fgController.close();
  }
}
