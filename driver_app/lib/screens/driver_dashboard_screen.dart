import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart';

import '../services/driver_ws_service.dart';

import '../models/driver_models.dart';
import '../services/driver_controller.dart';
import '../theme/driver_hud_theme.dart';
import '../widgets/action_banner.dart';
import '../widgets/alert_history_sheet.dart';
import '../widgets/driver_connection_badge.dart';
import '../widgets/driver_place_picker.dart';
import '../widgets/driver_settings_modal.dart';
import '../widgets/obstruction_gauge.dart';

/// The map and advisory banner must identify the same response agency.
IconData driverEmergencyMapIcon(String emergencyType) =>
    switch (emergencyType) {
      'AMBULANCE' => Icons.medical_services_outlined,
      'FIRE' => Icons.local_fire_department_outlined,
      'POLICE' => Icons.local_police_outlined,
      _ => Icons.warning_amber_rounded,
    };

class DriverDashboardScreen extends StatefulWidget {
  const DriverDashboardScreen({super.key, required this.controller});

  final DriverController controller;

  @override
  State<DriverDashboardScreen> createState() => _DriverDashboardScreenState();
}

class _DriverDashboardScreenState extends State<DriverDashboardScreen> {
  final MapController _mapController = MapController();
  bool _mapUnavailable = false;
  bool _followDriver = true;
  LatLng? _lastMapPosition;
  LatLng? _previewPoint;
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
    final position = widget.controller.state.driverLocation;
    if (_followDriver && _lastMapPosition != position) {
      _lastMapPosition = position;
      try {
        _mapController.move(position, _mapController.camera.zoom);
      } catch (_) {}
    }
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

