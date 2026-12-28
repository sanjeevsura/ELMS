import 'package:flutter/material.dart';

import '../services/driver_ws_service.dart';
import '../theme/driver_hud_theme.dart';

class DriverConnectionBadge extends StatelessWidget {
  const DriverConnectionBadge({
    super.key,
    required this.status,
    required this.latencyMs,
  });

  final DriverWsStatus status;
  final int? latencyMs;

  @override
  Widget build(BuildContext context) {
    final Color color;
    final String label;
    switch (status) {
      case DriverWsStatus.connected:
        color = DriverHudColors.emerald;
        label = latencyMs != null ? 'CONNECTED · ${latencyMs}ms' : 'CONNECTED';
      case DriverWsStatus.connecting:
        color = DriverHudColors.amber;
        label = 'CONNECTING';
      case DriverWsStatus.disconnected:
        color = DriverHudColors.crimson;
        label = 'OFFLINE';
    }

    return AnimatedContainer(
      duration: const Duration(milliseconds: 220),
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.14),
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: color.withValues(alpha: 0.45)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 7,
            height: 7,
            decoration: BoxDecoration(color: color, shape: BoxShape.circle),
          ),
          const SizedBox(width: 5),
          Flexible(
            child: Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                color: color,
                fontSize: 10,
                fontWeight: FontWeight.w700,
                letterSpacing: 0.5,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
