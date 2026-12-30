import 'package:flutter/material.dart';

import '../models/driver_models.dart';
import '../services/driver_ws_service.dart';
import '../theme/driver_hud_theme.dart';
import 'elms_components.dart';
import 'lane_guidance_painter.dart';

class ActionBanner extends StatelessWidget {
  const ActionBanner({
    super.key,
    required this.state,
    required this.busy,
    required this.onAcknowledge,
    required this.languageCode,
    required this.wsStatus,
    this.reducedMotion = false,
  });

  final DriverGuidanceState state;
  final bool busy;
  final VoidCallback onAcknowledge;
  final String languageCode;
  final DriverWsStatus wsStatus;
  final bool reducedMotion;

  @override
  Widget build(BuildContext context) {
    final p = DriverPalette.of(context);
    final action = state.assignedAction;
    final dataFresh = wsStatus == DriverWsStatus.connected && state.isDataFresh;

    final Color accent;
    final Color containerBg;
    final IconData icon;
    final String safetyQual;

    if (action == 'NO_ALERT') {
      if (state.alertSeverity == 'CLEARED' || state.alertSeverity == 'PASSED') {
        accent = p.emerald;
        containerBg = p.softMint;
        icon = Icons.check_circle_outline_rounded;
        safetyQual = 'Verify surrounding traffic before resuming normal speed.';
      } else if (!dataFresh) {
        accent = p.amber;
        containerBg = p.amberContainer;
        icon = Icons.cloud_off_rounded;
        safetyQual = 'Live monitoring paused or reconnecting — watch road directly.';
      } else {
        accent = p.emerald;
        containerBg = p.softMint;
        icon = Icons.verified_user_outlined;
        safetyQual = 'Monitoring active corridor advisories.';
      }
    } else if (action == 'STAY_IN_LANE') {
      accent = p.amber;
      containerBg = p.amberContainer;
      icon = Icons.arrow_upward_rounded;
      safetyQual = 'Advisory only · Check mirrors before any maneuver.';
    } else if (state.alertSeverity == 'CRITICAL' || action == 'SLOW_DOWN_AND_KEEP_CLEAR') {
      accent = p.red;
      containerBg = p.redContainer;
      icon = Icons.pan_tool_outlined;
      safetyQual = 'Advisory only · Yield only when road & mirrors are clear.';
    } else if (state.alertSeverity == 'URGENT') {
      accent = p.orange;
      containerBg = p.orangeContainer;
      icon = action == 'MOVE_LEFT_WHEN_SAFE'
          ? Icons.arrow_back_rounded
          : (action == 'MOVE_RIGHT_WHEN_SAFE'
              ? Icons.arrow_forward_rounded
              : Icons.warning_amber_rounded);
      safetyQual = 'Advisory only · Follow local traffic laws.';
    } else {
      accent = p.amber;
      containerBg = p.amberContainer;
      icon = Icons.warning_amber_rounded;
      safetyQual = 'Advisory only · Check surroundings safely.';
    }

    // Headline renders immediately without animation delay
    final headline = ElmsLocalizedPhrases.headline(
      lang: languageCode,
      action: action,
      severity: state.alertSeverity,
      dataFresh: dataFresh,
    );

    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: containerBg,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: accent.withValues(alpha: 0.7), width: 1.6),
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
                signedLateralOffsetM: state.signedLateralOffsetM,
                width: 84,
                height: 78,
                reducedMotion: reducedMotion,
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Icon(icon, color: accent, size: 22),
                        const SizedBox(width: 6),
                        if (state.activeEmergencyId != null)
                          Flexible(
                            child: Container(
                              padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                              decoration: BoxDecoration(
                                color: p.surface,
                                borderRadius: BorderRadius.circular(6),
                                border: Border.all(color: accent.withValues(alpha: 0.5)),
                              ),
                              child: Text(
                                '${state.activeEmergencyId!}${state.activeEmergencyType != null ? ' · ${state.activeEmergencyType}' : ''}',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  color: accent,
                                  fontSize: 10.5,
                                  fontWeight: FontWeight.w800,
                                  fontFeatures: const [FontFeature.tabularFigures()],
                                ),
                              ),
                            ),
                          ),
                      ],
                    ),
                    const SizedBox(height: 6),
                    Text(
                      headline,
                      style: TextStyle(
                        color: p.textPrimary,
                        fontSize: 15.5,
                        fontWeight: FontWeight.w900,
                        height: 1.2,
                      ),
                    ),
                    const SizedBox(height: 4),
                    if (state.isActionable)
                      Text(
                        '~${state.distanceM.toStringAsFixed(0)} m  ·  ETA ${state.etaSeconds > 0 ? '${state.etaSeconds.toStringAsFixed(0)} s' : '--'}',
                        style: TextStyle(
                          color: accent,
                          fontSize: 13,
                          fontWeight: FontWeight.w800,
                          fontFeatures: const [FontFeature.tabularFigures()],
                        ),
                      ),
                    const SizedBox(height: 2),
                    Text(
                      safetyQual,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(color: p.textSecondary, fontSize: 11.5),
                    ),
                  ],
                ),
              ),
            ],
          ),
          if (state.isActionable) ...[
            const SizedBox(height: 10),
            SizedBox(
              width: double.infinity,
              height: 48,
              child: ElevatedButton.icon(
                style: ElevatedButton.styleFrom(
                  backgroundColor: state.acknowledged ? p.emerald : accent,
                  foregroundColor: Colors.white,
                  elevation: 0,
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                ),
                onPressed: (busy || state.acknowledged) ? null : onAcknowledge,
                icon: Icon(
                  state.acknowledged ? Icons.verified_rounded : Icons.check_circle_outline_rounded,
                  size: 19,
                ),
                label: Text(
                  state.acknowledged
                      ? (state.lastAckRoundtripMs != null
                          ? 'ADVISORY ACKNOWLEDGED (${state.lastAckRoundtripMs!.toStringAsFixed(0)} ms)'
                          : 'ADVISORY ACKNOWLEDGED')
                      : 'ACKNOWLEDGE ADVISORY (WHEN SAFE)',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w800,
                    letterSpacing: 0.5,
                  ),
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }
}
