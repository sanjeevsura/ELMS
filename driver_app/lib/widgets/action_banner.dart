import 'package:flutter/material.dart';

import '../models/driver_models.dart';
import '../theme/driver_hud_theme.dart';
import 'lane_guidance_painter.dart';

class ActionBanner extends StatefulWidget {
  const ActionBanner({
    super.key,
    required this.state,
    required this.busy,
    required this.onAcknowledge,
  });

  final DriverGuidanceState state;
  final bool busy;
  final VoidCallback onAcknowledge;

  @override
  State<ActionBanner> createState() => _ActionBannerState();
}

class _ActionBannerState extends State<ActionBanner>
    with SingleTickerProviderStateMixin {
  late final AnimationController _pulse = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 850),
  );

  @override
  void initState() {
    super.initState();
    if (widget.state.isUrgentAction) _pulse.repeat(reverse: true);
  }

  @override
  void didUpdateWidget(covariant ActionBanner oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.state.isUrgentAction && !_pulse.isAnimating) {
      _pulse.repeat(reverse: true);
    } else if (!widget.state.isUrgentAction && _pulse.isAnimating) {
      _pulse.stop();
      _pulse.reset();
    }
  }

  @override
  void dispose() {
    _pulse.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final action = widget.state.assignedAction;
    final Color accent;
    final String headline;
    final IconData icon;

    switch (action) {
      case 'NO_ALERT':
        accent = DriverHudColors.emerald;
        headline = 'PATH CLEAR — MONITORING TRAFFIC';
        icon = Icons.check_circle_outline;
      case 'STAY_IN_LANE':
        accent = DriverHudColors.amber;
        headline = 'HOLD LANE — EMERGENCY PASSING ADJACENT';
        icon = Icons.arrow_upward_rounded;
      case 'MOVE_LEFT_WHEN_SAFE':
        accent = DriverHudColors.crimson;
        headline = 'MOVE LEFT WHEN SAFE';
        icon = Icons.arrow_back_rounded;
      case 'MOVE_RIGHT_WHEN_SAFE':
        accent = DriverHudColors.crimson;
        headline = 'MOVE RIGHT WHEN SAFE';
        icon = Icons.arrow_forward_rounded;
      case 'GENERAL_WARNING':
        accent = DriverHudColors.crimson;
        headline = 'EMERGENCY NEARBY — CHECK LANE';
        icon = Icons.warning_amber_rounded;
      default:
        accent = DriverHudColors.crimson;
        headline = 'SLOW DOWN & KEEP CLEAR';
        icon = Icons.pan_tool_outlined;
    }

    return AnimatedBuilder(
      animation: _pulse,
      builder: (context, _) {
        final bgAlpha = widget.state.isUrgentAction ? (0.14 + 0.12 * _pulse.value) : 0.12;
        return Container(
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: accent.withValues(alpha: bgAlpha),
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: accent.withValues(alpha: 0.75), width: 1.5),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.center,
                children: [
                  LaneGuidanceWidget(
                    action: action,
                    signedLateralOffsetM: widget.state.signedLateralOffsetM,
                    width: 88,
                    height: 82,
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Icon(icon, color: accent, size: 20),
                            const SizedBox(width: 6),
                            if (widget.state.activeEmergencyId != null)
                              Container(
                                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                                decoration: BoxDecoration(
                                  color: DriverHudColors.background,
                                  borderRadius: BorderRadius.circular(5),
                                  border: Border.all(color: accent.withValues(alpha: 0.5)),
                                ),
                                child: Text(
                                  widget.state.activeEmergencyId!,
                                  style: TextStyle(
                                    color: accent,
                                    fontSize: 10,
                                    fontWeight: FontWeight.w800,
                                  ),
                                ),
                              ),
                          ],
                        ),
                        const SizedBox(height: 6),
                        Text(
                          headline,
                          style: TextStyle(
                            color: accent,
                            fontSize: 15,
                            fontWeight: FontWeight.w900,
                            letterSpacing: 0.4,
                          ),
                        ),
                        const SizedBox(height: 4),
                        if (widget.state.isActionable)
                          Text(
                            'DIST ${widget.state.distanceM.toStringAsFixed(0)} m  ·  ETA ${widget.state.etaSeconds.toStringAsFixed(1)} s',
                            style: const TextStyle(
                              color: DriverHudColors.textPrimary,
                              fontSize: 12,
                              fontWeight: FontWeight.w700,
                            ),
                          )
                        else
                          Text(
                            widget.state.reason,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              color: DriverHudColors.textSecondary,
                              fontSize: 11,
                            ),
                          ),
                      ],
                    ),
                  ),
                ],
              ),
              if (widget.state.isActionable) ...[
                const SizedBox(height: 10),
                SizedBox(
                  width: double.infinity,
                  height: 44,
                  child: ElevatedButton.icon(
                    style: ElevatedButton.styleFrom(
                      backgroundColor:
                          widget.state.acknowledged ? DriverHudColors.emerald : accent,
                      foregroundColor: Colors.white,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(10),
                      ),
                    ),
                    onPressed: (widget.busy || widget.state.acknowledged)
                        ? null
                        : widget.onAcknowledge,
                    icon: Icon(
                      widget.state.acknowledged
                          ? Icons.verified
                          : Icons.touch_app_outlined,
                      size: 18,
                    ),
                    label: Text(
                      widget.state.acknowledged
                          ? (widget.state.lastAckRoundtripMs != null
                              ? 'ACKNOWLEDGED (${widget.state.lastAckRoundtripMs!.toStringAsFixed(0)} ms)'
                              : 'ACKNOWLEDGED')
                          : 'ACKNOWLEDGE & CLEAR LANE',
                      style: const TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w800,
                        letterSpacing: 0.8,
                      ),
                    ),
                  ),
                ),
              ],
            ],
          ),
        );
      },
    );
  }
}
