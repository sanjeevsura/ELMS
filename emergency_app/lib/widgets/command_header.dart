import 'dart:ui';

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
  });

  final String vehicleId;
  final MissionPhase phase;
  final WsConnectionStatus wsStatus;
  final int? latencyMs;
  final VoidCallback onSettingsTap;

  @override
  Widget build(BuildContext context) {
    final isActive = phase == MissionPhase.active;
    return ClipRect(
      child: BackdropFilter(
        filter: ImageFilter.blur(sigmaX: 14, sigmaY: 14),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          decoration: BoxDecoration(
            color: HudColors.surface.withValues(alpha: 0.90),
            border: const Border(
              bottom: BorderSide(color: HudColors.border, width: 1),
            ),
          ),
          child: Row(
            children: [
              _AnimatedSirenEmblem(active: isActive),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Row(
                      children: [
                        const Text(
                          'ELMS',
                          style: TextStyle(
                            color: HudColors.textSecondary,
                            fontSize: 10,
                            fontWeight: FontWeight.w700,
                            letterSpacing: 1.0,
                          ),
                        ),
                        const SizedBox(width: 5),
                        Flexible(
                          child: Text(
                            vehicleId,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: HudTextStyles.monoMd.copyWith(
                              color: HudColors.textPrimary,
                              fontSize: 13.5,
                              fontWeight: FontWeight.w800,
                              letterSpacing: 0.4,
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
              const SizedBox(width: 6),
              Flexible(
                flex: 0,
                child: WsLatencyBadge(status: wsStatus, latencyMs: latencyMs),
              ),
              const SizedBox(width: 4),
              Material(
                color: HudColors.surfaceElevated.withValues(alpha: 0.9),
                borderRadius: BorderRadius.circular(10),
                child: InkWell(
                  onTap: onSettingsTap,
                  borderRadius: BorderRadius.circular(10),
                  child: Container(
                    width: 38,
                    height: 38,
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(color: HudColors.border),
                    ),
                    child: const Icon(
                      Icons.tune_rounded,
                      color: HudColors.textPrimary,
                      size: 18,
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _AnimatedSirenEmblem extends StatefulWidget {
  const _AnimatedSirenEmblem({required this.active});
  final bool active;

  @override
  State<_AnimatedSirenEmblem> createState() => _AnimatedSirenEmblemState();
}

class _AnimatedSirenEmblemState extends State<_AnimatedSirenEmblem>
    with SingleTickerProviderStateMixin {
  late final AnimationController _anim = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 900),
  );

  @override
  void initState() {
    super.initState();
    if (widget.active) _anim.repeat(reverse: true);
  }

  @override
  void didUpdateWidget(covariant _AnimatedSirenEmblem oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.active && !_anim.isAnimating) {
      _anim.repeat(reverse: true);
    } else if (!widget.active && _anim.isAnimating) {
      _anim.stop();
      _anim.reset();
    }
  }

  @override
  void dispose() {
    _anim.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _anim,
      builder: (context, _) {
        final color = widget.active ? HudColors.crimson : HudColors.cyan;
        final bgAlpha = widget.active ? 0.18 + 0.25 * _anim.value : 0.12;
        return Container(
          width: 36,
          height: 36,
          decoration: BoxDecoration(
            color: color.withValues(alpha: bgAlpha),
            borderRadius: BorderRadius.circular(10),
            border: Border.all(
              color: color.withValues(alpha: widget.active ? 0.85 : 0.45),
              width: 1.2,
            ),
          ),
          child: Icon(
            widget.active ? Icons.emergency_rounded : Icons.shield_outlined,
            color: color,
            size: 19,
          ),
        );
      },
    );
  }
}
