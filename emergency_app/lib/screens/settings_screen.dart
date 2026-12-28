import 'package:flutter/material.dart';

import '../core/theme/hud_theme.dart';
import '../models/elms_models.dart';
import '../services/emergency_controller.dart';

class SettingsScreen extends StatefulWidget {
  const SettingsScreen({super.key, required this.controller});

  final EmergencyController controller;

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  late final TextEditingController _hostController;
  late final TextEditingController _idController;
  final _tokenController = TextEditingController();
  late bool _secure;
  bool _saving = false;
  bool _testing = false;
  HealthCheckResult? _testResult;
  String? _validationError;

  @override
  void initState() {
    super.initState();
    _hostController = TextEditingController(
      text: widget.controller.backendHost,
    );
    _idController = TextEditingController(
      text: widget.controller.corridor.emergencyId,
    );
    _secure = widget.controller.secureMode;
    widget.controller.refreshGpsStatus();
  }

  @override
  void dispose() {
    _hostController.dispose();
    _idController.dispose();
    _tokenController.dispose();
    super.dispose();
  }

  Future<void> _runTest() async {
    setState(() {
      _testing = true;
      _validationError = null;
    });
    final res = await widget.controller.testBackendConnection(
      _hostController.text,
    );
    if (!mounted) return;
    setState(() {
      _testing = false;
      _testResult = res;
    });
  }

