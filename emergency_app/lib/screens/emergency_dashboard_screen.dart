import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart';

import '../core/theme/hud_theme.dart';
import '../models/elms_models.dart';
import '../services/emergency_controller.dart';
import '../services/ws_service.dart';
import '../widgets/command_header.dart';
import '../widgets/destination_picker.dart';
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
  LatLng? _lastMapPosition;
  LatLng? _browsePoint;

  @override
  void initState() {
    super.initState();
    widget.controller.addListener(_onControllerUpdate);
  }

  void _onControllerUpdate() {
    if (!mounted) return;
    if (_followEmergency &&
        _lastMapPosition != widget.controller.corridor.emergencyLocation) {
      _lastMapPosition = widget.controller.corridor.emergencyLocation;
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

  Future<void> _openPlaces({bool nearby = false}) async {
    if (widget.controller.corridor.active &&
        widget.controller.corridor.speedKmh >= 5) {
      final permitted = await showDialog<bool>(
        context: context,
        builder: (_) => AlertDialog(
          title: const Text('Parked or passenger?'),
          content: const Text(
            'Do not type or browse while driving. Let a passenger use this directory or stop safely first.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(context).pop(false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () => Navigator.of(context).pop(true),
              child: const Text('Parked / passenger'),
            ),
          ],
        ),
      );
      if (!mounted || permitted != true) return;
    }
    final point = await showDialog<LatLng>(
      context: context,
      builder: (_) => DestinationPicker(
        browseOnly: true,
        startWithHospitals: nearby,
        stationSearch: switch (widget.controller.emergencyType) {
          EmergencyType.fire => "fire stations",
          EmergencyType.police => "police stations",
          _ => null,
        },
        currentPosition: widget.controller.freshDevicePosition,
        requestCurrentPosition: widget.controller.lookupDevicePosition,
      ),
    );
    if (!mounted || point == null) return;
    setState(() {
      _followEmergency = false;
      _browsePoint = point;
    });
    if (point.latitude.abs() <= 85) {
      try {
        _mapController.move(point, 15);
      } catch (_) {}
    }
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
        final showSetup =
            ctrl.wsStatus != WsConnectionStatus.connected && !corridor.active;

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
                    previewPoint: _browsePoint,
                    onToggleFollow: () {
                      setState(() {
                        _followEmergency = !_followEmergency;
                        if (_followEmergency) _browsePoint = null;
                      });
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
                    topOverlayInset:
                        112.0 +
                        (showSetup ? 48 : 0) +
                        (ctrl.errorMessage != null ? 40 : 0),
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
                      if (showSetup)
                        Material(
                          color: HudColors.surfaceElevated,
                          child: Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 10),
                            child: Row(
                              children: [
                                const Icon(
                                  Icons.link_off,
                                  color: HudColors.amber,
                                  size: 18,
                                ),
                                const SizedBox(width: 8),
                                Expanded(
                                  child: Text(
                                    ctrl.backendHost ==
                                            EmergencyController.defaultHost
                                        ? 'Emulator address only · phone needs server setup'
                                        : 'Live ELMS guidance needs a connected server',
                                    style: const TextStyle(fontSize: 11),
                                  ),
                                ),
                                TextButton(
                                  onPressed: _openSettings,
                                  child: const Text('Set up server'),
                                ),
                              ],
                            ),
                          ),
                        ),
                      Material(
                        color: HudColors.surface,
                        child: Padding(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 10,
                            vertical: 2,
                          ),
                          child: Row(
                            children: [
                              Expanded(
                                child: OutlinedButton.icon(
                                  onPressed: () => _openPlaces(),
                                  icon: const Icon(Icons.search, size: 18),
                                  label: const Text('Search places'),
                                ),
                              ),
                              const SizedBox(width: 8),
                              Expanded(
                                child: FilledButton.tonalIcon(
                                  style: FilledButton.styleFrom(
                                    backgroundColor: HudColors.cyan,
                                    foregroundColor: Colors.white,
                                  ),
                                  onPressed: () => _openPlaces(nearby: true),
                                  icon: Icon(
                                    switch (widget.controller.emergencyType) {
                                      EmergencyType.fire =>
                                        Icons.local_fire_department_outlined,
                                      EmergencyType.police =>
                                        Icons.local_police_outlined,
                                      _ => Icons.local_hospital_outlined,
                                    },
                                    size: 18,
                                  ),
                                  label: Text(
                                    switch (widget.controller.emergencyType) {
                                      EmergencyType.fire => 'Fire stations',
                                      EmergencyType.police => 'Police stations',
                                      _ => 'Hospitals',
                                    },
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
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