        final leading = <Widget>[
          _buildHeader(context, ctrl, state),
          Container(
            width: double.infinity,
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 5),
            color: DriverHudColors.surface,
            child: Text(
              "${state.citizenMode ? 'CITIZEN' : 'DRIVER'} · ${ctrl.modeLabel}",
              style: const TextStyle(fontSize: 10, fontWeight: FontWeight.w700),
            ),
          ),
          if (!state.registered && !state.isActionable)
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 6, 12, 6),
              child: SizedBox(
                width: double.infinity,
                child: SegmentedButton<bool>(
                  key: const ValueKey('participation-mode'),
                  showSelectedIcon: false,
                  segments: const [
                    ButtonSegment(
                      value: false,
                      label: Text('Driver / rider'),
                      icon: Icon(Icons.directions_car_outlined),
                    ),
                    ButtonSegment(
                      value: true,
                      label: Text('Citizen'),
                      icon: Icon(Icons.directions_walk),
                    ),
                  ],
                  selected: {state.citizenMode},
                  onSelectionChanged: ctrl.busy || !ctrl.canConfigureWhileParked
                      ? null
                      : (values) => ctrl.setCitizenMode(values.first),
                ),
              ),
            ),
          if (ctrl.wsStatus != DriverWsStatus.connected && !state.registered)
            _connectionPrompt(context, ctrl),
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
        ];
        final trailing = <Widget>[
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 10, 12, 8),
            child: ActionBanner(
              state: state,
              busy: ctrl.busy,
              onAcknowledge: ctrl.acknowledgeCurrentAlert,
              language: ctrl.alertLanguage,
            ),
          ),
          _buildBottomDeck(context, ctrl, state),
        ];
        return Scaffold(
          backgroundColor: DriverHudColors.background,
          body: SafeArea(
            child: LayoutBuilder(
              builder: (context, constraints) {
                final compact =
                    MediaQuery.viewInsetsOf(context).bottom > 0 ||
                    constraints.maxHeight <
                        (state.registered && ctrl.alertLanguage == "en"
                            ? 700
                            : 790);
                if (compact) {
                  return SingleChildScrollView(
                    physics: state.isActionable
                        ? const ClampingScrollPhysics()
                        : const BouncingScrollPhysics(
                            parent: AlwaysScrollableScrollPhysics(),
                          ),
                    child: Column(
                      children: [
                        ...leading,
                        if (state.isActionable) trailing.first,
                        SizedBox(height: 210, child: _buildMap(state)),
                        if (!state.isActionable) trailing.first,
                        trailing.last,
                      ],
                    ),
                  );
                }
                return Column(
                  children: [
                    ...leading,
                    if (state.isActionable) trailing.first,
                    Expanded(child: _buildMap(state)),
                    if (!state.isActionable) trailing.first,
                    trailing.last,
                  ],
                );
              },
            ),
          ),
        );
      },
    );
  }

  Future<void> _openPlaceSearch() async {
    if (!DriverPlacePicker.permitted(widget.controller)) return;
    final point = await showDialog<LatLng>(
      context: context,
      builder: (_) => DriverPlacePicker(controller: widget.controller),
    );
    if (!mounted ||
        point == null ||
        !DriverPlacePicker.permitted(widget.controller))
      return;
    setState(() {
      _followDriver = false;
      _previewPoint = point;
    });
    if (point.latitude.abs() <= 85) {
      try {
        _mapController.move(point, 15);
      } catch (_) {}
    }
  }

  void _openSettings(BuildContext context, DriverController ctrl) {
    showDialog<void>(
      context: context,
      builder: (_) => DriverSettingsModal(controller: ctrl),
    );
  }

  Widget _connectionPrompt(BuildContext context, DriverController ctrl) {
    return Container(
      color: DriverHudColors.surfaceElevated,
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 2),
      child: Row(
        children: [
          const Icon(Icons.link_off, color: DriverHudColors.amber, size: 19),
          const SizedBox(width: 6),
          Expanded(
            child: Text(
              ctrl.backendHost == DriverController.defaultHost
                  ? 'Emulator address only · phone needs server setup'
                  : 'Connect to ELMS for live emergency alerts',
              style: const TextStyle(
                fontSize: 11,
                color: DriverHudColors.textPrimary,
              ),
            ),
          ),
          TextButton(
            onPressed: () => _openSettings(context, ctrl),
            child: const Text('Set up server'),
          ),
        ],
      ),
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
            child: Icon(
              state.citizenMode ? Icons.directions_walk : Icons.directions_car,
              color: DriverHudColors.indigo,
              size: 17,
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              state.citizenMode ? 'ELMS CITIZEN' : 'ELMS DRIVE',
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
            onPressed: () => _openSettings(context, ctrl),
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
            onPositionChanged: (_, gesture) {
              if (gesture && _followDriver)
                setState(() => _followDriver = false);
            },
          ),
          children: [
            TileLayer(
              urlTemplate: 'https://tile.openstreetmap.org/{z}/{x}/{y}.png',
              userAgentPackageName: 'com.elms.driver_app',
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
                if (_previewPoint != null &&
                    _previewPoint!.latitude.abs() <= 85)
                  Marker(
                    point: _previewPoint!,
                    width: 76,
                    height: 48,
                    child: Column(
                      children: [
                        const Icon(
                          Icons.place,
                          size: 30,
                          color: DriverHudColors.indigo,
                        ),
                        const Text(
                          'PREVIEW',
                          style: TextStyle(
                            fontSize: 9,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                      ],
                    ),
                  ),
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
                      child: Icon(
                        driverEmergencyMapIcon(state.emergencyType),
                        key: const ValueKey('emergency-map-agency-icon'),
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
                      child: Icon(
                        state.citizenMode
                            ? Icons.directions_walk
                            : Icons.navigation,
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
          Positioned(
            top: 8,
            left: 8,
            right: 60,
            child: Material(
              color: DriverHudColors.surface.withValues(alpha: .96),
              borderRadius: BorderRadius.circular(12),
              child: Row(
                children: [
                  const Expanded(
                    child: Padding(
                      padding: EdgeInsets.all(8),
                      child: Text(
                        'MAP UNAVAILABLE · schematic only',
                        style: TextStyle(
                          color: DriverHudColors.amber,
                          fontSize: 11,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                  ),
                  IconButton(
                    tooltip: 'Retry map',
                    onPressed: () => setState(() {
                      _mapRetry++;
                      _mapUnavailable = false;
                    }),
                    icon: const Icon(Icons.refresh),
                  ),
                ],
              ),
            ),
          ),
        Positioned(
          top: 8,
          right: 8,
          child: Material(
            color: DriverHudColors.surface,
            borderRadius: BorderRadius.circular(12),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                IconButton(
                  tooltip: 'Search places when parked',
                  onPressed: DriverPlacePicker.permitted(widget.controller)
                      ? _openPlaceSearch
                      : null,
                  icon: const Icon(Icons.search, color: DriverHudColors.indigo),
                ),
                IconButton(
                  tooltip: 'Recenter and follow',
                  onPressed: () {
                    setState(() {
                      _followDriver = true;
                      _previewPoint = null;
                    });
                    try {
                      _mapController.move(state.driverLocation, 16);
                    } catch (_) {}
                  },
                  icon: Icon(
                    _followDriver
                        ? Icons.my_location
                        : Icons.location_searching,
                    color: DriverHudColors.indigo,
                  ),
                ),
              ],
            ),
          ),
        ),
        if (!_mapUnavailable && !widget.controller.hasKnownLocation)
          const Positioned(
            top: 8,
            left: 8,
            right: 60,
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
                  title: state.citizenMode ? 'STATUS' : 'SPEED',
                  child: Text(
                    state.citizenMode
                        ? (state.registered ? 'JOINED' : 'NOT JOINED')
                        : ctrl.hasKnownLocation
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
                  title: state.citizenMode ? 'AWARENESS' : 'OBSTRUCTION',
                  child:
                      state.citizenMode ||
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
                  title: 'ROAD STATUS',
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
                          : state.citizenMode
                          ? 'STAY ALERT'
                          : 'YIELD SAFELY',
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
                      hintText: state.citizenMode
                          ? 'Participant ID'
                          : 'Vehicle ID (V102)',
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
