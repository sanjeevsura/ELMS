import 'dart:ui';

import 'package:flutter/material.dart';

import '../core/theme/hud_theme.dart';
import '../services/emergency_controller.dart';
import '../services/ws_service.dart';
import 'mission_control_button.dart';
import 'telemetry_panel.dart';

class MissionCommandDeck extends StatelessWidget {
  const MissionCommandDeck({
    super.key,
    required this.controller,
    required this.onOpenMissionActivation,
  });

  final EmergencyController controller;
  final VoidCallback onOpenMissionActivation;

  String _formatDuration(Duration d) {
    final mins = d.inMinutes.remainder(60).toString().padLeft(2, '0');
    final secs = d.inSeconds.remainder(60).toString().padLeft(2, '0');
    return '$mins:$secs';
  }

  @override
  Widget build(BuildContext context) {
    final corridor = controller.corridor;
    final active = corridor.active;
    final expanded = controller.deckExpanded;
    final maxHeight =
        MediaQuery.of(context).size.height * (expanded ? 0.50 : 0.24);

    return ClipRRect(
      borderRadius: const BorderRadius.vertical(top: Radius.circular(20)),
      child: BackdropFilter(
        filter: ImageFilter.blur(sigmaX: 16, sigmaY: 16),
        child: Container(
          constraints: BoxConstraints(maxHeight: maxHeight),
          padding: const EdgeInsets.fromLTRB(12, 8, 12, 12),
          decoration: BoxDecoration(
            color: HudColors.surface.withValues(alpha: 0.93),
            borderRadius: const BorderRadius.vertical(top: Radius.circular(20)),
            border: const Border(
              top: BorderSide(color: HudColors.border, width: 1.1),
            ),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              // Top Mission Status Bar + Expand/Collapse Control
              InkWell(
                onTap: controller.toggleDeckExpanded,
                borderRadius: BorderRadius.circular(8),
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 4),
                  child: Row(
                    children: [
                      Container(
                        width: 8,
                        height: 8,
                        decoration: BoxDecoration(
                          color: active
                              ? HudColors.crimson
                              : (controller.wsStatus ==
                                        WsConnectionStatus.connected
                                    ? HudColors.emerald
                                    : HudColors.amber),
                          shape: BoxShape.circle,
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              active ? 'MISSION ACTIVE' : controller.modeLabel,
                              style: TextStyle(
                                color: active
                                    ? HudColors.crimson
                                    : HudColors.emerald,
                                fontSize: 12,
                                fontWeight: FontWeight.w800,
                                letterSpacing: 1.0,
                              ),
                            ),
                            const SizedBox(height: 1),
                            Text(
                              active
                                  ? '${corridor.emergencyId}  ·  ${controller.emergencyType.apiValue}  ·  ${_formatDuration(controller.missionElapsed)}'
                                  : '${corridor.emergencyId}  ·  Backend: ${controller.wsStatus == WsConnectionStatus.connected ? "Connected" : "Offline"}  ·  GPS: ${controller.gpsStatus.available ? "Available" : controller.gpsStatus.permissionLabel}',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: HudTextStyles.monoSm.copyWith(
                                fontSize: 10,
                              ),
                            ),
                          ],
                        ),
                      ),
                      if (controller.simEnabled)
                        Container(
                          margin: const EdgeInsets.only(right: 6),
                          padding: const EdgeInsets.symmetric(
                            horizontal: 6,
                            vertical: 2,
                          ),
                          decoration: BoxDecoration(
                            color: HudColors.amber.withValues(alpha: 0.16),
                            borderRadius: BorderRadius.circular(5),
                            border: Border.all(
                              color: HudColors.amber.withValues(alpha: 0.6),
                            ),
                          ),
                          child: Text(
                            'SIM · 4 VEH',
                            style: HudTextStyles.monoSm.copyWith(
                              color: HudColors.amber,
                              fontSize: 9,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ),
                      Icon(
                        expanded
                            ? Icons.keyboard_arrow_down
                            : Icons.keyboard_arrow_up,
                        color: HudColors.textSecondary,
                        size: 20,
                      ),
                    ],
                  ),
                ),
              ),

              if (expanded)
                Flexible(
                  child: SingleChildScrollView(
                    padding: const EdgeInsets.only(top: 8, bottom: 10),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        TelemetryPanel(
                          corridor: corridor,
                          nearbyDelta: controller.nearbyDelta,
                          resolvedObstructions: controller.resolvedObstructions,
                          acknowledgedCount: controller.acknowledgedCount,
                          pendingAckCount: controller.pendingAckCount,
                          calcTimeHistory: controller.calcTimeHistory,
                        ),
                        const SizedBox(height: 8),
                        Row(
                          children: [
                            Expanded(
                              child: _SourceSwitchTile(
                                label: 'Real GPS',
                                sublabel: controller.realGpsEnabled
                                    ? 'LIVE FIX'
                                    : controller.gpsStatus.permissionLabel,
                                value: controller.realGpsEnabled,
                                activeColor: HudColors.emerald,
                                onChanged: controller.toggleRealGps,
                              ),
                            ),
                            const SizedBox(width: 8),
                            if (!controller.secureMode)
                              Expanded(
                                child: _SourceSwitchTile(
                                  label: 'Demo Traffic Sim',
                                  sublabel: controller.simEnabled
                                      ? '4 VEHICLES'
                                      : 'INDOOR DEMO',
                                  value: controller.simEnabled,
                                  activeColor: HudColors.amber,
                                  onChanged: controller.toggleSimulation,
                                ),
                              ),
                          ],
                        ),
                      ],
                    ),
                  ),
                )
              else
                const SizedBox(height: 8),

              MissionControlButton(
                active: active,
                busy: controller.busy,
                onStartPressed: onOpenMissionActivation,
                onStopConfirmed: controller.stopMission,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _SourceSwitchTile extends StatelessWidget {
  const _SourceSwitchTile({
    required this.label,
    required this.sublabel,
    required this.value,
    required this.activeColor,
    required this.onChanged,
  });

  final String label;
  final String sublabel;
  final bool value;
  final Color activeColor;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      decoration: BoxDecoration(
        color: HudColors.background.withValues(alpha: 0.88),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(
          color: value ? activeColor.withValues(alpha: 0.6) : HudColors.border,
        ),
      ),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    color: HudColors.textPrimary,
                    fontSize: 11,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                Text(
                  sublabel,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: HudTextStyles.monoSm.copyWith(
                    fontSize: 8.5,
                    color: value ? activeColor : HudColors.textSecondary,
                  ),
                ),
              ],
            ),
          ),
          Transform.scale(
            scale: 0.80,
            child: Switch.adaptive(
              value: value,
              activeTrackColor: activeColor,
              materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
              onChanged: onChanged,
            ),
          ),
        ],
      ),
    );
  }
}
