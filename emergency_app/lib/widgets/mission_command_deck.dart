import 'package:flutter/material.dart';

import '../core/theme/hud_theme.dart';
import '../models/elms_models.dart';
import '../services/emergency_controller.dart';
import '../services/ws_service.dart';
import 'mission_control_button.dart';
import 'telemetry_panel.dart';

class MissionCommandDeck extends StatelessWidget {
  const MissionCommandDeck({
    super.key,
    required this.controller,
    required this.onOpenMissionActivation,
    this.onOpenSettings,
  });

  final EmergencyController controller;
  final VoidCallback onOpenMissionActivation;
  final VoidCallback? onOpenSettings;

  String _formatDuration(Duration d) {
    final mins = d.inMinutes.remainder(60).toString().padLeft(2, '0');
    final secs = d.inSeconds.remainder(60).toString().padLeft(2, '0');
    return '$mins:$secs';
  }

  @override
  Widget build(BuildContext context) {
    final corridor = controller.corridor;
    final active = corridor.active;
    final fresh = controller.corridorFresh;
    final phaseColor = fresh
        ? HudColors.crimson
        : active
        ? HudColors.amber
        : HudColors.emerald;
    final expanded = controller.deckExpanded;
    final maxHeight =
        MediaQuery.of(context).size.height * (expanded ? 0.55 : 0.44);

    return ClipRRect(
      borderRadius: const BorderRadius.vertical(top: Radius.circular(20)),
      child: Container(
        constraints: BoxConstraints(maxHeight: maxHeight),
        padding: const EdgeInsets.fromLTRB(12, 8, 12, 12),
        decoration: BoxDecoration(
          color: HudColors.surface,
          borderRadius: const BorderRadius.vertical(top: Radius.circular(20)),
          border: const Border(
            top: BorderSide(color: HudColors.border, width: 1.1),
          ),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            // Top Mission Status Bar + Expand/Collapse Control
            GestureDetector(
              onVerticalDragEnd: (details) {
                final velocity = details.primaryVelocity ?? 0;
                if ((velocity < -100 && !expanded) ||
                    (velocity > 100 && expanded)) {
                  controller.toggleDeckExpanded();
                }
              },
              child: InkWell(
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
                              ? phaseColor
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
                              active
                                  ? controller.missionPhase.label
                                  : controller.modeLabel,
                              style: TextStyle(
                                color: phaseColor,
                                fontSize: 12,
                                fontWeight: FontWeight.w800,
                                letterSpacing: 1.0,
                              ),
                            ),
                            const SizedBox(height: 1),
                            Text(
                              active
                                  ? '${corridor.emergencyId}  ·  ${controller.emergencyType.apiValue}  ·  ${_formatDuration(controller.missionElapsed)}${controller.missionDestination != null ? ' · DEST' : ''}'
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
            ),

            if (expanded && (!active || fresh))
              Flexible(
                child: SingleChildScrollView(
                  physics: active
                      ? const ClampingScrollPhysics()
                      : const BouncingScrollPhysics(
                          parent: AlwaysScrollableScrollPhysics(),
                        ),
                  padding: const EdgeInsets.only(top: 8, bottom: 8),
                  child: TelemetryPanel(
                    corridor: fresh
                        ? corridor
                        : corridor.copyWith(active: false, clearMetrics: true),
                    nearbyDelta: controller.nearbyDelta,
                    resolvedObstructions: controller.resolvedObstructions,
                    acknowledgedCount: controller.acknowledgedCount,
                    pendingAckCount: controller.pendingAckCount,
                    calcTimeHistory: fresh
                        ? controller.calcTimeHistory
                        : const [],
                  ),
                ),
              ),
            const SizedBox(height: 6),
            Row(
              children: [
                Expanded(
                  child: _SourceSwitchTile(
                    label:
                        controller.missionPhase == MissionPhase.paused &&
                            !controller.realGpsEnabled
                        ? 'Resume GPS'
                        : 'Real GPS',
                    sublabel: controller.realGpsEnabled
                        ? (fresh ? 'LIVE FIX' : 'ACQUIRING')
                        : controller.gpsStatus.permissionLabel,
                    value: controller.realGpsEnabled,
                    activeColor: HudColors.emerald,
                    onChanged: controller.toggleRealGps,
                  ),
                ),
                if (!controller.secureMode) ...[
                  const SizedBox(width: 8),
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
              ],
            ),
            const SizedBox(height: 6),
            if (active && !fresh)
              Padding(
                padding: const EdgeInsets.only(bottom: 4),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        controller.pausePending
                            ? 'GPS off · server pause unconfirmed'
                            : 'Guidance unavailable · do not rely on old corridor',
                        style: const TextStyle(
                          fontSize: 11,
                          color: HudColors.amber,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                    if (controller.pausePending)
                      TextButton(
                        onPressed: controller.syncingMission
                            ? null
                            : controller.refreshMissionState,
                        style: TextButton.styleFrom(
                          minimumSize: const Size(56, 32),
                          padding: const EdgeInsets.symmetric(horizontal: 4),
                        ),
                        child: const Text(
                          'Retry',
                          style: TextStyle(fontSize: 11),
                        ),
                      ),
                  ],
                ),
              ),
            if (!active && !controller.missionStatusKnown)
              SizedBox(
                width: double.infinity,
                height: 48,
                child: OutlinedButton.icon(
                  onPressed: controller.syncingMission
                      ? null
                      : controller.paired
                      ? controller.refreshMissionState
                      : onOpenSettings,
                  icon: const Icon(Icons.sync),
                  label: Text(
                    controller.syncingMission
                        ? 'CHECKING MISSION'
                        : controller.paired
                        ? 'CHECK MISSION STATUS'
                        : 'PAIR IN SETTINGS',
                  ),
                ),
              )
            else
              MissionControlButton(
                active: active,
                busy: controller.busy,
                onStartPressed: onOpenMissionActivation,
                onStopConfirmed: controller.stopMission,
              ),
          ],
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
