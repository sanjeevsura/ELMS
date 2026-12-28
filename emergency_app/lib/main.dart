import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/material.dart';

import 'core/theme/hud_theme.dart';
import 'screens/emergency_dashboard_screen.dart';
import 'services/emergency_controller.dart';

@pragma('vm:entry-point')
Future<void> elmsEmergencyBackgroundHandler(RemoteMessage message) async {
  try {
    if (Firebase.apps.isEmpty) {
      await Firebase.initializeApp();
    }
  } catch (_) {}
}

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  try {
    if (Firebase.apps.isEmpty) {
      await Firebase.initializeApp();
    }
    FirebaseMessaging.onBackgroundMessage(elmsEmergencyBackgroundHandler);
  } catch (e) {
    debugPrint('Emergency app Firebase init skipped (check google-services.json): $e');
  }
  runApp(const ElmsEmergencyApp());
}

class ElmsEmergencyApp extends StatefulWidget {
  const ElmsEmergencyApp({super.key, this.controller});

  final EmergencyController? controller;

  @override
  State<ElmsEmergencyApp> createState() => _ElmsEmergencyAppState();
}

class _ElmsEmergencyAppState extends State<ElmsEmergencyApp> {
  late final EmergencyController _controller;
  late final bool _ownsController;

  @override
  void initState() {
    super.initState();
    _ownsController = widget.controller == null;
    _controller = widget.controller ?? EmergencyController();
    _controller.initialize();
  }

  @override
  void dispose() {
    if (_ownsController) {
      _controller.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _controller,
      builder: (context, _) {
        return MaterialApp(
          title: 'ELMS Command',
          debugShowCheckedModeBanner: false,
          theme: buildEmergencyHudTheme(lowLight: _controller.lowLightTheme),
          home: EmergencyDashboardScreen(controller: _controller),
        );
      },
    );
  }
}
