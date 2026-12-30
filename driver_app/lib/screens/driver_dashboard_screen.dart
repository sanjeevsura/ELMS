import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';

import '../models/driver_models.dart';
import '../services/driver_controller.dart';
import '../services/driver_ws_service.dart';
import '../theme/driver_hud_theme.dart';
import '../widgets/action_banner.dart';
import '../widgets/alert_history_sheet.dart';
import '../widgets/driver_connection_badge.dart';
import '../widgets/driver_settings_modal.dart';
import '../widgets/elms_components.dart';
import '../widgets/obstruction_gauge.dart';

class DriverDashboardScreen extends StatefulWidget {
  const DriverDashboardScreen({super.key, required this.controller});

  final DriverController controller;

  @override
  State<DriverDashboardScreen> createState() => _DriverDashboardScreenState();
}

class _DriverDashboardScreenState extends State<DriverDashboardScreen> {
  final MapController _mapController = MapController();
  late final TextEditingController _vehicleIdController;

  static const ColorFilter _lowLightMapFilter = ColorFilter.matrix(<double>[
    -0.78, 0, 0, 0, 215,
    0, -0.74, 0, 0, 218,
    0, 0, -0.80, 0, 210,
    0, 0, 0, 1, 0,
  ]);

  @override
  void initState() {
    super.initState();
    _vehicleIdController = TextEditingController(text: widget.controller.state.vehicleId);
    widget.controller.addListener(_onStateChanged);
  }

  void _onStateChanged() {
    if (!mounted) return;
    if (_vehicleIdController.text != widget.controller.state.vehicleId &&
        !FocusScope.of(context).hasFocus) {
      _vehicleIdController.text = widget.controller.state.vehicleId;
    }
    try {
      _mapController.move(
        widget.controller.state.driverLocation,
        _mapController.camera.zoom,
      );
    } catch (_) {}
  }

  @override
  void dispose() {
    widget.controller.removeListener(_onStateChanged);
    _vehicleIdController.dispose();
    _mapController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: widget.controller,
      builder: (context, _) {
        final p = DriverPalette.of(context);
        final ctrl = widget.controller;
        final state = ctrl.state;
        final driveMode = state.isDriveMode;
        final dataFresh = ctrl.wsStatus == DriverWsStatus.connected && state.isDataFresh;

        return Scaffold(
          backgroundColor: p.background,
          body: SafeArea(
            child: Column(
              children: [
                _buildHeader(context, p, ctrl, state, dataFresh),
                if (!ctrl.consentAccepted) _buildConsentCard(p, ctrl),
                if (ctrl.errorMessage != null) _buildErrorBar(p, ctrl),
                Expanded(
                  child: _buildMap(p, state),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(12, 10, 12, 8),
                  child: ActionBanner(
                    state: state,
                    busy: ctrl.busy,
                    onAcknowledge: ctrl.acknowledgeCurrentAlert,
                    languageCode: ctrl.languageCode,
                    wsStatus: ctrl.wsStatus,
                    reducedMotion: ctrl.reducedMotion,
                  ),
                ),
                // Movement-aware Drive Mode hides complex controls/charts while moving
                if (!driveMode) _buildBottomDeck(context, p, ctrl, state),
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _buildHeader(
    BuildContext context,
    DriverPalette p,
    DriverController ctrl,
    DriverGuidanceState state,
    bool dataFresh,
  ) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      decoration: BoxDecoration(
        color: p.surface,
        border: Border(bottom: BorderSide(color: p.border)),
      ),
      child: Row(
        children: [
          Container(
            width: 34,
            height: 34,
            decoration: BoxDecoration(
              color: p.softMint,
              borderRadius: BorderRadius.circular(8),
              border: Border.all(color: p.teal.withValues(alpha: 0.45)),
            ),
            child: Icon(Icons.directions_car_rounded, color: p.teal, size: 18),
          ),
          const SizedBox(width: 8),
          Expanded(
            flex: 3,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  'ELMS Drive',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: p.textPrimary,
                    fontSize: 13.5,
                    fontWeight: FontWeight.w800,
                  ),
                ),
                const SizedBox(height: 2),
                DriverFreshnessBadge(
                  isFresh: dataFresh,
                  ageLabel: state.lastSyncAt == null
                      ? 'NO SYNC'
                      : (dataFresh ? 'FRESH' : 'STALE'),
                ),
              ],
            ),
          ),
          const SizedBox(width: 4),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 3),
            decoration: BoxDecoration(
              color: p.surfaceSubtle,
              borderRadius: BorderRadius.circular(6),
              border: Border.all(color: state.registered ? p.emerald : p.border),
            ),
            child: Text(
              state.vehicleId,
              style: TextStyle(
                color: p.textPrimary,
                fontSize: 10.5,
                fontWeight: FontWeight.w800,
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
          ),
          const SizedBox(width: 4),
          Flexible(
            flex: 2,
            child: DriverConnectionBadge(status: ctrl.wsStatus, latencyMs: ctrl.wsLatencyMs),
          ),
          if (!state.isDriveMode)
            IconButton(
              tooltip: 'Voice Assistant',
              constraints: const BoxConstraints(minWidth: 38, minHeight: 48),
              padding: EdgeInsets.zero,
              icon: Icon(Icons.record_voice_over_outlined, color: p.teal, size: 20),
              onPressed: () => _showDriverVoiceSheet(context, p, ctrl),
            ),
          IconButton(
            tooltip: 'Settings',
            constraints: const BoxConstraints(minWidth: 38, minHeight: 48),
            padding: EdgeInsets.zero,
            icon: Icon(Icons.settings_outlined, color: p.textPrimary, size: 20),
            onPressed: () {
              showDialog<void>(
                context: context,
                builder: (_) => DriverSettingsModal(controller: ctrl),
              );
            },
          ),
        ],
      ),
    );
  }

