import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';

import '../core/design/elms_components.dart';
import '../core/theme/hud_theme.dart';
import '../services/emergency_controller.dart';
import '../services/voice_assistant_service.dart';
import '../services/ws_service.dart';
import '../widgets/command_header.dart';
import '../widgets/emergency_map.dart';
import '../widgets/mission_command_deck.dart';
import '../widgets/vehicle_information_panel.dart';
import 'mission_activation_screen.dart';
import 'mission_history_screen.dart';
import 'mission_report_screen.dart';
import 'readiness_hub_screen.dart';
import 'settings_screen.dart';

class EmergencyDashboardScreen extends StatefulWidget {
  const EmergencyDashboardScreen({super.key, required this.controller});

  final EmergencyController controller;

  @override
  State<EmergencyDashboardScreen> createState() => _EmergencyDashboardScreenState();
}

class _EmergencyDashboardScreenState extends State<EmergencyDashboardScreen> {
  final MapController _mapController = MapController();
  bool _followEmergency = true;

  @override
  void initState() {
    super.initState();
    widget.controller.addListener(_onControllerUpdate);
  }

  void _onControllerUpdate() {
    if (!mounted) return;
    if (_followEmergency) {
      try {
        _mapController.move(
          widget.controller.corridor.emergencyLocation,
          _mapController.camera.zoom,
        );
      } catch (_) {}
    }
  }

  @override
  void dispose() {
    widget.controller.removeListener(_onControllerUpdate);
    _mapController.dispose();
    super.dispose();
  }

