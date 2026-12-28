import 'package:flutter/material.dart';

import '../core/theme/hud_theme.dart';
import '../models/elms_models.dart';
import '../services/ws_service.dart';

class MissionStatusIndicator extends StatelessWidget {
  const MissionStatusIndicator({
    super.key,
    required this.phase,
  });

  final MissionPhase phase;

  @override
  Widget build(BuildContext context) {
    final p = ElmsPalette.of(context);
    final (Color color, IconData icon) = switch (phase) {
      MissionPhase.active => (p.red, Icons.sensors),
      MissionPhase.paused => (p.amber, Icons.pause_circle_outline),
      MissionPhase.ready => (p.emerald, Icons.verified_outlined),
      MissionPhase.connecting => (p.amber, Icons.sync),
      MissionPhase.ended => (p.teal, Icons.check_circle_outline),
      MissionPhase.offline => (p.textSecondary, Icons.cloud_off_outlined),
    };

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: color.withValues(alpha: 0.45)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 11, color: color),
          const SizedBox(width: 4),
          Flexible(
            child: Text(
              phase.label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                color: color,
                fontSize: 9.5,
                fontWeight: FontWeight.w800,
                letterSpacing: 0.6,
              ),
            ),
          ),
        ],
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
    final p = ElmsPalette.of(context);
    final (Color color, String label) = switch (status) {
      WsConnectionStatus.connected => (
          p.emerald,
          latencyMs != null ? 'LIVE ${latencyMs}ms' : 'LIVE',
        ),
      WsConnectionStatus.connecting => (p.amber, 'LINKING'),
      WsConnectionStatus.disconnected => (p.red, 'OFFLINE'),
    };

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: color.withValues(alpha: 0.4)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 6,
            height: 6,
            decoration: BoxDecoration(color: color, shape: BoxShape.circle),
          ),
          const SizedBox(width: 4),
          Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              color: color,
              fontSize: 10,
              fontWeight: FontWeight.w800,
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          ),
        ],
      ),
    );
  }
}
