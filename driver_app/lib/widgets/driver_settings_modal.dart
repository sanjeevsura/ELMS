import 'package:flutter/material.dart';

import '../services/driver_api_client.dart';
import '../models/road_advisory.dart';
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
  late final TextEditingController _idController;
  final _tokenController = TextEditingController();
  late bool _secure;
  bool _saving = false;
  late bool _sound;
  late bool _haptics;
  late String _language;
  String _sampleVehicle = "AMBULANCE";
  late bool _citizen;
  bool _previewing = false;
  String? _audioStatus;
  bool _testing = false;
  DriverHealthResult? _testResult;
  String? _validationError;

  @override
  void initState() {
    super.initState();
    _hostController = TextEditingController(
      text: widget.controller.backendHost,
    );
    _idController = TextEditingController(
      text: widget.controller.state.vehicleId,
    );
    _secure = widget.controller.secureMode;
    _sound = widget.controller.soundEnabled;
    _haptics = widget.controller.hapticsEnabled;
    _language = widget.controller.alertLanguage;
    _citizen = widget.controller.citizenMode;
    if (!RoadAdvisory.languages.containsKey(_language)) _language = "en";
  }

  @override
  void dispose() {
    _hostController.dispose();
    _idController.dispose();
    _tokenController.dispose();
    super.dispose();
  }

  Future<void> _test() async {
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

  Future<void> _save() async {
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
      await widget.controller.setAudioHapticSettings(
        sound: _sound,
        haptics: _haptics,
        language: _language,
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
    return Dialog(
      backgroundColor: DriverHudColors.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: const BorderSide(color: DriverHudColors.border),
      ),
      child: Padding(
        padding: const EdgeInsets.all(20),
        child: SingleChildScrollView(
          physics: const BouncingScrollPhysics(
            parent: AlwaysScrollableScrollPhysics(),
          ),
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
                'Pair your vehicle and personalize alerts.',
                style: TextStyle(
                  color: DriverHudColors.textSecondary,
                  fontSize: 12,
                ),
              ),
              const SizedBox(height: 14),
              SegmentedButton<bool>(
                style: ButtonStyle(
                  backgroundColor: WidgetStateProperty.resolveWith(
                    (states) => states.contains(WidgetState.selected)
                        ? DriverHudColors.indigo
                        : DriverHudColors.surface,
                  ),
                  foregroundColor: WidgetStateProperty.resolveWith(
                    (states) => states.contains(WidgetState.selected)
                        ? Colors.white
                        : DriverHudColors.textPrimary,
                  ),
                  side: const WidgetStatePropertyAll(
                    BorderSide(color: DriverHudColors.border),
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
                  prefixIcon: const Icon(Icons.directions_car_outlined),
                  filled: true,
                  fillColor: DriverHudColors.background,
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(10),
                  ),
                ),
                textCapitalization: TextCapitalization.characters,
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
                    prefixIcon: const Icon(Icons.vpn_key_outlined),
                    filled: true,
                    fillColor: DriverHudColors.background,
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(10),
                    ),
                  ),
                ),
              ],
              const SizedBox(height: 12),
              TextField(
                controller: _hostController,
                style: const TextStyle(
                  color: DriverHudColors.textPrimary,
                  fontSize: 14,
                ),
                decoration: InputDecoration(
                  labelText: 'Server address',
                  labelStyle: const TextStyle(
                    color: DriverHudColors.textSecondary,
                  ),
                  errorText: _validationError,
                  filled: true,
                  fillColor: DriverHudColors.background,
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(10),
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
                          : () => _hostController.text = '10.0.2.2:8000',
                    ),
                    ActionChip(
                      label: const Text(
                        'Localhost (127.0.0.1:8000)',
                        style: TextStyle(fontSize: 11),
                      ),
                      onPressed: _secure
                          ? null
                          : () => _hostController.text = '127.0.0.1:8000',
                    ),
                  ],
                ),
              const SizedBox(height: 10),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text(
                  'Voice Alerts (TTS)',
                  style: TextStyle(fontSize: 13),
                ),
                value: _sound,
                activeTrackColor: DriverHudColors.emerald,
                onChanged: (v) => setState(() => _sound = v),
              ),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text(
                  'Haptic Vibration Alerts',
                  style: TextStyle(fontSize: 13),
                ),
                value: _haptics,
                activeTrackColor: DriverHudColors.emerald,
                onChanged: (v) => setState(() => _haptics = v),
              ),
              const SizedBox(height: 8),
              const Text(
                'PARTICIPATION MODE',
                style: TextStyle(fontWeight: FontWeight.bold),
              ),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('Citizen / passenger awareness'),
                subtitle: const Text(
                  'General nearby warnings only; never classified as a vehicle obstruction. Change before joining.',
                ),
                value: _citizen,
                onChanged: widget.controller.state.registered
                    ? null
                    : (v) async {
                        await widget.controller.setCitizenMode(v);
                        if (mounted)
                          setState(
                            () => _citizen = widget.controller.citizenMode,
                          );
                      },
              ),
              const Text(
                'CONNECTED AUDIO',
                style: TextStyle(fontWeight: FontWeight.bold),
              ),
              const Text(
                'Voice uses Android’s selected audio output, including compatible Bluetooth car speakers, helmet headsets, earbuds or glasses. Keep the volume safe. Actual device routing depends on your phone and connection.',
                style: TextStyle(fontSize: 12),
              ),
              const SizedBox(height: 8),
              DropdownButtonFormField<String>(
                initialValue: _language,
                decoration: const InputDecoration(
                  labelText: 'Spoken alert language',
                ),
                items: [
                  for (final item in RoadAdvisory.languages.entries)
                    DropdownMenuItem(value: item.key, child: Text(item.value)),
                ],
                onChanged: (value) => setState(() {
                  if (value != null) _language = value;
                }),
              ),
              const SizedBox(height: 8),
              DropdownButtonFormField<String>(
                initialValue: _sampleVehicle,
                decoration: const InputDecoration(
                  labelText: 'Test emergency type',
                ),
                items: const [
                  DropdownMenuItem(
                    value: 'AMBULANCE',
                    child: Text('Ambulance'),
                  ),
                  DropdownMenuItem(value: 'FIRE', child: Text('Fire engine')),
                  DropdownMenuItem(
                    value: 'POLICE',
                    child: Text('Police vehicle'),
                  ),
                ],
                onChanged: (value) {
                  if (value != null) setState(() => _sampleVehicle = value);
                },
              ),
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                runSpacing: 6,
                children: [
                  OutlinedButton.icon(
                    icon: const Icon(Icons.headphones),
                    label: Text(
                      _previewing ? 'Playing…' : 'Test voice while parked',
                    ),
                    onPressed:
                        _previewing ||
                            !_sound ||
                            !widget.controller.canConfigureWhileParked
                        ? null
                        : () async {
                            final confirmed = await showDialog<bool>(
                              context: context,
                              builder: (context) => AlertDialog(
                                title: const Text('Audio test only'),
                                content: const Text(
                                  'Confirm that you are safely parked or a passenger. This is not a live emergency.',
                                ),
                                actions: [
                                  TextButton(
                                    onPressed: () =>
                                        Navigator.pop(context, false),
                                    child: const Text('Cancel'),
                                  ),
                                  FilledButton(
                                    onPressed: () =>
                                        Navigator.pop(context, true),
                                    child: const Text('Test audio'),
                                  ),
                                ],
                              ),
                            );
                            if (confirmed != true ||
                                !mounted ||
                                !widget.controller.canConfigureWhileParked)
                              return;
                            setState(() {
                              _previewing = true;
                              _audioStatus = null;
                            });
                            final played = await widget.controller.previewVoice(
                              _language,
                              vehicleType: _sampleVehicle,
                            );
                            if (!mounted) return;
                            setState(() {
                              _previewing = false;
                              _audioStatus = played
                                  ? 'Test completed. Confirm you heard it on your selected device. English may be used if the selected voice is unavailable.'
                                  : 'Voice test not completed. Check text-to-speech, media volume and audio output.';
                            });
                          },
                  ),
                  OutlinedButton.icon(
                    icon: const Icon(Icons.check_circle_outline),
                    label: const Text('Save alert preferences'),
                    onPressed: !widget.controller.canConfigureWhileParked
                        ? null
                        : () async {
                            await widget.controller.setAudioHapticSettings(
                              sound: _sound,
                              haptics: _haptics,
                              language: _language,
                            );
                            if (mounted)
                              setState(
                                () => _audioStatus =
                                    'Alert preferences saved on this phone.',
                              );
                          },
                  ),
                ],
              ),
              if (_audioStatus != null)
                Text(_audioStatus!, style: const TextStyle(fontSize: 12)),
              if (_testResult != null) ...[
                const SizedBox(height: 8),
                Container(
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color:
                        (_testResult!.reachable && _testResult!.dbConnected
                                ? DriverHudColors.emerald
                                : DriverHudColors.crimson)
                            .withValues(alpha: 0.14),
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(
                      color:
                          (_testResult!.reachable && _testResult!.dbConnected
                                  ? DriverHudColors.emerald
                                  : DriverHudColors.crimson)
                              .withValues(alpha: 0.5),
                    ),
                  ),
                  child: Text(
                    _testResult!.message,
                    style: const TextStyle(
                      color: DriverHudColors.textPrimary,
                      fontSize: 12,
                    ),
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
                    onPressed: _saving ? null : _save,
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
