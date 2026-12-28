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
    final p = ElmsPalette.of(context);
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: p.surface,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(16),
          side: BorderSide(color: p.border),
        ),
        title: Text(
          'Stop Emergency Mission?',
          style: TextStyle(color: p.textPrimary, fontWeight: FontWeight.w800),
        ),
        content: Text(
          'This will deactivate this mission\'s 7 m advisory corridor and clear active driver advisories for this mission only.',
          style: TextStyle(color: p.textSecondary, fontSize: 13),
        ),
        actions: [
          TextButton(
            style: TextButton.styleFrom(minimumSize: const Size(64, 48)),
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('CANCEL'),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(
              minimumSize: const Size(96, 48),
              backgroundColor: p.red,
              foregroundColor: Colors.white,
            ),
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('STOP MISSION', style: TextStyle(fontWeight: FontWeight.w800)),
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
    final p = ElmsPalette.of(context);
    return SizedBox(
      width: double.infinity,
      height: 48,
      child: ElevatedButton.icon(
        style: ElevatedButton.styleFrom(
          backgroundColor: active ? p.redContainer : p.red,
          foregroundColor: active ? p.red : Colors.white,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(12),
            side: BorderSide(color: p.red.withValues(alpha: active ? 0.75 : 1.0), width: 1.4),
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
                child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
              )
            : Icon(active ? Icons.stop_circle_outlined : Icons.emergency_share_rounded, size: 20),
        label: Text(
          active ? 'STOP MISSION' : 'START EMERGENCY MISSION',
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: const TextStyle(
            fontSize: 13,
            fontWeight: FontWeight.w800,
            letterSpacing: 0.8,
          ),
        ),
      ),
    );
  }
}
