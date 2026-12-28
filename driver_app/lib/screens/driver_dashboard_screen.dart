import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';

import '../models/driver_models.dart';
import '../services/driver_controller.dart';
import '../theme/driver_hud_theme.dart';
import '../widgets/action_banner.dart';
import '../widgets/alert_history_sheet.dart';
import '../widgets/driver_connection_badge.dart';
import '../widgets/driver_settings_modal.dart';
import '../widgets/obstruction_gauge.dart';

class DriverDashboardScreen extends StatefulWidget {
  const DriverDashboardScreen({super.key, required this.controller});

  final DriverController controller;

  @override
  State<DriverDashboardScreen> createState() => _DriverDashboardScreenState();
}

class _DriverDashboardScreenState extends State<DriverDashboardScreen> {
  final MapController _mapController = MapController();
  bool _mapUnavailable = false;
  bool _mapErrorScheduled = false;
  int _mapRetry = 0;

  void _mapTileFailed() {
    if (!mounted || _mapUnavailable || _mapErrorScheduled) return;
    _mapErrorScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _mapErrorScheduled = false;
      if (mounted && !_mapUnavailable) setState(() => _mapUnavailable = true);
    });
  }

  late final TextEditingController _vehicleIdController;

  @override
  void initState() {
    super.initState();
    _vehicleIdController = TextEditingController(
      text: widget.controller.state.vehicleId,
    );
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
        final ctrl = widget.controller;
        final state = ctrl.state;

        return Scaffold(
          backgroundColor: DriverHudColors.background,
          body: SafeArea(
            child: Column(
              children: [
                _buildHeader(context, ctrl, state),
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 5,
                  ),
                  color: DriverHudColors.surface,
                  child: Text(
                    ctrl.modeLabel,
                    style: const TextStyle(
                      fontSize: 10,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
                if (ctrl.secureMode && !state.registered && !ctrl.leavePending)
                  const Padding(
                    padding: EdgeInsets.symmetric(horizontal: 12, vertical: 4),
                    child: Text(
                      'Share live GPS only if you choose. Enable GPS, then join to get nearby emergency advisories.',
                      style: TextStyle(
                        fontSize: 11,
                        color: DriverHudColors.textSecondary,
                      ),
                    ),
                  ),
                if (ctrl.errorMessage != null) _buildErrorBar(ctrl),
                Expanded(child: _buildMap(state)),
                Padding(
                  padding: const EdgeInsets.fromLTRB(12, 10, 12, 8),
                  child: ActionBanner(
                    state: state,
                    busy: ctrl.busy,
                    onAcknowledge: ctrl.acknowledgeCurrentAlert,
                  ),
                ),
                _buildBottomDeck(context, ctrl, state),
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _buildHeader(
    BuildContext context,
    DriverController ctrl,
    DriverGuidanceState state,
  ) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
      decoration: const BoxDecoration(
        color: DriverHudColors.surface,
        border: Border(bottom: BorderSide(color: DriverHudColors.border)),
      ),
      child: Row(
        children: [
          Container(
            padding: const EdgeInsets.all(6),
            decoration: BoxDecoration(
              color: DriverHudColors.indigo.withValues(alpha: 0.16),
              borderRadius: BorderRadius.circular(8),
              border: Border.all(
                color: DriverHudColors.indigo.withValues(alpha: 0.5),
              ),
            ),
            child: const Icon(
              Icons.directions_car,
              color: DriverHudColors.indigo,
              size: 17,
            ),
          ),
          const SizedBox(width: 8),
          const Expanded(
            child: Text(
              'ELMS DRIVE',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                color: DriverHudColors.textPrimary,
                fontSize: 13,
                fontWeight: FontWeight.w800,
              ),
            ),
          ),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
            decoration: BoxDecoration(
              color: DriverHudColors.background,
              borderRadius: BorderRadius.circular(6),
              border: Border.all(
                color: state.registered
                    ? DriverHudColors.emerald
                    : DriverHudColors.border,
              ),
            ),
            child: Text(
              state.vehicleId,
              style: const TextStyle(
                color: DriverHudColors.textPrimary,
                fontSize: 11,
                fontWeight: FontWeight.w800,
              ),
            ),
          ),
          const SizedBox(width: 6),
          Flexible(
            child: DriverConnectionBadge(
              status: ctrl.wsStatus,
              latencyMs: ctrl.wsLatencyMs,
            ),
          ),
          IconButton(
            tooltip: 'Settings',
            visualDensity: VisualDensity.compact,
            padding: const EdgeInsets.all(6),
            constraints: const BoxConstraints(minWidth: 34, minHeight: 34),
            icon: const Icon(
              Icons.settings_outlined,
              color: DriverHudColors.textSecondary,
              size: 19,
            ),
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

  Widget _buildErrorBar(DriverController ctrl) {
    return Container(
      width: double.infinity,
      color: DriverHudColors.crimson.withValues(alpha: 0.18),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
      child: Row(
        children: [
          const Icon(
            Icons.warning_amber_rounded,
            color: DriverHudColors.crimson,
            size: 16,
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              ctrl.errorMessage!,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                color: DriverHudColors.textPrimary,
                fontSize: 11,
              ),
            ),
          ),
          if (ctrl.leavePending)
            TextButton(onPressed: ctrl.retryOptOut, child: const Text('RETRY'))
          else
            InkWell(
              onTap: ctrl.clearError,
              child: const Icon(
                Icons.close,
                size: 16,
                color: DriverHudColors.textSecondary,
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildMap(DriverGuidanceState state) {
    return Stack(
      children: [
        FlutterMap(
          mapController: _mapController,
          options: MapOptions(
            initialCenter: state.driverLocation,
            initialZoom: 16.0,
          ),
          children: [
            TileLayer(
              urlTemplate: 'https://tile.openstreetmap.org/{z}/{x}/{y}.png',
              userAgentPackageName: 'com.elms.driver',
              key: ValueKey(_mapRetry),
              errorTileCallback: (_, _, _) => _mapTileFailed(),
            ),
            if (state.corridorPolygon.length >= 3)
              PolygonLayer(
                polygons: [
                  Polygon(
                    points: state.corridorPolygon,
                    color: DriverHudColors.crimson.withValues(alpha: 0.24),
                    borderColor: DriverHudColors.crimson.withValues(
                      alpha: 0.85,
                    ),
                    borderStrokeWidth: 2.0,
                  ),
                ],
              ),
            if (state.predictedPath.isNotEmpty &&
                state.emergencyLocation != null)
              PolylineLayer(
                polylines: [
                  Polyline(
                    points: [state.emergencyLocation!, ...state.predictedPath],
                    color: DriverHudColors.amber.withValues(alpha: 0.85),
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
                        color: DriverHudColors.crimson,
                        shape: BoxShape.circle,
                        border: Border.all(color: Colors.white, width: 2),
                      ),
                      child: const Icon(
                        Icons.local_hospital,
                        color: Colors.white,
                        size: 17,
                      ),
                    ),
                  ),
                if (widget.controller.hasKnownLocation)
                  Marker(
                    point: state.driverLocation,
                    width: 32,
                    height: 32,
                    child: Container(
                      decoration: BoxDecoration(
                        color: DriverHudColors.indigo,
                        shape: BoxShape.circle,
                        border: Border.all(color: Colors.white, width: 2),
                      ),
                      child: const Icon(
                        Icons.navigation,
                        color: Colors.white,
                        size: 16,
                      ),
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
        ),
        if (_mapUnavailable)
          Positioned.fill(
            child: ColoredBox(
              color: DriverHudColors.background,
              child: Center(
                child: SingleChildScrollView(
                  padding: const EdgeInsets.all(12),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Icon(
                        Icons.map_outlined,
                        color: DriverHudColors.amber,
                        size: 25,
                      ),
                      const Text(
                        'MAP UNAVAILABLE',
                        style: TextStyle(
                          fontWeight: FontWeight.w800,
                          color: DriverHudColors.amber,
                          fontSize: 12,
                        ),
                      ),
                      const Text(
                        'Road map could not load. Follow actual road conditions; guidance status remains below.',
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          fontSize: 11,
                          color: DriverHudColors.textSecondary,
                        ),
                      ),
                      TextButton(
                        onPressed: () => setState(() {
                          _mapRetry++;
                          _mapUnavailable = false;
                        }),
                        child: const Text('Retry map when safe'),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        if (!_mapUnavailable && !widget.controller.hasKnownLocation)
          const Positioned(
            top: 8,
            left: 8,
            right: 8,
            child: Text(
              'Waiting for device location',
              textAlign: TextAlign.center,
              style: TextStyle(
                fontWeight: FontWeight.w700,
                fontSize: 11,
                color: DriverHudColors.amber,
              ),
            ),
          ),
      ],
    );
  }

  Widget _buildBottomDeck(
    BuildContext context,
    DriverController ctrl,
    DriverGuidanceState state,
  ) {
    final actionColor = switch (state.assignedAction) {
      'NO_ALERT' => DriverHudColors.slate,
      'STAY_IN_LANE' || 'GENERAL_WARNING' => DriverHudColors.amber,
      _ => DriverHudColors.crimson,
    };

    return Container(
      padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
      decoration: const BoxDecoration(
        color: DriverHudColors.surface,
        border: Border(top: BorderSide(color: DriverHudColors.border)),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          // 3 Live Telemetry Metric Cards
          Row(
            children: [
              Expanded(
                child: _MetricCard(
                  title: 'SPEED',
                  child: Text(
                    ctrl.hasKnownLocation
                        ? '${state.speedKmh.toStringAsFixed(0)} km/h'
                        : '— km/h',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      color: DriverHudColors.textPrimary,
                      fontSize: 16,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: _MetricCard(
                  title: 'OBSTRUCTION',
                  child:
                      !state.isActionable ||
                          state.assignedAction == 'GENERAL_WARNING' ||
                          state.safetyStatus == 'MULTIPLE_EMERGENCIES'
                      ? Text(
                          state.safetyStatus == 'MULTIPLE_EMERGENCIES'
                              ? 'MULTIPLE\nMISSIONS'
                              : state.assignedAction == 'GENERAL_WARNING'
                              ? 'GENERAL\nCAUTION'
                              : '—',
                          textAlign: TextAlign.center,
                          style: const TextStyle(
                            color: DriverHudColors.textSecondary,
                            fontWeight: FontWeight.w800,
                            fontSize: 12,
                          ),
                        )
                      : ObstructionGauge(
                          score: state.obstructionScore,
                          safetyStatus: state.safetyStatus,
                        ),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: _MetricCard(
                  title: 'TARGET ACTION',
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 6,
                      vertical: 4,
                    ),
                    decoration: BoxDecoration(
                      color: actionColor.withValues(alpha: 0.16),
                      borderRadius: BorderRadius.circular(6),
                      border: Border.all(
                        color: actionColor.withValues(alpha: 0.6),
                      ),
                    ),
                    child: Text(
                      state.assignedAction == 'NO_ALERT'
                          ? 'NO ADVISORY'
                          : state.assignedAction.replaceAll('_', ' '),
                      maxLines: 2,
                      textAlign: TextAlign.center,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: actionColor,
                        fontSize: 9,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          // Vehicle ID + Connect + History button
          Row(
            children: [
              Expanded(
                child: SizedBox(
                  height: 38,
                  child: TextField(
                    controller: _vehicleIdController,
                    textCapitalization: TextCapitalization.characters,
                    style: const TextStyle(
                      color: DriverHudColors.textPrimary,
                      fontSize: 12,
                      fontWeight: FontWeight.w700,
                    ),
                    decoration: InputDecoration(
                      contentPadding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 6,
                      ),
                      hintText: 'Vehicle ID (V102)',
                      filled: true,
                      fillColor: DriverHudColors.background,
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(8),
                        borderSide: const BorderSide(
                          color: DriverHudColors.border,
                        ),
                      ),
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 6),
              SizedBox(
                height: 38,
                child: ElevatedButton(
                  style: ElevatedButton.styleFrom(
                    backgroundColor: DriverHudColors.indigo,
                    foregroundColor: Colors.white,
                    padding: const EdgeInsets.symmetric(horizontal: 12),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(8),
                    ),
                  ),
                  onPressed: ctrl.busy || (ctrl.secureMode && state.registered)
                      ? null
                      : () => ctrl.connectVehicle(_vehicleIdController.text),
                  child: Text(
                    ctrl.secureMode
                        ? (state.registered ? 'JOINED' : 'JOIN')
                        : 'CONNECT',
                    style: const TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 6),
              SizedBox(
                height: 38,
                child: OutlinedButton.icon(
                  style: OutlinedButton.styleFrom(
                    foregroundColor: DriverHudColors.textPrimary,
                    side: const BorderSide(color: DriverHudColors.border),
                    padding: const EdgeInsets.symmetric(horizontal: 8),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(8),
                    ),
                  ),
                  onPressed: AlertHistorySheet.canReview(ctrl)
                      ? () => AlertHistorySheet.show(context, ctrl)
                      : null,
                  icon: const Icon(Icons.history, size: 15),
                  label: Text(
                    '${ctrl.history.length}',
                    style: const TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          // Live GPS + Share Location switches
          Row(
            children: [
              Expanded(
                child: _DriverSwitchTile(
                  label: 'Live GPS',
                  value: ctrl.liveGpsEnabled,
                  onChanged: ctrl.toggleLiveGps,
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: _DriverSwitchTile(
                  label: ctrl.secureMode
                      ? 'Share GPS · Opt in'
                      : 'Share Location',
                  value: state.locationSharing,
                  onChanged: ctrl.toggleShareLocation,
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _MetricCard extends StatelessWidget {
  const _MetricCard({required this.title, required this.child});

  final String title;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return Container(
      height: 88,
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 6),
      decoration: BoxDecoration(
        color: DriverHudColors.background,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: DriverHudColors.border),
      ),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Text(
            title,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(
              color: DriverHudColors.textSecondary,
              fontSize: 9,
              fontWeight: FontWeight.w700,
              letterSpacing: 0.7,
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
    required this.label,
    required this.value,
    required this.onChanged,
  });

  final String label;
  final bool value;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
      decoration: BoxDecoration(
        color: DriverHudColors.background,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(
          color: value
              ? DriverHudColors.emerald.withValues(alpha: 0.55)
              : DriverHudColors.amber.withValues(alpha: 0.55),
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
              style: const TextStyle(
                color: DriverHudColors.textPrimary,
                fontSize: 11,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
          Transform.scale(
            scale: 0.82,
            child: Switch.adaptive(
              value: value,
              activeTrackColor: DriverHudColors.emerald,
              materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
              onChanged: onChanged,
            ),
          ),
        ],
      ),
    );
  }
}
