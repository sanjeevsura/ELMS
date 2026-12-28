import 'package:flutter/material.dart';

import '../core/theme/hud_theme.dart';

class MissionControlButton extends StatelessWidget {
  const MissionControlButton({
    super.key,
    required this.active,
    required this.busy,
    required this.onStartPressed,
    required this.onStopConfirmed,
  });

  final bool active;
  final bool busy;
  final VoidCallback onStartPressed;
  final VoidCallback onStopConfirmed;

  Future<void> _confirmStop(BuildContext context) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: HudColors.surfaceElevated,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(16),
          side: const BorderSide(color: HudColors.border),
        ),
        title: const Text(
          'Stop Emergency Mission?',
          style: TextStyle(
            color: HudColors.textPrimary,
            fontWeight: FontWeight.w800,
          ),
        ),
        content: const Text(
          'This ends this mission’s guidance. Other emergency missions may continue.',
          style: TextStyle(color: HudColors.textSecondary, fontSize: 13),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('CANCEL'),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(
              backgroundColor: HudColors.crimson,
              foregroundColor: Colors.white,
            ),
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text(
              'STOP MISSION',
              style: TextStyle(fontWeight: FontWeight.w800),
            ),
          ),
        ],
      ),
    );
    if (confirmed == true) {
      onStopConfirmed();
    }
  }

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: double.infinity,
      height: 48,
      child: AnimatedSwitcher(
        duration: const Duration(milliseconds: 180),
        child: ElevatedButton.icon(
          key: ValueKey(active),
          style: ElevatedButton.styleFrom(
            backgroundColor: active
                ? HudColors.crimsonContainer
                : HudColors.crimson,
            foregroundColor: active ? HudColors.crimson : Colors.white,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(12),
              side: BorderSide(
                color: HudColors.crimson.withValues(alpha: active ? 0.85 : 1.0),
                width: 1.4,
              ),
            ),
            elevation: 0,
            minimumSize: const Size(double.infinity, 48),
          ),
          onPressed: busy
              ? null
              : () {
                  if (active) {
                    _confirmStop(context);
                  } else {
                    onStartPressed();
                  }
                },
          icon: busy
              ? const SizedBox(
                  width: 18,
                  height: 18,
                  child: CircularProgressIndicator(
                    strokeWidth: 2,
                    color: Colors.white,
                  ),
                )
              : Icon(
                  active
                      ? Icons.stop_circle_outlined
                      : Icons.emergency_share_rounded,
                  size: 19,
                ),
          label: Text(
            active ? 'STOP MISSION' : 'START EMERGENCY MISSION',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(
              fontSize: 13,
              fontWeight: FontWeight.w800,
              letterSpacing: 0.9,
            ),
          ),
        ),
      ),
    );
  }
}
