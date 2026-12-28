import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';

import '../core/theme/hud_theme.dart';
import '../services/emergency_controller.dart';
import '../widgets/command_header.dart';
import '../widgets/emergency_map.dart';
import '../widgets/mission_command_deck.dart';
import '../widgets/vehicle_information_panel.dart';
import 'mission_activation_screen.dart';
import 'settings_screen.dart';

class EmergencyDashboardScreen extends StatefulWidget {
  const EmergencyDashboardScreen({super.key, required this.controller});

  final EmergencyController controller;

  @override
  State<EmergencyDashboardScreen> createState() =>
      _EmergencyDashboardScreenState();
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
      PageRouteBuilder<void>(
        transitionDuration: const Duration(milliseconds: 240),
        reverseTransitionDuration: const Duration(milliseconds: 200),
        pageBuilder: (_, _, _) =>
            MissionActivationScreen(controller: widget.controller),
        transitionsBuilder: (_, anim, _, child) {
          final offset = Tween<Offset>(
            begin: const Offset(0, 0.08),
            end: Offset.zero,
          ).animate(CurvedAnimation(parent: anim, curve: Curves.easeOutCubic));
          return FadeTransition(
            opacity: anim,
            child: SlideTransition(position: offset, child: child),
          );
        },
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

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: widget.controller,
      builder: (context, _) {
        final ctrl = widget.controller;
        final corridor = ctrl.corridor;
        final selectedVeh = ctrl.selectedVehicle;

        return Scaffold(
          backgroundColor: HudColors.background,
          body: SafeArea(
            child: Stack(
              children: [
                // Zone B: Immersive Full-Bleed Map
                Positioned.fill(
                  child: EmergencyMap(
                    controller: ctrl,
                    mapController: _mapController,
                    followEmergency: _followEmergency,
                    onToggleFollow: () {
                      setState(() => _followEmergency = !_followEmergency);
                      if (_followEmergency) {
                        try {
                          _mapController.move(
                            corridor.emergencyLocation,
                            _mapController.camera.zoom,
                          );
                        } catch (_) {}
                      }
                    },
                    onUserPan: () {
                      if (_followEmergency) {
                        setState(() => _followEmergency = false);
                      }
                    },
                    topOverlayInset: ctrl.errorMessage != null ? 98.0 : 62.0,
                  ),
                ),

                // Zone A: Command Header + Optional Error Banner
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
                        onSettingsTap: _openSettings,
                      ),
                      if (ctrl.errorMessage != null) _buildErrorBanner(ctrl),
                    ],
                  ),
                ),

                // Zone C + D: Vehicle Info Panel (when tapped) + Bottom Mission Command Deck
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
                          child: AnimatedSwitcher(
                            duration: const Duration(milliseconds: 180),
                            child: VehicleInformationPanel(
                              key: ValueKey(selectedVeh.vehicleId),
                              vehicle: selectedVeh,
                              onClose: () => ctrl.selectVehicle(null),
                            ),
                          ),
                        ),
                      MissionCommandDeck(
                        controller: ctrl,
                        onOpenMissionActivation: _openMissionActivation,
                        onOpenSettings: _openSettings,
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

  Widget _buildErrorBanner(EmergencyController ctrl) {
    return Container(
      width: double.infinity,
      color: HudColors.crimsonContainer.withValues(alpha: 0.94),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
      child: Row(
        children: [
          const Icon(
            Icons.warning_amber_rounded,
            color: HudColors.crimson,
            size: 16,
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              ctrl.errorMessage!,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                color: HudColors.textPrimary,
                fontSize: 11,
              ),
            ),
          ),
          InkWell(
            onTap: ctrl.clearError,
            child: const Icon(
              Icons.close,
              size: 16,
              color: HudColors.textSecondary,
            ),
          ),
        ],
      ),
    );
  }
}
