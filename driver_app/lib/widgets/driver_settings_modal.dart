import 'package:flutter/material.dart';

import '../services/driver_api_client.dart';
import '../services/driver_controller.dart';
import '../theme/driver_hud_theme.dart';
import 'elms_components.dart';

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
  late String _lang;
  late bool _lowLight;
  late bool _reducedMotion;
  late double _speechRate;
  late double _speechPitch;
  late double _speechVolume;
  bool _testing = false;
  DriverHealthResult? _testResult;
  String? _validationError;

  @override
  void initState() {
    super.initState();
    _hostController = TextEditingController(text: widget.controller.backendHost);
    _sound = widget.controller.soundEnabled;
    _haptics = widget.controller.hapticsEnabled;
    _lang = widget.controller.languageCode;
    _lowLight = widget.controller.lowLightTheme;
    _reducedMotion = widget.controller.reducedMotion;
    _speechRate = widget.controller.speechRate;
    _speechPitch = widget.controller.speechPitch;
    _speechVolume = widget.controller.speechVolume;
    widget.controller.loadConsentHistory();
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
      await widget.controller.setAudioHapticSettings(
        sound: _sound,
        haptics: _haptics,
        lang: _lang,
        rate: _speechRate,
        pitch: _speechPitch,
        volume: _speechVolume,
      );
      await widget.controller.setAppearanceSettings(
        lowLight: _lowLight,
        reducedMotion: _reducedMotion,
      );
      await widget.controller.updateBackendHost(_hostController.text);
      if (mounted) Navigator.of(context).pop();
    } catch (e) {
      setState(() => _validationError = e.toString());
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = DriverPalette.of(context);
    return Dialog(
      backgroundColor: p.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(18),
        side: BorderSide(color: p.border),
      ),
      child: Padding(
        padding: const EdgeInsets.all(18),
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'ELMS DRIVE SETTINGS',
                style: TextStyle(
                  color: p.textPrimary,
                  fontSize: 15,
                  fontWeight: FontWeight.w800,
                  letterSpacing: 0.7,
                ),
              ),
              const SizedBox(height: 4),
              Text(
                'Parked controls: backend host, localized voice/haptic alerts, appearance, and privacy withdrawal.',
                style: TextStyle(color: p.textSecondary, fontSize: 12),
              ),
              const SizedBox(height: 14),
              TextField(
                controller: _hostController,
                style: TextStyle(color: p.textPrimary, fontSize: 14, fontWeight: FontWeight.w700),
                decoration: InputDecoration(
                  labelText: 'Backend Host : Port',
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
              const SizedBox(height: 12),
              Text(
                'Advisory Language (Reviewed Phrases)',
                style: TextStyle(color: p.textPrimary, fontSize: 12.5, fontWeight: FontWeight.w700),
              ),
              const SizedBox(height: 6),
              Wrap(
                spacing: 8,
                children: [
                  for (final entry in ElmsLocalizedPhrases.languageNames.entries)
                    ChoiceChip(
                      label: Text(entry.value, style: const TextStyle(fontSize: 11.5)),
                      selected: _lang == entry.key,
                      onSelected: (_) => setState(() => _lang = entry.key),
                    ),
                ],
              ),
              const SizedBox(height: 8),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: Text('Voice Alerts (TTS)', style: TextStyle(color: p.textPrimary, fontSize: 13)),
                value: _sound,
                activeTrackColor: p.emerald,
                onChanged: (v) => setState(() => _sound = v),
              ),
              if (_sound) ...[
                Text(
                  'Speech Rate (${_speechRate.toStringAsFixed(2)}) & Pitch (${_speechPitch.toStringAsFixed(2)})',
                  style: TextStyle(color: p.textSecondary, fontSize: 11.5),
                ),
                Slider(
                  value: _speechRate,
                  min: 0.35,
                  max: 0.85,
                  onChanged: (v) => setState(() => _speechRate = v),
                ),
                Slider(
                  value: _speechPitch,
                  min: 0.75,
                  max: 1.35,
                  onChanged: (v) => setState(() => _speechPitch = v),
                ),
              ],
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: Text('Haptic Vibration Alerts', style: TextStyle(color: p.textPrimary, fontSize: 13)),
                value: _haptics,
                activeTrackColor: p.emerald,
                onChanged: (v) => setState(() => _haptics = v),
              ),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: Text('Low-Light Sage Theme', style: TextStyle(color: p.textPrimary, fontSize: 13)),
                value: _lowLight,
                activeTrackColor: p.teal,
                onChanged: (v) => setState(() => _lowLight = v),
              ),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: Text('Reduced Motion', style: TextStyle(color: p.textPrimary, fontSize: 13)),
                value: _reducedMotion,
                activeTrackColor: p.teal,
                onChanged: (v) => setState(() => _reducedMotion = v),
              ),
              const SizedBox(height: 6),
              SizedBox(
                width: double.infinity,
                height: 44,
                child: OutlinedButton.icon(
                  style: OutlinedButton.styleFrom(foregroundColor: p.teal, side: BorderSide(color: p.teal)),
                  onPressed: () async {
                    await widget.controller.setAudioHapticSettings(sound: _sound, haptics: _haptics, lang: _lang);
                    await widget.controller.previewVoiceAndHaptics();
                  },
                  icon: const Icon(Icons.volume_up_rounded, size: 18),
                  label: const Text('TEST VOICE & VIBRATION', style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w800)),
                ),
              ),
              const SizedBox(height: 8),
              SizedBox(
                width: double.infinity,
                height: 44,
                child: OutlinedButton.icon(
                  style: OutlinedButton.styleFrom(foregroundColor: p.red, side: BorderSide(color: p.red)),
                    onPressed: () async {
                      await widget.controller.withdrawConsentAndReset();
                      if (context.mounted) Navigator.of(context).pop();
                    },
                    icon: const Icon(Icons.delete_outline_rounded, size: 18),
                    label: const Text('WITHDRAW CONSENT & PURGE DATA', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w800)),
                  ),
                ),
              if (widget.controller.consentHistory.isNotEmpty) ...[
                const SizedBox(height: 8),
                ExpansionTile(
                  tilePadding: EdgeInsets.zero,
                  title: Text(
                    'Consent Audit History (${widget.controller.consentHistory.length})',
                    style: TextStyle(color: p.textPrimary, fontSize: 12.5, fontWeight: FontWeight.w700),
                  ),
                  children: [
                    for (final ev in widget.controller.consentHistory.take(5))
                      ListTile(
                        dense: true,
                        title: Text('${ev['action'] ?? 'CONSENT'}', style: const TextStyle(fontSize: 11.5)),
                        subtitle: Text('${ev['created_at'] ?? ''}', style: const TextStyle(fontSize: 10.5)),
                      ),
                  ],
                ),
              ],
              if (_testResult != null) ...[
                const SizedBox(height: 10),
                Container(
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: (_testResult!.reachable && _testResult!.dbConnected
                        ? p.softMint
                        : p.redContainer),
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Text(_testResult!.message, style: TextStyle(color: p.textPrimary, fontSize: 12)),
                ),
              ],
              const SizedBox(height: 14),
              Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  TextButton(
                    style: TextButton.styleFrom(minimumSize: const Size(64, 48)),
                    onPressed: _testing ? null : _test,
                    child: _testing
                        ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2))
                        : const Text('TEST'),
                  ),
                  const SizedBox(width: 8),
                  ElevatedButton(
                    style: ElevatedButton.styleFrom(
                      minimumSize: const Size(84, 48),
                      backgroundColor: p.teal,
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
