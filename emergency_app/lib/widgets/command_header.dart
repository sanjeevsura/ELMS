import 'package:flutter/material.dart';

import '../core/theme/hud_theme.dart';
import '../models/elms_models.dart';
import '../services/ws_service.dart';
import 'mission_status_indicator.dart';

class CommandHeader extends StatelessWidget {
  const CommandHeader({
    super.key,
    required this.vehicleId,
    required this.phase,
    required this.wsStatus,
    required this.latencyMs,
    required this.onSettingsTap,
    this.onReadinessTap,
    this.onTimelineTap,
    this.onHistoryTap,
    this.onVoiceTap,
  });

  final String vehicleId;
  final MissionPhase phase;
  final WsConnectionStatus wsStatus;
  final int? latencyMs;
  final VoidCallback onSettingsTap;
  final VoidCallback? onReadinessTap;
  final VoidCallback? onTimelineTap;
  final VoidCallback? onHistoryTap;
  final VoidCallback? onVoiceTap;

  @override
  Widget build(BuildContext context) {
    final p = ElmsPalette.of(context);
    final isActive = phase == MissionPhase.active;

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      decoration: BoxDecoration(
        color: p.surface,
        border: Border(bottom: BorderSide(color: p.border, width: 1)),
      ),
      child: Row(
        children: [
          Container(
            width: 36,
            height: 36,
            decoration: BoxDecoration(
              color: isActive ? p.redContainer : p.softMint,
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: (isActive ? p.red : p.teal).withValues(alpha: 0.45)),
            ),
            child: Icon(
              isActive ? Icons.emergency_rounded : Icons.local_shipping_outlined,
              color: isActive ? p.red : p.teal,
              size: 19,
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Row(
                  children: [
                    Flexible(
                      child: Text(
                        'ELMS',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: p.textSecondary,
                          fontSize: 9.5,
                          fontWeight: FontWeight.w800,
                          letterSpacing: 0.6,
                        ),
                      ),
                    ),
                    const SizedBox(width: 5),
                    Flexible(
                      flex: 2,
                      child: Text(
                        vehicleId,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: p.textPrimary,
                          fontSize: 13.5,
                          fontWeight: FontWeight.w800,
                          fontFeatures: const [FontFeature.tabularFigures()],
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 3),
                MissionStatusIndicator(phase: phase),
              ],
            ),
          ),
          const SizedBox(width: 4),
          Flexible(
            flex: 0,
            child: WsLatencyBadge(status: wsStatus, latencyMs: latencyMs),
          ),
          if (onVoiceTap != null)
            IconButton(
              tooltip: 'Voice Assistant',
              constraints: const BoxConstraints(minWidth: 44, minHeight: 48),
              padding: EdgeInsets.zero,
              icon: Icon(Icons.record_voice_over_rounded, color: p.teal, size: 20),
              onPressed: onVoiceTap,
            ),
          if (onReadinessTap != null || onTimelineTap != null || onHistoryTap != null)
            PopupMenuButton<String>(
              tooltip: 'Operations Menu',
              padding: EdgeInsets.zero,
              icon: Icon(Icons.more_vert_rounded, color: p.textPrimary, size: 20),
              onSelected: (value) {
                if (value == 'readiness') onReadinessTap?.call();
                if (value == 'timeline') onTimelineTap?.call();
                if (value == 'history') onHistoryTap?.call();
              },
              itemBuilder: (_) => [
                if (onReadinessTap != null)
                  const PopupMenuItem(
                    value: 'readiness',
                    child: ListTile(
                      dense: true,
                      leading: Icon(Icons.fact_check_outlined),
                      title: Text('System Readiness Hub'),
                    ),
                  ),
                if (onHistoryTap != null)
                  const PopupMenuItem(
                    value: 'history',
                    child: ListTile(
                      dense: true,
                      leading: Icon(Icons.history_rounded),
                      title: Text('Mission History & Reports'),
                    ),
                  ),
                if (onTimelineTap != null)
                  const PopupMenuItem(
                    value: 'timeline',
                    child: ListTile(
                      dense: true,
                      leading: Icon(Icons.timeline_rounded),
                      title: Text('Mission Alert Timeline'),
                    ),
                  ),
              ],
            ),
          IconButton(
            tooltip: 'Settings',
            constraints: const BoxConstraints(minWidth: 40, minHeight: 48),
            padding: EdgeInsets.zero,
            icon: Icon(Icons.tune_rounded, color: p.textPrimary, size: 20),
            onPressed: onSettingsTap,
          ),
        ],
      ),
    );
  }
}
