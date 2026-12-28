import 'package:flutter/material.dart';

import '../core/theme/hud_theme.dart';
import '../models/elms_models.dart';
import '../services/ws_service.dart';

class MissionStatusIndicator extends StatelessWidget {
  const MissionStatusIndicator({super.key, required this.phase});

  final MissionPhase phase;

  @override
  Widget build(BuildContext context) {
    final (Color color, IconData icon) = switch (phase) {
      MissionPhase.active => (HudColors.crimson, Icons.sensors),
      MissionPhase.stale => (HudColors.amber, Icons.warning_amber_rounded),
      MissionPhase.checking => (HudColors.slate, Icons.sync_problem_rounded),
      MissionPhase.paused => (HudColors.amber, Icons.pause_circle_outline),
      MissionPhase.ready => (HudColors.emerald, Icons.verified_outlined),
      MissionPhase.connecting => (HudColors.amber, Icons.sync),
      MissionPhase.ended => (HudColors.cyan, Icons.check_circle_outline),
      MissionPhase.offline => (HudColors.slate, Icons.cloud_off_outlined),
    };

    return AnimatedSwitcher(
      duration: const Duration(milliseconds: 180),
      child: Container(
        key: ValueKey(phase),
        padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
        decoration: BoxDecoration(
          color: color.withValues(alpha: 0.14),
          borderRadius: BorderRadius.circular(999),
          border: Border.all(color: color.withValues(alpha: 0.5)),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 11, color: color),
            const SizedBox(width: 4),
            Text(
              phase.label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                color: color,
                fontSize: 9,
                fontWeight: FontWeight.w800,
                letterSpacing: 0.7,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class WsLatencyBadge extends StatelessWidget {
  const WsLatencyBadge({
    super.key,
    required this.status,
    required this.latencyMs,
  });

  final WsConnectionStatus status;
  final int? latencyMs;

  @override
  Widget build(BuildContext context) {
    final (Color color, String label) = switch (status) {
      WsConnectionStatus.connected => (
        HudColors.emerald,
        latencyMs != null ? 'LINK ${latencyMs}ms' : 'LINKED',
      ),
      WsConnectionStatus.connecting => (HudColors.amber, 'LINKING'),
      WsConnectionStatus.disconnected => (HudColors.crimson, 'OFFLINE'),
    };

    return AnimatedContainer(
      duration: const Duration(milliseconds: 200),
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.13),
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: color.withValues(alpha: 0.45)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 6,
            height: 6,
            decoration: BoxDecoration(color: color, shape: BoxShape.circle),
          ),
          const SizedBox(width: 5),
          Flexible(
            child: Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: HudTextStyles.monoSm.copyWith(
                color: color,
                fontSize: 10,
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
