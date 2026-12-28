import 'package:flutter/material.dart';

import '../core/theme/hud_theme.dart';
import '../models/elms_models.dart';
import '../services/emergency_controller.dart';
import 'readiness_hub_screen.dart';

class SettingsScreen extends StatefulWidget {
  const SettingsScreen({
    super.key,
    required this.controller,
  });

  final EmergencyController controller;

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  late final TextEditingController _hostController;
  late final TextEditingController _unitController;
  bool _testing = false;
  HealthCheckResult? _testResult;
  String? _validationError;

  @override
  void initState() {
    super.initState();
    _hostController = TextEditingController(text: widget.controller.backendHost);
    _unitController = TextEditingController(text: widget.controller.corridor.emergencyId);
    widget.controller.refreshGpsStatus();
  }

  @override
  void dispose() {
    _hostController.dispose();
    _unitController.dispose();
    super.dispose();
  }

  Future<void> _runTest() async {
    setState(() {
      _testing = true;
      _validationError = null;
    });
    final res = await widget.controller.testBackendConnection(_hostController.text);
    if (!mounted) return;
    setState(() {
      _testing = false;
      _testResult = res;
    });
  }

  Future<void> _saveHost() async {
    try {
      if (!widget.controller.corridor.active) {
        await widget.controller.setUnitVehicleId(_unitController.text);
      }
      await widget.controller.updateBackendHost(_hostController.text);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Settings saved & reconnecting WebSocket.'),
          duration: Duration(seconds: 2),
        ),
      );
      Navigator.of(context).pop();
    } catch (e) {
      setState(() => _validationError = e.toString());
    }
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: widget.controller,
      builder: (context, _) {
        final p = ElmsPalette.of(context);
        final ctrl = widget.controller;
        final gps = ctrl.gpsStatus;

        return Scaffold(
          backgroundColor: p.background,
          appBar: AppBar(
            backgroundColor: p.surface,
            foregroundColor: p.textPrimary,
            elevation: 0,
            title: const Text(
              'ELMS Command Settings',
              style: TextStyle(fontSize: 17, fontWeight: FontWeight.w800),
            ),
          ),
          body: SafeArea(
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  _SettingsCard(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            Text(
                              'REGISTERED VEHICLE ID',
                              style: TextStyle(color: p.textSecondary, fontSize: 10.5, fontWeight: FontWeight.w700),
                            ),
                            Container(
                              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                              decoration: BoxDecoration(
                                color: p.surfaceSubtle,
                                borderRadius: BorderRadius.circular(999),
                                border: Border.all(color: p.border),
                              ),
                              child: Text(
                                ctrl.corridor.active ? 'LOCKED (ACTIVE)' : 'UNIT ID',
                                style: TextStyle(color: p.textSecondary, fontSize: 10, fontWeight: FontWeight.w700),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 8),
                        TextField(
                          controller: _unitController,
                          enabled: !ctrl.corridor.active,
                          style: TextStyle(
                            color: p.textPrimary,
                            fontSize: 16,
                            fontWeight: FontWeight.w800,
                            fontFeatures: const [FontFeature.tabularFigures()],
                          ),
                          decoration: InputDecoration(
                            hintText: 'AMB001',
                            filled: true,
                            fillColor: p.background,
                            border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
                          ),
                        ),
                      ],
                    ),
                  ),

                  const SizedBox(height: 14),

                  _SettingsCard(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Backend & Telemetry Link',
                          style: TextStyle(color: p.textPrimary, fontSize: 14.5, fontWeight: FontWeight.w800),
                        ),
                        const SizedBox(height: 4),
                        Text(
                          'Use 10.0.2.2:8000 for Android emulator or computer LAN IP for physical devices.',
                          style: TextStyle(color: p.textSecondary, fontSize: 12),
                        ),
                        const SizedBox(height: 12),
                        TextField(
                          controller: _hostController,
                          style: TextStyle(
                            color: p.textPrimary,
                            fontSize: 14,
                            fontWeight: FontWeight.w700,
                            fontFeatures: const [FontFeature.tabularFigures()],
                          ),
                          decoration: InputDecoration(
                            labelText: 'BACKEND HOST ADDRESS',
                            hintText: '10.0.2.2:8000',
                            errorText: _validationError,
                            filled: true,
                            fillColor: p.background,
                            border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
                          ),
                        ),
                        const SizedBox(height: 8),
                        Wrap(
                          spacing: 8,
                          children: [
                            ActionChip(
                              label: const Text('Emulator (10.0.2.2:8000)', style: TextStyle(fontSize: 11)),
                              onPressed: () => _hostController.text = '10.0.2.2:8000',
                            ),
                            ActionChip(
                              label: const Text('Localhost (127.0.0.1:8000)', style: TextStyle(fontSize: 11)),
                              onPressed: () => _hostController.text = '127.0.0.1:8000',
                            ),
                          ],
                        ),
                        if (_testResult != null) ...[
                          const SizedBox(height: 10),
                          Container(
                            padding: const EdgeInsets.all(10),
                            decoration: BoxDecoration(
                              color: (_testResult!.reachable && _testResult!.dbConnected
                                  ? p.softMint
                                  : p.redContainer),
                              borderRadius: BorderRadius.circular(8),
                              border: Border.all(
                                color: (_testResult!.reachable && _testResult!.dbConnected ? p.emerald : p.red)
                                    .withValues(alpha: 0.45),
                              ),
                            ),
                            child: Row(
                              children: [
                                Icon(
                                  _testResult!.reachable ? Icons.check_circle_outline : Icons.error_outline,
                                  size: 18,
                                  color: _testResult!.reachable && _testResult!.dbConnected ? p.emerald : p.red,
                                ),
                                const SizedBox(width: 8),
                                Expanded(
                                  child: Text(
                                    _testResult!.message,
                                    style: TextStyle(color: p.textPrimary, fontSize: 12),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ],
                        const SizedBox(height: 12),
                        Row(
                          children: [
                            Expanded(
                              child: OutlinedButton(
                                style: OutlinedButton.styleFrom(
                                  minimumSize: const Size(0, 48),
                                  foregroundColor: p.teal,
                                  side: BorderSide(color: p.teal),
                                ),
                                onPressed: _testing ? null : _runTest,
                                child: _testing
                                    ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
                                    : const Text('TEST CONNECTION', style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w800)),
                              ),
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: ElevatedButton(
                                style: ElevatedButton.styleFrom(
                                  minimumSize: const Size(0, 48),
                                  backgroundColor: p.emerald,
                                  foregroundColor: Colors.white,
                                ),
                                onPressed: _saveHost,
                                child: const Text('SAVE & CONNECT', style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w800)),
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),

                  const SizedBox(height: 14),

                  _SettingsCard(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Appearance & Accessibility',
                          style: TextStyle(color: p.textPrimary, fontSize: 14.5, fontWeight: FontWeight.w800),
                        ),
                        SwitchListTile(
                          contentPadding: EdgeInsets.zero,
                          title: Text('Low-Light Sage Theme', style: TextStyle(color: p.textPrimary, fontSize: 13.5, fontWeight: FontWeight.w600)),
                          subtitle: Text('Subdued olive-charcoal for night shifts', style: TextStyle(color: p.textSecondary, fontSize: 11.5)),
                          value: ctrl.lowLightTheme,
                          activeTrackColor: p.teal,
                          onChanged: ctrl.setThemeLowLight,
                        ),
                        SwitchListTile(
                          contentPadding: EdgeInsets.zero,
                          title: Text('Reduced Motion', style: TextStyle(color: p.textPrimary, fontSize: 13.5, fontWeight: FontWeight.w600)),
                          subtitle: Text('Minimize transition animations', style: TextStyle(color: p.textSecondary, fontSize: 11.5)),
                          value: ctrl.reducedMotion,
                          activeTrackColor: p.teal,
                          onChanged: ctrl.setReducedMotion,
                        ),
                      ],
                    ),
                  ),

                  const SizedBox(height: 14),

                  _SettingsCard(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            Text(
                              'GPS & Readiness Diagnostics',
                              style: TextStyle(color: p.textPrimary, fontSize: 14.5, fontWeight: FontWeight.w800),
                            ),
                            IconButton(
                              constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
                              icon: Icon(Icons.refresh, color: p.textSecondary),
                              onPressed: ctrl.refreshReadiness,
                            ),
                          ],
                        ),
                        Text(
                          'GPS Permission: ${gps.permissionLabel} · Accuracy: ${ctrl.gpsAccuracyM != null ? '+/- ${ctrl.gpsAccuracyM!.toStringAsFixed(1)} m' : 'UNAVAILABLE'}',
                          style: TextStyle(color: p.textSecondary, fontSize: 12),
                        ),
                        const SizedBox(height: 10),
                        SizedBox(
                          width: double.infinity,
                          height: 48,
                          child: OutlinedButton.icon(
                            style: OutlinedButton.styleFrom(foregroundColor: p.teal, side: BorderSide(color: p.teal)),
                            onPressed: () {
                              Navigator.of(context).push(
                                MaterialPageRoute<void>(builder: (_) => ReadinessHubScreen(controller: ctrl)),
                              );
                            },
                            icon: const Icon(Icons.fact_check_outlined),
                            label: const Text('OPEN SYSTEM READINESS HUB', style: TextStyle(fontWeight: FontWeight.w800)),
                          ),
                        ),
                      ],
                    ),
                  ),

                  const SizedBox(height: 14),

                  _SettingsCard(
                    child: Row(
                      children: [
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                'Isolated Research Simulation',
                                style: TextStyle(color: p.textPrimary, fontSize: 14, fontWeight: FontWeight.w800),
                              ),
                              const SizedBox(height: 4),
                              Text(
                                'Runs POST /api/sim/scenario with 4 synthetic vehicles (V101-V104).',
                                style: TextStyle(color: p.textSecondary, fontSize: 11.5),
                              ),
                            ],
                          ),
                        ),
                        Switch.adaptive(
                          value: ctrl.simEnabled,
                          activeTrackColor: p.amber,
                          onChanged: ctrl.toggleSimulation,
                        ),
                      ],
                    ),
                  ),

                  const SizedBox(height: 18),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Text('ELMS Command App', style: TextStyle(color: p.textSecondary, fontSize: 12)),
                      Text(EmergencyController.appVersion, style: TextStyle(color: p.textSecondary, fontSize: 12)),
                    ],
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}

class _SettingsCard extends StatelessWidget {
  const _SettingsCard({required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final p = ElmsPalette.of(context);
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: p.surface,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: p.border),
      ),
      child: child,
    );
  }
}
