import 'package:flutter/material.dart';

import 'screens/driver_dashboard_screen.dart';
import 'services/driver_controller.dart';
import 'theme/driver_hud_theme.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const ElmsDriverApp());
}

class ElmsDriverApp extends StatefulWidget {
  const ElmsDriverApp({super.key, this.controller});

  final DriverController? controller;

  @override
  State<ElmsDriverApp> createState() => _ElmsDriverAppState();
}

class _ElmsDriverAppState extends State<ElmsDriverApp> {
  late final DriverController _controller;
  late final bool _ownsController;

  @override
  void initState() {
    super.initState();
    _ownsController = widget.controller == null;
    _controller = widget.controller ?? DriverController();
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
    return MaterialApp(
      title: 'ELMS Driver Co-Pilot',
      debugShowCheckedModeBanner: false,
      theme: buildDriverHudTheme(),
      home: DriverDashboardScreen(controller: _controller),
    );
  }
}
