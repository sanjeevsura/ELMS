import 'package:flutter/material.dart';

import '../services/driver_api_client.dart';
import '../services/driver_controller.dart';
import '../theme/driver_hud_theme.dart';

class DriverSettingsModal extends StatefulWidget {
  const DriverSettingsModal({super.key, required this.controller});

  final DriverController controller;

  @override
  State<DriverSettingsModal> createState() => _DriverSettingsModalState();
}

class _DriverSettingsModalState extends State<DriverSettingsModal> {
  late final TextEditingController _hostController;
  late bool _sound;
  late bool _haptics;
  bool _testing = false;
  DriverHealthResult? _testResult;
  String? _validationError;

  @override
  void initState() {
    super.initState();
    _hostController = TextEditingController(text: widget.controller.backendHost);
    _sound = widget.controller.soundEnabled;
    _haptics = widget.controller.hapticsEnabled;
  }

  @override
  void dispose() {
    _hostController.dispose();
    super.dispose();
  }

  Future<void> _test() async {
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

  Future<void> _save() async {
    try {
      await widget.controller.setAudioHapticSettings(sound: _sound, haptics: _haptics);
      await widget.controller.updateBackendHost(_hostController.text);
      if (mounted) Navigator.of(context).pop();
    } catch (e) {
      setState(() => _validationError = e.toString());
    }
  }

  @override
  Widget build(BuildContext context) {
    return Dialog(
      backgroundColor: DriverHudColors.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: const BorderSide(color: DriverHudColors.border),
      ),
      child: Padding(
        padding: const EdgeInsets.all(20),
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                'CO-PILOT SETTINGS',
                style: TextStyle(
                  color: DriverHudColors.textPrimary,
                  fontSize: 15,
                  fontWeight: FontWeight.w700,
                  letterSpacing: 1.0,
                ),
              ),
              const SizedBox(height: 6),
              const Text(
                'Configure backend host (10.0.2.2:8000 for emulator or LAN IP for physical phone) and driver alert channels.',
                style: TextStyle(color: DriverHudColors.textSecondary, fontSize: 12),
              ),
              const SizedBox(height: 14),
              TextField(
                controller: _hostController,
                style: const TextStyle(color: DriverHudColors.textPrimary, fontSize: 14),
                decoration: InputDecoration(
                  labelText: 'Backend Host : Port',
                  labelStyle: const TextStyle(color: DriverHudColors.textSecondary),
                  errorText: _validationError,
                  filled: true,
                  fillColor: DriverHudColors.background,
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
              const SizedBox(height: 10),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('Voice Alerts (TTS)', style: TextStyle(fontSize: 13)),
                value: _sound,
                activeTrackColor: DriverHudColors.emerald,
                onChanged: (v) => setState(() => _sound = v),
              ),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('Haptic Vibration Alerts', style: TextStyle(fontSize: 13)),
                value: _haptics,
                activeTrackColor: DriverHudColors.emerald,
                onChanged: (v) => setState(() => _haptics = v),
              ),
              if (_testResult != null) ...[
                const SizedBox(height: 8),
                Container(
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: (_testResult!.reachable && _testResult!.dbConnected
                            ? DriverHudColors.emerald
                            : DriverHudColors.crimson)
                        .withValues(alpha: 0.14),
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(
                      color: (_testResult!.reachable && _testResult!.dbConnected
                              ? DriverHudColors.emerald
                              : DriverHudColors.crimson)
                          .withValues(alpha: 0.5),
                    ),
                  ),
                  child: Text(
                    _testResult!.message,
                    style: const TextStyle(color: DriverHudColors.textPrimary, fontSize: 12),
                  ),
                ),
              ],
              const SizedBox(height: 14),
              Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  TextButton(
                    onPressed: _testing ? null : _test,
                    child: _testing
                        ? const SizedBox(
                            width: 16,
                            height: 16,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : const Text('TEST'),
                  ),
                  const SizedBox(width: 8),
                  ElevatedButton(
                    style: ElevatedButton.styleFrom(
                      backgroundColor: DriverHudColors.indigo,
                      foregroundColor: Colors.white,
                    ),
                    onPressed: _save,
                    child: const Text('SAVE'),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}