  Future<void> _saveHost() async {
    if (_saving) return;
    setState(() {
      _saving = true;
      _validationError = null;
    });
    try {
      final host = _hostController.text.trim();
      if (_secure != host.startsWith('https://')) {
        throw ArgumentError(
          _secure
              ? 'Enter an https:// server address.'
              : 'Private demo requires a local host or IP.',
        );
      }
      if (!_secure) {
        final result = await widget.controller.testBackendConnection(host);
        if (!mounted) return;
        setState(() => _testResult = result);
        if (!result.reachable ||
            !result.dbConnected ||
            result.authenticationRequired) {
          throw StateError(
            result.reachable && result.authenticationRequired
                ? 'This server requires Secure mode.'
                : result.message,
          );
        }
      }
      await widget.controller.updateBackendHost(
        host,
        token: _secure ? _tokenController.text.trim() : null,
        vehicleId: _idController.text,
      );
      _tokenController.clear();
      if (mounted) Navigator.of(context).pop();
    } catch (e) {
      if (mounted) setState(() => _validationError = e.toString());
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: widget.controller,
      builder: (context, _) {
        final ctrl = widget.controller;
        final gps = ctrl.gpsStatus;

        return Scaffold(
          backgroundColor: HudColors.background,
          body: SafeArea(
            child: Column(
              children: [
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 10,
                  ),
                  decoration: const BoxDecoration(
                    color: HudColors.surface,
                    border: Border(bottom: BorderSide(color: HudColors.border)),
                  ),
                  child: Row(
                    children: [
                      IconButton(
                        icon: const Icon(
                          Icons.arrow_back_rounded,
                          color: HudColors.textPrimary,
                        ),
                        onPressed: () => Navigator.of(context).pop(),
                      ),
                      const SizedBox(width: 4),
                      const Expanded(
                        child: Text(
                          'ELMS Command Settings',
                          style: TextStyle(
                            color: HudColors.textPrimary,
                            fontSize: 17,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),

                Expanded(
                  child: SingleChildScrollView(
                    physics: const BouncingScrollPhysics(
                      parent: AlwaysScrollableScrollPhysics(),
                    ),
                    padding: const EdgeInsets.all(16),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        // Registered Vehicle ID (Read Only)
                        _SettingsCard(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Row(
                                mainAxisAlignment:
                                    MainAxisAlignment.spaceBetween,
                                children: [
                                  Text(
                                    'REGISTERED VEHICLE ID',
                                    style: HudTextStyles.labelSm.copyWith(
                                      fontSize: 9.5,
                                    ),
                                  ),
                                  Container(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 8,
                                      vertical: 3,
                                    ),
                                    decoration: BoxDecoration(
                                      color: HudColors.surfaceElevated,
                                      borderRadius: BorderRadius.circular(999),
                                      border: Border.all(
                                        color: HudColors.border,
                                      ),
                                    ),
                                    child: Text(
                                      'READ ONLY',
                                      style: HudTextStyles.monoSm.copyWith(
                                        fontSize: 9,
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 6),
                              Text(
                                ctrl.corridor.emergencyId,
                                style: HudTextStyles.monoLg.copyWith(
                                  fontSize: 22,
                                ),
                              ),
                              const SizedBox(height: 2),
                              const Text(
                                'Current paired unit identifier',
                                style: TextStyle(
                                  color: HudColors.textSecondary,
                                  fontSize: 12,
                                ),
                              ),
                            ],
                          ),
                        ),

                        const SizedBox(height: 14),

                        // Backend & Telemetry Link
                        _SettingsCard(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              const Text(
                                'Backend & Telemetry Link',
                                style: TextStyle(
                                  color: HudColors.textPrimary,
                                  fontSize: 14,
                                  fontWeight: FontWeight.w800,
                                ),
                              ),
                              const SizedBox(height: 4),
                              const Text(
                                'Choose secure operation or isolated indoor testing.',
                                style: TextStyle(
                                  color: HudColors.textSecondary,
                                  fontSize: 11.5,
                                ),
                              ),
                              const SizedBox(height: 12),
                              SegmentedButton<bool>(
                                style: ButtonStyle(
                                  backgroundColor:
                                      WidgetStateProperty.resolveWith(
                                        (states) =>
                                            states.contains(
                                              WidgetState.selected,
                                            )
                                            ? HudColors.cyan
                                            : HudColors.surface,
                                      ),
                                  foregroundColor:
                                      WidgetStateProperty.resolveWith(
                                        (states) =>
                                            states.contains(
                                              WidgetState.selected,
                                            )
                                            ? Colors.white
                                            : HudColors.textPrimary,
                                      ),
                                  side: const WidgetStatePropertyAll(
                                    BorderSide(color: HudColors.border),
                                  ),
                                ),
                                segments: const [
                                  ButtonSegment(
                                    value: true,
                                    label: Text('Secure'),
                                    icon: Icon(Icons.lock_outline),
                                  ),
                                  ButtonSegment(
                                    value: false,
                                    label: Text('Demo'),
                                    icon: Icon(Icons.science_outlined),
                                  ),
                                ],
                                selected: {_secure},
                                onSelectionChanged: _saving
                                    ? null
                                    : (value) => setState(() {
                                        _secure = value.first;
                                        _tokenController.clear();
                                        _testResult = null;
                                        _validationError = null;
                                      }),
                              ),
                              const SizedBox(height: 8),
                              Text(
                                _secure
                                    ? 'Enter your assigned vehicle ID and access token. The token stays in memory only.'
                                    : 'Indoor testing only. Never use demo guidance on public roads.',
                                style: const TextStyle(fontSize: 12),
                              ),
                              const SizedBox(height: 12),
                              TextField(
                                controller: _idController,
                                decoration: InputDecoration(
                                  labelText: 'Vehicle ID',
                                  prefixIcon: const Icon(
                                    Icons.directions_car_outlined,
                                  ),
                                  filled: true,
                                  fillColor: HudColors.background,
                                  border: OutlineInputBorder(
                                    borderRadius: BorderRadius.circular(10),
                                  ),
                                ),
                                textCapitalization:
                                    TextCapitalization.characters,
                              ),
                              if (_secure) ...[
                                const SizedBox(height: 8),
                                TextField(
                                  controller: _tokenController,
                                  obscureText: true,
                                  autocorrect: false,
                                  enableSuggestions: false,
                                  decoration: InputDecoration(
                                    labelText: 'Vehicle access token',
                                    prefixIcon: const Icon(
                                      Icons.vpn_key_outlined,
                                    ),
                                    filled: true,
                                    fillColor: HudColors.background,
                                    border: OutlineInputBorder(
                                      borderRadius: BorderRadius.circular(10),
                                    ),
                                  ),
                                ),
                              ],
                              const SizedBox(height: 12),
                              TextField(
                                controller: _hostController,
                                style: HudTextStyles.monoMd,
                                decoration: InputDecoration(
                                  labelText: 'SERVER ADDRESS',
                                  labelStyle: HudTextStyles.labelSm,
                                  hintText: _secure
                                      ? 'https://elms.example.org'
                                      : '10.0.2.2:8000',
                                  errorText: _validationError,
                                  filled: true,
                                  fillColor: HudColors.background,
                                  border: OutlineInputBorder(
                                    borderRadius: BorderRadius.circular(10),
                                    borderSide: const BorderSide(
                                      color: HudColors.border,
                                    ),
                                  ),
                                ),
                              ),
                              const SizedBox(height: 8),
                              if (!_secure)
                                const Padding(
                                  padding: EdgeInsets.only(bottom: 8),
                                  child: Text(
                                    'On a real phone, use the private Wi-Fi address of the computer running ELMS (same network). 10.0.2.2 works only in the emulator. For live use, pair to a configured HTTPS server.',
                                  ),
                                ),
                              if (!_secure)
                                Wrap(
                                  spacing: 8,
                                  children: [
                                    ActionChip(
                                      label: const Text(
                                        'Emulator (10.0.2.2:8000)',
                                        style: TextStyle(fontSize: 11),
                                      ),
                                      onPressed: _secure
                                          ? null
                                          : () => _hostController.text =
                                                '10.0.2.2:8000',
                                    ),
                                    ActionChip(
                                      label: const Text(
                                        'Localhost (127.0.0.1:8000)',
                                        style: TextStyle(fontSize: 11),
                                      ),
                                      onPressed: _secure
                                          ? null
                                          : () => _hostController.text =
                                                '127.0.0.1:8000',
                                    ),
                                  ],
                                ),
                              if (_testResult != null) ...[
                                const SizedBox(height: 10),
                                Container(
                                  padding: const EdgeInsets.all(10),
                                  decoration: BoxDecoration(
                                    color:
                                        (_testResult!.reachable &&
                                                    _testResult!.dbConnected
                                                ? HudColors.emerald
                                                : HudColors.crimson)
                                            .withValues(alpha: 0.12),
                                    borderRadius: BorderRadius.circular(8),
                                    border: Border.all(
                                      color:
                                          (_testResult!.reachable &&
                                                      _testResult!.dbConnected
                                                  ? HudColors.emerald
                                                  : HudColors.crimson)
                                              .withValues(alpha: 0.5),
                                    ),
                                  ),
                                  child: Row(
                                    children: [
                                      Icon(
                                        _testResult!.reachable
                                            ? Icons.check_circle_outline
                                            : Icons.error_outline,
                                        size: 17,
                                        color:
                                            _testResult!.reachable &&
                                                _testResult!.dbConnected
                                            ? HudColors.emerald
                                            : HudColors.crimson,
                                      ),
                                      const SizedBox(width: 8),
                                      Expanded(
                                        child: Text(
                                          _testResult!.message,
                                          style: const TextStyle(
                                            color: HudColors.textPrimary,
                                            fontSize: 12,
                                          ),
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
                                        foregroundColor: HudColors.cyan,
                                        side: BorderSide(
                                          color: HudColors.cyan.withValues(
                                            alpha: 0.6,
                                          ),
                                        ),
                                      ),
                                      onPressed: _testing ? null : _runTest,
                                      child: _testing
                                          ? const SizedBox(
                                              width: 16,
                                              height: 16,
                                              child: CircularProgressIndicator(
                                                strokeWidth: 2,
                                              ),
                                            )
                                          : const Text(
                                              'TEST CONNECTION',
                                              style: TextStyle(
                                                fontSize: 11,
                                                fontWeight: FontWeight.w800,
                                              ),
                                            ),
                                    ),
                                  ),
                                  const SizedBox(width: 8),
                                  Expanded(
                                    child: ElevatedButton(
                                      style: ElevatedButton.styleFrom(
                                        backgroundColor: HudColors.emerald,
                                        foregroundColor: HudColors.background,
                                      ),
                                      onPressed: _saving ? null : _saveHost,
                                      child: const Text(
                                        'SAVE & CONNECT',
                                        style: TextStyle(
                                          fontSize: 11,
                                          fontWeight: FontWeight.w800,
                                        ),
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            ],
                          ),
                        ),

                        const SizedBox(height: 14),

                        // GPS & Positioning
                        _SettingsCard(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Row(
                                mainAxisAlignment:
                                    MainAxisAlignment.spaceBetween,
                                children: [
                                  const Text(
                                    'GPS & Positioning',
                                    style: TextStyle(
                                      color: HudColors.textPrimary,
                                      fontSize: 14,
                                      fontWeight: FontWeight.w800,
                                    ),
                                  ),
                                  IconButton(
                                    visualDensity: VisualDensity.compact,
                                    icon: const Icon(
                                      Icons.refresh,
                                      size: 17,
                                      color: HudColors.textSecondary,
                                    ),
                                    onPressed: ctrl.refreshGpsStatus,
                                  ),
                                ],
                              ),
                              const SizedBox(height: 8),
                              Row(
                                mainAxisAlignment:
                                    MainAxisAlignment.spaceBetween,
                                children: [
                                  const Text(
                                    'GPS Permission',
                                    style: TextStyle(
                                      color: HudColors.textSecondary,
                                      fontSize: 12.5,
                                    ),
                                  ),
                                  Container(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 8,
                                      vertical: 3,
                                    ),
                                    decoration: BoxDecoration(
                                      color:
                                          (gps.available
                                                  ? HudColors.emerald
                                                  : HudColors.amber)
                                              .withValues(alpha: 0.14),
                                      borderRadius: BorderRadius.circular(6),
                                    ),
                                    child: Text(
                                      gps.permissionLabel,
                                      style: HudTextStyles.monoSm.copyWith(
                                        color: gps.available
                                            ? HudColors.emerald
                                            : HudColors.amber,
                                        fontSize: 10,
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 8),
                              Row(
                                mainAxisAlignment:
                                    MainAxisAlignment.spaceBetween,
                                children: [
                                  const Text(
                                    'Location Accuracy',
                                    style: TextStyle(
                                      color: HudColors.textSecondary,
                                      fontSize: 12.5,
                                    ),
                                  ),
                                  Text(
                                    ctrl.gpsAccuracyM != null
                                        ? '+/- ${ctrl.gpsAccuracyM!.toStringAsFixed(1)} m'
                                        : 'UNAVAILABLE',
                                    style: HudTextStyles.monoSm.copyWith(
                                      color: HudColors.cyan,
                                      fontSize: 11,
                                    ),
                                  ),
                                ],
                              ),
                            ],
                          ),
                        ),

                        const SizedBox(height: 14),

                        // Demo Traffic Simulator
                        _SettingsCard(
                          child: Row(
                            children: [
                              const Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      'Demo Traffic Simulator',
                                      style: TextStyle(
                                        color: HudColors.textPrimary,
                                        fontSize: 14,
                                        fontWeight: FontWeight.w800,
                                      ),
                                    ),
                                    SizedBox(height: 4),
                                    Text(
                                      'Triggers POST /api/sim/scenario with 4 deterministic test vehicles (V101-V104).',
                                      style: TextStyle(
                                        color: HudColors.textSecondary,
                                        fontSize: 11.5,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                              Switch.adaptive(
                                value: ctrl.simEnabled,
                                activeTrackColor: HudColors.amber,
                                onChanged: ctrl.secureMode
                                    ? null
                                    : ctrl.toggleSimulation,
                              ),
                            ],
                          ),
                        ),

                        const SizedBox(height: 18),
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            Text(
                              'ELMS Command App',
                              style: HudTextStyles.monoSm,
                            ),
                            Text(
                              EmergencyController.appVersion,
                              style: HudTextStyles.monoSm,
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ),
              ],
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
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: HudColors.surface,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: HudColors.border),
      ),
      child: child,
    );
  }
}
