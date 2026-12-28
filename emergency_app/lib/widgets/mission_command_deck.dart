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
    this.onStopConfirmed,
  });

  final EmergencyController controller;
  final VoidCallback onOpenMissionActivation;
  final VoidCallback? onStopConfirmed;

  String _formatDuration(Duration d) {
    final mins = d.inMinutes.remainder(60).toString().padLeft(2, '0');
    final secs = d.inSeconds.remainder(60).toString().padLeft(2, '0');
    return '$mins:$secs';
  }

  @override
  Widget build(BuildContext context) {
    final p = ElmsPalette.of(context);
    final corridor = controller.corridor;
    final active = corridor.active;
    final expanded = controller.deckExpanded;
    final maxHeight = MediaQuery.of(context).size.height * (expanded ? 0.50 : 0.24);

    return Container(
      constraints: BoxConstraints(maxHeight: maxHeight),
      padding: const EdgeInsets.fromLTRB(12, 8, 12, 12),
      decoration: BoxDecoration(
        color: p.surface,
        borderRadius: const BorderRadius.vertical(top: Radius.circular(20)),
        border: Border(top: BorderSide(color: p.border, width: 1.2)),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          InkWell(
            onTap: controller.toggleDeckExpanded,
            borderRadius: BorderRadius.circular(8),
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 44),
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 4),
                child: Row(
                  children: [
                    Container(
                      width: 9,
                      height: 9,
                      decoration: BoxDecoration(
                        color: active
                            ? p.red
                            : (controller.wsStatus == WsConnectionStatus.connected ? p.emerald : p.amber),
                        shape: BoxShape.circle,
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            active ? 'MISSION ACTIVE' : 'MISSION READY',
                            style: TextStyle(
                              color: active ? p.red : p.emerald,
                              fontSize: 12,
                              fontWeight: FontWeight.w800,
                              letterSpacing: 0.8,
                            ),
                          ),
                          const SizedBox(height: 1),
                          Text(
                            active
                                ? '${corridor.emergencyId} · ${controller.emergencyType.apiValue} · ${_formatDuration(controller.missionElapsed)}'
                                : '${corridor.emergencyId} · Backend: ${controller.wsStatus == WsConnectionStatus.connected ? "Connected" : "Offline"} · GPS: ${controller.gpsStatus.available ? "Available" : controller.gpsStatus.permissionLabel}',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              color: p.textSecondary,
                              fontSize: 10.5,
                              fontFeatures: const [FontFeature.tabularFigures()],
                            ),
                          ),
                        ],
                      ),
                    ),
                    if (controller.simEnabled)
                      Container(
                        margin: const EdgeInsets.only(right: 6),
                        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                        decoration: BoxDecoration(
                          color: p.amberContainer,
                          borderRadius: BorderRadius.circular(5),
                          border: Border.all(color: p.amber.withValues(alpha: 0.5)),
                        ),
                        child: Text(
                          'SIM · 4 VEH',
                          style: TextStyle(
                            color: p.amber,
                            fontSize: 9.5,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                      ),
                    Icon(
                      expanded ? Icons.keyboard_arrow_down : Icons.keyboard_arrow_up,
                      color: p.textSecondary,
                      size: 22,
                    ),
                  ],
                ),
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
                            activeColor: p.emerald,
                            onChanged: controller.toggleRealGps,
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: _SourceSwitchTile(
                            label: 'Demo Traffic Sim',
                            sublabel: controller.simEnabled ? '4 VEHICLES' : 'ISOLATED SIM',
                            value: controller.simEnabled,
                            activeColor: p.amber,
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
            onStopConfirmed: onStopConfirmed ?? controller.stopMission,
          ),
        ],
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
    final p = ElmsPalette.of(context);
    return Container(
      constraints: const BoxConstraints(minHeight: 48),
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      decoration: BoxDecoration(
        color: p.surfaceSubtle,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: value ? activeColor.withValues(alpha: 0.6) : p.border),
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
                  style: TextStyle(color: p.textPrimary, fontSize: 11.5, fontWeight: FontWeight.w700),
                ),
                Text(
                  sublabel,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 9,
                    fontWeight: FontWeight.w700,
                    color: value ? activeColor : p.textSecondary,
                  ),
                ),
              ],
            ),
          ),
          Switch.adaptive(
            value: value,
            activeTrackColor: activeColor,
            materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
            onChanged: onChanged,
          ),
        ],
      ),
    );
  }
}
