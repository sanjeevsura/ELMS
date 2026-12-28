import 'package:flutter/material.dart';

import '../models/driver_models.dart';
import '../models/road_advisory.dart';
import '../theme/driver_hud_theme.dart';

/// Immediate, glanceable guidance. No lane-precision claim, pulsing or motion
/// before critical instructions; acknowledgement records receipt only.
class ActionBanner extends StatelessWidget {
  const ActionBanner({
    super.key,
    required this.state,
    required this.busy,
    required this.onAcknowledge,
    this.language = "en",
  });

  final DriverGuidanceState state;
  final bool busy;
  final VoidCallback onAcknowledge;
  final String language;

  @override
  Widget build(BuildContext context) {
    final status = state.guidanceStatus;
    final action = state.isActionable ? state.assignedAction : 'NO_ALERT';
    final advisory = RoadAdvisory(
      action: action,
      vehicleType: state.emergencyType,
      direction: state.sourceDirection,
      multiple: state.safetyStatus == 'MULTIPLE_EMERGENCIES',
      citizen: state.citizenMode,
    );
    final (headline, icon, accent) = switch (action) {
      'MOVE_LEFT_WHEN_SAFE' ||
      'MOVE_RIGHT_WHEN_SAFE' ||
      'SLOW_DOWN_AND_KEEP_CLEAR' ||
      'STAY_IN_LANE' ||
      'GENERAL_WARNING' => (
        advisory.headline,
        advisory.multiple
            ? Icons.warning_amber_rounded
            : switch (state.emergencyType) {
                'AMBULANCE' => Icons.medical_services_outlined,
                'FIRE' => Icons.local_fire_department_outlined,
                'POLICE' => Icons.local_police_outlined,
                _ => Icons.warning_amber_rounded,
              },
        advisory.critical || state.isUrgentAction
            ? DriverHudColors.crimson
            : DriverHudColors.amber,
      ),
      _ => switch (status) {
        'OPTED_OUT' => (
          'OPTED OUT',
          Icons.location_disabled_rounded,
          DriverHudColors.slate,
        ),
        'STALE' => (
          'GUIDANCE EXPIRED',
          Icons.timer_off_outlined,
          DriverHudColors.amber,
        ),
        'OFFLINE' => (
          'LIVE CONNECTION LOST',
          Icons.cloud_off_outlined,
          DriverHudColors.amber,
        ),
        'INACTIVE' => (
          'MISSION ENDED',
          Icons.flag_outlined,
          DriverHudColors.slate,
        ),
        'NO_ALERT' => (
          'NO ACTIVE ADVISORY',
          Icons.info_outline,
          DriverHudColors.slate,
        ),
        _ => (
          'WAITING FOR LIVE GUIDANCE',
          Icons.sensors,
          DriverHudColors.slate,
        ),
      },
    };
    return Semantics(
      container: true,
      child: Container(
        key: const Key('guidance_panel'),
        padding: const EdgeInsets.all(13),
        decoration: BoxDecoration(
          color: accent.withValues(alpha: 0.075),
          borderRadius: BorderRadius.circular(18),
          border: Border.all(color: accent.withValues(alpha: 0.55)),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                Container(
                  width: 53,
                  height: 53,
                  decoration: BoxDecoration(
                    color: accent,
                    borderRadius: BorderRadius.circular(15),
                  ),
                  child: Icon(icon, color: Colors.white, size: 30),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      if (state.isActionable && state.activeEmergencyId != null)
                        Text(
                          state.safetyStatus == 'MULTIPLE_EMERGENCIES'
                              ? 'MULTIPLE MISSIONS · STAY ALERT'
                              : 'LIVE ADVISORY · ${state.activeEmergencyId}',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            color: accent,
                            fontSize: 10,
                            fontWeight: FontWeight.w800,
                            letterSpacing: 0.6,
                          ),
                        ),
                      Semantics(
                        liveRegion: true,
                        child: Text(
                          headline,
                          style: TextStyle(
                            color: accent,
                            fontSize: 17,
                            fontWeight: FontWeight.w900,
                            height: 1.15,
                          ),
                        ),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        state.isActionable
                            ? (state.safetyStatus == 'MULTIPLE_EMERGENCIES'
                                  ? 'Nearest ~${state.distanceM.toStringAsFixed(0)} m · ETA ~${state.etaSeconds.toStringAsFixed(0)} s'
                                  : '${state.distanceM.toStringAsFixed(0)} m away · ETA ~${state.etaSeconds.toStringAsFixed(0)} s')
                            : status == 'NO_ALERT'
                            ? 'No current ELMS advisory. Stay attentive.'
                            : state.reason,
                        style: const TextStyle(
                          color: DriverHudColors.textPrimary,
                          fontSize: 12,
                          height: 1.25,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
            if (state.isActionable) ...[
              const SizedBox(height: 9),
              if (advisory.sourceLabel.isNotEmpty)
                Text(
                  advisory.sourceLabel,
                  style: const TextStyle(fontWeight: FontWeight.w700),
                ),
              Text(
                state.citizenMode
                    ? 'Stay attentive and keep clear of moving traffic when safe.'
                    : 'Check surroundings. Give way only when safe. No lane is confirmed clear.',
                style: TextStyle(
                  color: DriverHudColors.textSecondary,
                  fontSize: 11,
                ),
              ),
              if (language != "en")
                Padding(
                  padding: const EdgeInsets.only(top: 6),
                  child: Text(
                    advisory.spoken(language),
                    style: const TextStyle(
                      fontWeight: FontWeight.w700,
                      fontSize: 13,
                    ),
                  ),
                ),
              const SizedBox(height: 8),
              if (state.speedKmh > 3)
                const Text(
                  'No tap required. Keep your attention on the road.',
                  style: TextStyle(fontWeight: FontWeight.w700),
                )
              else
                SizedBox(
                  width: double.infinity,
                  height: 48,
                  child: FilledButton.icon(
                    style: FilledButton.styleFrom(
                      backgroundColor: accent,
                      foregroundColor: Colors.white,
                    ),
                    onPressed:
                        busy ||
                            state.acknowledged ||
                            state.activeAlertId == null ||
                            state.speedKmh > 3
                        ? null
                        : onAcknowledge,
                    icon: Icon(
                      state.acknowledged
                          ? Icons.check_circle_outline
                          : Icons.touch_app_outlined,
                    ),
                    label: Text(
                      state.acknowledged
                          ? 'RECEIPT ACKNOWLEDGED'
                          : 'ACKNOWLEDGE RECEIPT',
                    ),
                  ),
                ),
            ],
          ],
        ),
      ),
    );
  }
}