  void _openMissionActivation() {
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => MissionActivationScreen(controller: widget.controller),
      ),
    );
  }

  void _openSettings() {
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => SettingsScreen(controller: widget.controller),
      ),
    );
  }

  void _openReadiness() {
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => ReadinessHubScreen(controller: widget.controller),
      ),
    );
  }

  void _openHistory() {
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => MissionHistoryScreen(controller: widget.controller),
      ),
    );
  }

  void _showVoiceAssistantSheet() {
    final p = ElmsPalette.of(context);
    final cmdCtrl = TextEditingController();
    String? lastReply;

    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: p.surface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(18)),
      ),
      builder: (ctx) {
        return StatefulBuilder(
          builder: (ctx, setSheetState) {
            final ctrl = widget.controller;
            final voice = ctrl.voice;
            Future<void> runVoiceInput(String text) async {
              final distKm = (ctrl.routePreview?.distanceM ?? 0) > 0
                  ? ctrl.routePreview!.distanceM / 1000.0
                  : null;
              final etaMin = (ctrl.routePreview?.durationSec ?? 0) > 0
                  ? ctrl.routePreview!.durationSec / 60.0
                  : null;
              final resp = voice.parseCommand(
                text,
                missionActive: ctrl.corridor.active,
                vehicleId: ctrl.corridor.emergencyId,
                backendReachable: ctrl.lastHealthCheck?.reachable == true,
                destDistanceKm: distKm,
                destEtaMin: etaMin,
                destinationLabel: ctrl.destinationLabel,
                nearbyCount: ctrl.corridor.nearbyCount,
                obstructingCount: ctrl.corridor.obstructingCount,
              );
              setSheetState(() => lastReply = resp.spokenReply);
              if (resp.intent == CommandVoiceIntent.stopVoice) {
                voice.muted = true;
                await voice.stopSpeaking();
                return;
              }
              if (resp.intent == CommandVoiceIntent.changeLanguage && resp.languageTarget != null) {
                voice.languageCode = resp.languageTarget!;
                setSheetState(() {});
              }
              await voice.speak(resp.spokenReply);
              if (resp.requiresConfirmation && ctx.mounted) {
                final confirmed = await showDialog<bool>(
                  context: ctx,
                  builder: (dCtx) => AlertDialog(
                    title: Text(
                      resp.intent == CommandVoiceIntent.startMission
                          ? 'Confirm Start Mission?'
                          : 'Confirm Stop Mission?',
                    ),
                    content: Text(resp.spokenReply),
                    actions: [
                      TextButton(onPressed: () => Navigator.pop(dCtx, false), child: const Text('Cancel')),
                      ElevatedButton(onPressed: () => Navigator.pop(dCtx, true), child: const Text('Confirm')),
                    ],
                  ),
                );
                if (confirmed == true) {
                  if (resp.intent == CommandVoiceIntent.startMission && !ctrl.corridor.active) {
                    await ctrl.startMission();
                  } else if (resp.intent == CommandVoiceIntent.stopMission && ctrl.corridor.active) {
                    await _handleStopMission();
                  }
                }
              }
            }

            return SafeArea(
              child: Padding(
                padding: EdgeInsets.fromLTRB(
                  16,
                  16,
                  16,
                  16 + MediaQuery.of(ctx).viewInsets.bottom,
                ),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Icon(Icons.record_voice_over_rounded, color: p.teal),
                        const SizedBox(width: 8),
                        Text(
                          'Deterministic Voice Assistant',
                          style: TextStyle(color: p.textPrimary, fontSize: 16, fontWeight: FontWeight.w800),
                        ),
                        const Spacer(),
                        TextButton.icon(
                          onPressed: () => voice.playSample(),
                          icon: const Icon(Icons.volume_up_outlined, size: 18),
                          label: const Text('Sample'),
                        ),
                      ],
                    ),
                    Wrap(
                      spacing: 8,
                      children: CommandVoiceAssistant.languageNames.entries.map((e) {
                        return ChoiceChip(
                          label: Text(e.value),
                          selected: voice.languageCode == e.key,
                          onSelected: (_) {
                            setSheetState(() {
                              voice.languageCode = e.key;
                              voice.muted = false;
                            });
                          },
                        );
                      }).toList(),
                    ),
                    const SizedBox(height: 8),
                    Wrap(
                      spacing: 6,
                      runSpacing: 6,
                      children: [
                        'Find nearby hospitals',
                        'How far is the destination',
                        'Connection status',
                        'Mission summary',
                        'Start mission',
                        'Stop mission',
                      ].map((cmd) {
                        return ActionChip(
                          label: Text(cmd, style: const TextStyle(fontSize: 11.5)),
                          onPressed: () => runVoiceInput(cmd),
                        );
                      }).toList(),
                    ),
                    const SizedBox(height: 8),
                    Row(
                      children: [
                        Expanded(
                          child: TextField(
                            controller: cmdCtrl,
                            decoration: const InputDecoration(
                              hintText: 'Enter voice command fallback...',
                              isDense: true,
                              border: OutlineInputBorder(),
                            ),
                            onSubmitted: (v) {
                              runVoiceInput(v);
                              cmdCtrl.clear();
                            },
                          ),
                        ),
                        const SizedBox(width: 8),
                        ElevatedButton(
                          onPressed: () {
                            runVoiceInput(cmdCtrl.text);
                            cmdCtrl.clear();
                          },
                          child: const Text('Run'),
                        ),
                      ],
                    ),
                    if (lastReply != null) ...[
                      const SizedBox(height: 10),
                      Container(
                        width: double.infinity,
                        padding: const EdgeInsets.all(10),
                        decoration: BoxDecoration(
                          color: p.softMint,
                          borderRadius: BorderRadius.circular(10),
                        ),
                        child: Text(lastReply!, style: TextStyle(color: p.textPrimary, fontSize: 12.5)),
                      ),
                    ],
                  ],
                ),
              ),
            );
          },
        );
      },
    );
  }

  Future<void> _handleStopMission() async {
    final report = await widget.controller.stopMission();
    if (!mounted || report == null) return;
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => MissionReportScreen(report: report),
      ),
    );
  }

  void _showTimelineSheet() {
    final p = ElmsPalette.of(context);
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: p.surface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(18)),
      ),
      builder: (_) {
        final items = widget.controller.timeline;
        return SafeArea(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Mission Alert & Event Timeline',
                  style: TextStyle(color: p.textPrimary, fontSize: 16, fontWeight: FontWeight.w800),
                ),
                const SizedBox(height: 12),
                Expanded(
                  child: items.isEmpty
                      ? Center(
                          child: Text(
                            'No mission events recorded yet.',
                            style: TextStyle(color: p.textSecondary),
                          ),
                        )
                      : ListView.separated(
                          itemCount: items.length,
                          separatorBuilder: (_, _) => const Divider(height: 12),
                          itemBuilder: (_, idx) {
                            final item = items[idx];
                            return Row(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Icon(Icons.timeline_rounded, size: 18, color: p.teal),
                                const SizedBox(width: 10),
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        item.title,
                                        style: TextStyle(
                                          color: p.textPrimary,
                                          fontSize: 13,
                                          fontWeight: FontWeight.w700,
                                        ),
                                      ),
                                      Text(
                                        item.detail,
                                        style: TextStyle(color: p.textSecondary, fontSize: 12),
                                      ),
                                    ],
                                  ),
                                ),
                              ],
                            );
                          },
                        ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: widget.controller,
      builder: (context, _) {
        final p = ElmsPalette.of(context);
        final ctrl = widget.controller;
        final corridor = ctrl.corridor;
        final selectedVeh = ctrl.selectedVehicle;

        double topInset = 68.0;
        if (ctrl.errorMessage != null) topInset += 42.0;
        if (ctrl.wsStatus == WsConnectionStatus.disconnected) topInset += 42.0;
        if (ctrl.simEnabled) topInset += 30.0;

        return Scaffold(
          backgroundColor: p.background,
          body: SafeArea(
            child: Stack(
              children: [
                Positioned.fill(
                  child: EmergencyMap(
                    controller: ctrl,
                    mapController: _mapController,
                    followEmergency: _followEmergency,
                    onToggleFollow: () {
                      setState(() => _followEmergency = !_followEmergency);
                      if (_followEmergency) {
                        try {
                          _mapController.move(corridor.emergencyLocation, _mapController.camera.zoom);
                        } catch (_) {}
                      }
                    },
                    onUserPan: () {
                      if (_followEmergency) {
                        setState(() => _followEmergency = false);
                      }
                    },
                    onLongPressPickDestination: (latLng) {
                      ctrl.selectDestination(latLng, label: 'Map Pin Destination');
                      ScaffoldMessenger.of(context).showSnackBar(
                        const SnackBar(
                          content: Text('Map destination pin updated for route preview.'),
                          duration: Duration(seconds: 2),
                        ),
                      );
                    },
                    topOverlayInset: topInset,
                  ),
                ),

                Positioned(
                  top: 0,
                  left: 0,
                  right: 0,
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      CommandHeader(
                        vehicleId: corridor.emergencyId,
                        phase: ctrl.missionPhase,
                        wsStatus: ctrl.wsStatus,
                        latencyMs: ctrl.wsLatencyMs,
                        onReadinessTap: _openReadiness,
                        onTimelineTap: _showTimelineSheet,
                        onHistoryTap: _openHistory,
                        onVoiceTap: _showVoiceAssistantSheet,
                        onSettingsTap: _openSettings,
                      ),
                      if (ctrl.arrivedAtDestination)
                        Container(
                          width: double.infinity,
                          color: p.softMint,
                          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 5),
                          child: Row(
                            children: [
                              Icon(Icons.flag_circle_rounded, size: 15, color: p.emerald),
                              const SizedBox(width: 6),
                              Text(
                                'ARRIVING AT DESTINATION (${ctrl.destinationLabel ?? 'Destination'})',
                                style: TextStyle(color: p.textPrimary, fontSize: 11, fontWeight: FontWeight.w800),
                              ),
                            ],
                          ),
                        ),
                      if (ctrl.simEnabled)
                        Container(
                          width: double.infinity,
                          color: p.amberContainer,
                          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 5),
                          child: Row(
                            children: [
                              Icon(Icons.science_outlined, size: 15, color: p.amber),
                              const SizedBox(width: 6),
                              Text(
                                'ISOLATED RESEARCH SIMULATION MODE (SYNTHETIC DATA)',
                                style: TextStyle(
                                  color: p.textPrimary,
                                  fontSize: 10.5,
                                  fontWeight: FontWeight.w800,
                                  letterSpacing: 0.4,
                                ),
                              ),
                            ],
                          ),
                        ),
                      if (ctrl.wsStatus == WsConnectionStatus.disconnected)
                        ElmsConnectionRibbon(
                          message: 'Telemetry link offline — attempting reconnect',
                          isError: false,
                          onRetry: () => ctrl.updateBackendHost(ctrl.backendHost),
                        ),
                      if (ctrl.errorMessage != null)
                        ElmsConnectionRibbon(
                          message: ctrl.errorMessage!,
                          isError: true,
                          retryLabel: 'Dismiss',
                          onRetry: ctrl.clearError,
                        ),
                    ],
                  ),
                ),

                Positioned(
                  left: 0,
                  right: 0,
                  bottom: 0,
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (selectedVeh != null)
                        Padding(
                          padding: const EdgeInsets.fromLTRB(12, 0, 12, 8),
                          child: VehicleInformationPanel(
                            key: ValueKey(selectedVeh.vehicleId),
                            vehicle: selectedVeh,
                            onClose: () => ctrl.selectVehicle(null),
                          ),
                        ),
                      MissionCommandDeck(
                        controller: ctrl,
                        onOpenMissionActivation: _openMissionActivation,
                        onStopConfirmed: _handleStopMission,
                      ),
                    ],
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