  Widget _buildConsentCard(DriverPalette p, DriverController ctrl) {
    return Container(
      width: double.infinity,
      color: p.amberContainer,
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      child: Row(
        children: [
          Icon(Icons.privacy_tip_outlined, color: p.amber, size: 18),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              'Anonymous participation: shares only vehicle ID & GPS when enabled. No phone or email required.',
              style: TextStyle(color: p.textPrimary, fontSize: 11.5),
            ),
          ),
          TextButton(
            style: TextButton.styleFrom(minimumSize: const Size(56, 40)),
            onPressed: () => ctrl.acceptConsent(true),
            child: const Text('ACCEPT', style: TextStyle(fontWeight: FontWeight.w800)),
          ),
        ],
      ),
    );
  }

  Widget _buildErrorBar(DriverPalette p, DriverController ctrl) {
    return Container(
      width: double.infinity,
      color: p.redContainer,
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
      child: Row(
        children: [
          Icon(Icons.warning_amber_rounded, color: p.red, size: 16),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              ctrl.errorMessage!,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(color: p.textPrimary, fontSize: 11.5),
            ),
          ),
          IconButton(
            constraints: const BoxConstraints(minWidth: 36, minHeight: 36),
            padding: EdgeInsets.zero,
            onPressed: ctrl.clearError,
            icon: Icon(Icons.close, size: 16, color: p.textSecondary),
          ),
        ],
      ),
    );
  }

  Widget _buildMap(DriverPalette p, DriverGuidanceState state) {
    return FlutterMap(
      mapController: _mapController,
      options: MapOptions(
        initialCenter: state.driverLocation,
        initialZoom: 16.0,
      ),
      children: [
        TileLayer(
          urlTemplate: 'https://tile.openstreetmap.org/{z}/{x}/{y}.png',
          userAgentPackageName: 'com.elms.driver',
          errorTileCallback: (_, _, _) {},
          tileBuilder: (context, tileWidget, tile) => p.isDark
              ? ColorFiltered(colorFilter: _lowLightMapFilter, child: tileWidget)
              : tileWidget,
        ),
        if (state.corridorPolygon.length >= 3)
          PolygonLayer(
            polygons: [
              Polygon(
                points: state.corridorPolygon,
                color: p.red.withValues(alpha: 0.22),
                borderColor: p.red.withValues(alpha: 0.85),
                borderStrokeWidth: 2.0,
              ),
            ],
          ),
        if (state.predictedPath.isNotEmpty && state.emergencyLocation != null)
          PolylineLayer(
            polylines: [
              Polyline(
                points: [state.emergencyLocation!, ...state.predictedPath],
                color: p.amber.withValues(alpha: 0.9),
                strokeWidth: 2.5,
              ),
            ],
          ),
        MarkerLayer(
          markers: [
            if (state.emergencyLocation != null)
              Marker(
                point: state.emergencyLocation!,
                width: 34,
                height: 34,
                child: Container(
                  decoration: BoxDecoration(
                    color: p.red,
                    shape: BoxShape.circle,
                    border: Border.all(color: Colors.white, width: 2),
                  ),
                  child: const Icon(Icons.local_hospital, color: Colors.white, size: 17),
                ),
              ),
            Marker(
              point: state.driverLocation,
              width: 32,
              height: 32,
              child: Container(
                decoration: BoxDecoration(
                  color: p.teal,
                  shape: BoxShape.circle,
                  border: Border.all(color: Colors.white, width: 2),
                ),
                child: const Icon(Icons.navigation, color: Colors.white, size: 16),
              ),
            ),
          ],
        ),
        const RichAttributionWidget(
          showFlutterMapAttribution: false,
          attributions: [
            TextSourceAttribution('OpenStreetMap contributors'),
          ],
        ),
      ],
    );
  }

  Widget _buildBottomDeck(
    BuildContext context,
    DriverPalette p,
    DriverController ctrl,
    DriverGuidanceState state,
  ) {
    final actionColor = switch (state.assignedAction) {
      'NO_ALERT' => p.emerald,
      'STAY_IN_LANE' => p.amber,
      _ => p.red,
    };

    return Container(
      padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
      decoration: BoxDecoration(
        color: p.surface,
        border: Border(top: BorderSide(color: p.border)),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              Expanded(
                child: _MetricCard(
                  p: p,
                  title: 'SPEED',
                  child: Text(
                    '${state.speedKmh.toStringAsFixed(0)} km/h',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: p.textPrimary,
                      fontSize: 16,
                      fontWeight: FontWeight.w800,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: _MetricCard(
                  p: p,
                  title: 'OBSTRUCTION',
                  child: ObstructionGauge(
                    score: state.obstructionScore,
                    safetyStatus: state.safetyStatus,
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: _MetricCard(
                  p: p,
                  title: 'SERVER ACTION',
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
                    decoration: BoxDecoration(
                      color: actionColor.withValues(alpha: 0.14),
                      borderRadius: BorderRadius.circular(6),
                      border: Border.all(color: actionColor.withValues(alpha: 0.5)),
                    ),
                    child: Text(
                      state.assignedAction.replaceAll('_', ' '),
                      maxLines: 2,
                      textAlign: TextAlign.center,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: actionColor,
                        fontSize: 9.5,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              Expanded(
                child: SizedBox(
                  height: 48,
                  child: TextField(
                    controller: _vehicleIdController,
                    textCapitalization: TextCapitalization.characters,
                    style: TextStyle(
                      color: p.textPrimary,
                      fontSize: 13,
                      fontWeight: FontWeight.w800,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                    decoration: InputDecoration(
                      contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
                      hintText: 'Vehicle ID (V102)',
                      filled: true,
                      fillColor: p.background,
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(10),
                        borderSide: BorderSide(color: p.border),
                      ),
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 6),
              SizedBox(
                height: 48,
                child: ElevatedButton(
                  style: ElevatedButton.styleFrom(
                    backgroundColor: p.teal,
                    foregroundColor: Colors.white,
                    padding: const EdgeInsets.symmetric(horizontal: 14),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                  ),
                  onPressed: ctrl.busy
                      ? null
                      : () => ctrl.connectVehicle(_vehicleIdController.text),
                  child: const Text(
                    'CONNECT',
                    style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w800),
                  ),
                ),
              ),
              const SizedBox(width: 6),
              SizedBox(
                height: 48,
                child: OutlinedButton.icon(
                  style: OutlinedButton.styleFrom(
                    foregroundColor: p.textPrimary,
                    side: BorderSide(color: p.border),
                    padding: const EdgeInsets.symmetric(horizontal: 10),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                  ),
                  onPressed: () => AlertHistorySheet.show(context, ctrl.history),
                  icon: const Icon(Icons.history, size: 17),
                  label: Text(
                    '${ctrl.history.length}',
                    style: const TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w800,
                      fontFeatures: [FontFeature.tabularFigures()],
                    ),
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              Expanded(
                child: _DriverSwitchTile(
                  p: p,
                  label: 'Live GPS',
                  value: ctrl.liveGpsEnabled,
                  onChanged: ctrl.toggleLiveGps,
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: _DriverSwitchTile(
                  p: p,
                  label: 'Share Location',
                  value: state.locationSharing,
                  onChanged: ctrl.toggleShareLocation,
                ),
              ),
            ],
          ),
          if (ctrl.pendingSyncCount > 0) ...[
            const SizedBox(height: 6),
            Text(
              '${ctrl.pendingSyncCount} offline update(s) queued — will sync with backoff on reconnect.',
              style: TextStyle(color: p.amber, fontSize: 11, fontWeight: FontWeight.w700),
            ),
          ],
        ],
      ),
    );
  }

  void _showDriverVoiceSheet(
    BuildContext context,
    DriverPalette p,
    DriverController ctrl,
  ) {
    final textCtrl = TextEditingController();
    String? lastReply;
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: p.surface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(18)),
      ),
      builder: (ctx) {
        return StatefulBuilder(
          builder: (ctx, setSheetState) {
            Future<void> runCmd(String q) async {
              final res = await ctrl.runVoiceCommand(q);
              setSheetState(() => lastReply = res['reply'] as String?);
            }

            return SafeArea(
              child: Padding(
                padding: EdgeInsets.fromLTRB(
                  16,
                  16,
                  16,
                  16 + MediaQuery.of(ctx).viewInsets.bottom,
                ),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Icon(Icons.record_voice_over_outlined, color: p.teal),
                        const SizedBox(width: 8),
                        Text(
                          'Driver Voice Assistant (Parked)',
                          style: TextStyle(color: p.textPrimary, fontSize: 15.5, fontWeight: FontWeight.w800),
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    Wrap(
                      spacing: 6,
                      runSpacing: 6,
                      children: [
                        'Repeat the advisory',
                        'Why did I receive this advisory',
                        'Show connection status',
                        'Change language to Telugu',
                        'Change language to Tamil',
                        'Stop voice announcements',
                      ].map((cmd) {
                        return ActionChip(
                          label: Text(cmd, style: const TextStyle(fontSize: 11.5)),
                          onPressed: () => runCmd(cmd),
                        );
                      }).toList(),
                    ),
                    const SizedBox(height: 8),
                    Row(
                      children: [
                        Expanded(
                          child: TextField(
                            controller: textCtrl,
                            decoration: const InputDecoration(
                              hintText: 'Speak or type command...',
                              isDense: true,
                              border: OutlineInputBorder(),
                            ),
                            onSubmitted: (v) {
                              runCmd(v);
                              textCtrl.clear();
                            },
                          ),
                        ),
                        const SizedBox(width: 8),
                        ElevatedButton(
                          onPressed: () {
                            runCmd(textCtrl.text);
                            textCtrl.clear();
                          },
                          child: const Text('Run'),
                        ),
                      ],
                    ),
                    if (lastReply != null) ...[
                      const SizedBox(height: 10),
                      Container(
                        width: double.infinity,
                        padding: const EdgeInsets.all(10),
                        decoration: BoxDecoration(
                          color: p.softMint,
                          borderRadius: BorderRadius.circular(10),
                        ),
                        child: Text(lastReply!, style: TextStyle(color: p.textPrimary, fontSize: 12.5)),
                      ),
                    ],
                  ],
                ),
              ),
            );
          },
        );
      },
    );
  }
}

class _MetricCard extends StatelessWidget {
  const _MetricCard({required this.p, required this.title, required this.child});

  final DriverPalette p;
  final String title;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return Container(
      height: 84,
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 6),
      decoration: BoxDecoration(
        color: p.surfaceSubtle,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: p.border),
      ),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Text(
            title,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              color: p.textSecondary,
              fontSize: 9.5,
              fontWeight: FontWeight.w700,
              letterSpacing: 0.6,
            ),
          ),
          Expanded(child: Center(child: child)),
        ],
      ),
    );
  }
}

class _DriverSwitchTile extends StatelessWidget {
  const _DriverSwitchTile({
    required this.p,
    required this.label,
    required this.value,
    required this.onChanged,
  });

  final DriverPalette p;
  final String label;
  final bool value;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) {
    return Container(
      constraints: const BoxConstraints(minHeight: 48),
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
      decoration: BoxDecoration(
        color: p.surfaceSubtle,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(
          color: value ? p.emerald.withValues(alpha: 0.55) : p.amber.withValues(alpha: 0.55),
        ),
      ),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Flexible(
            child: Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                color: p.textPrimary,
                fontSize: 11.5,
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
          Switch.adaptive(
            value: value,
            activeTrackColor: p.emerald,
            materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
            onChanged: onChanged,
          ),
        ],
      ),
    );
  }
}
