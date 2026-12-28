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
    final p = DriverPalette.of(context);
    final Color color;
    final Color bg;
    final String label;
    switch (status) {
      case DriverWsStatus.connected:
        color = p.emerald;
        bg = p.softMint;
        label = latencyMs != null ? 'LIVE · ${latencyMs}ms' : 'LIVE';
      case DriverWsStatus.connecting:
        color = p.amber;
        bg = p.amberContainer;
        label = 'LINKING';
      case DriverWsStatus.disconnected:
        color = p.red;
        bg = p.redContainer;
        label = 'OFFLINE';
    }

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      decoration: BoxDecoration(
        color: bg,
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
                fontWeight: FontWeight.w800,
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
          ),
        ],
      ),
    );
  }
}
