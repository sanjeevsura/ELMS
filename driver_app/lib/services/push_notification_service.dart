import 'dart:async';

import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';

import 'audio_haptic_service.dart';

const String elmsCriticalChannelId = 'elms_critical_alerts';
const String elmsCriticalChannelName = 'ELMS Critical Corridor Alerts';

const AndroidNotificationChannel _elmsChannel = AndroidNotificationChannel(
  elmsCriticalChannelId,
  elmsCriticalChannelName,
  description: 'High-priority emergency lane clearance advisories.',
  importance: Importance.max,
  playSound: true,
  enableVibration: true,
);

@pragma('vm:entry-point')
Future<void> elmsFirebaseBackgroundHandler(RemoteMessage message) async {
  try {
    if (Firebase.apps.isEmpty) {
      await Firebase.initializeApp();
    }
  } catch (e) {
    debugPrint('Background Firebase init skipped: $e');
  }

  final data = message.data;
  final action = data['action']?.toString() ?? 'NO_ALERT';
  final emergencyId = data['emergency_id']?.toString() ?? 'AMB001';
  final distM = data['distance_m']?.toString() ?? '--';
  final etaS = data['eta_s']?.toString() ?? '--';

  final plugin = FlutterLocalNotificationsPlugin();
  const initSettings = InitializationSettings(
    android: AndroidInitializationSettings('@mipmap/ic_launcher'),
  );
  await plugin.initialize(initSettings);
  await plugin
      .resolvePlatformSpecificImplementation<AndroidFlutterLocalNotificationsPlugin>()
      ?.createNotificationChannel(_elmsChannel);

  if (action != 'NO_ALERT') {
    await plugin.show(
      emergencyId.hashCode ^ action.hashCode,
      message.notification?.title ?? 'ELMS $emergencyId: ${action.replaceAll('_', ' ')}',
      message.notification?.body ?? 'Dist ${distM}m · ETA ${etaS}s',
      const NotificationDetails(
        android: AndroidNotificationDetails(
          elmsCriticalChannelId,
          elmsCriticalChannelName,
          importance: Importance.max,
          priority: Priority.max,
          enableVibration: true,
          playSound: true,
        ),
      ),
    );

    final audioHaptic = AudioHapticService();
    await audioHaptic.triggerForAction(action);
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
  });

  void dispose();
}

/// Firebase Cloud Messaging + flutter_local_notifications implementation.
class FcmPushNotificationService implements PushNotificationService {
  FcmPushNotificationService({
    FlutterLocalNotificationsPlugin? localNotifications,
  }) : _local = localNotifications ?? FlutterLocalNotificationsPlugin();

  final FlutterLocalNotificationsPlugin _local;
  final StreamController<String> _tokenController = StreamController<String>.broadcast();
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
  Stream<Map<String, dynamic>> get foregroundAlerts => _fgAlertsController.stream;

  @override
  Future<void> initialize() async {
    if (_initialized) return;
    _initialized = true;

    try {
      if (kIsWeb) return;
      const initSettings = InitializationSettings(
        android: AndroidInitializationSettings('@mipmap/ic_launcher'),
      );
      await _local.initialize(initSettings);
      final androidLocal = _local
          .resolvePlatformSpecificImplementation<AndroidFlutterLocalNotificationsPlugin>();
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
        criticalAlert: true,
      );

      _currentToken = await messaging.getToken();
      if (_currentToken != null && _currentToken!.isNotEmpty) {
        _tokenController.add(_currentToken!);
      }

      _tokenRefreshSub = messaging.onTokenRefresh.listen((newToken) {
        _currentToken = newToken;
        _tokenController.add(newToken);
      });

      _fgMessageSub = FirebaseMessaging.onMessage.listen((message) async {
        final data = message.data;
        final action = data['action']?.toString() ?? 'NO_ALERT';
        final emergencyId = data['emergency_id']?.toString() ?? 'AMB001';
        final distM = data['distance_m']?.toString() ?? '--';
        final etaS = data['eta_s']?.toString() ?? '--';

        if (action != 'NO_ALERT') {
          await notify(
            title: message.notification?.title ?? 'ELMS $emergencyId: ${action.replaceAll('_', ' ')}',
            body: message.notification?.body ?? 'Dist ${distM}m · ETA ${etaS}s',
          );
          _fgAlertsController.add(Map<String, dynamic>.from(data));
        }
      });
    } catch (e) {
      debugPrint('Firebase Messaging initialization skipped (check google-services.json): $e');
    }
  }

  @override
  Future<void> notify({
    required String title,
    required String body,
  }) async {
    try {
      await _local.show(
        title.hashCode ^ body.hashCode,
        title,
        body,
        const NotificationDetails(
          android: AndroidNotificationDetails(
            elmsCriticalChannelId,
            elmsCriticalChannelName,
            importance: Importance.max,
            priority: Priority.max,
            enableVibration: true,
            playSound: true,
          ),
        ),
      );
    } catch (e) {
      debugPrint('Heads-up notification skipped: $e');
    }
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
  final StreamController<String> _tokenController = StreamController<String>.broadcast();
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
  }) async {}

  @override
  void dispose() {
    _tokenController.close();
    _fgController.close();
  }
}
