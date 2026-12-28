import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart';

import '../core/theme/hud_theme.dart';
import '../models/elms_models.dart';
import '../services/emergency_controller.dart';
import 'animated_vehicle_marker.dart';
import 'corridor_overlay.dart';
import 'directional_cone.dart';
import 'radar_pulse.dart';

/// Show the provisioned or selected response agency, not a generic hospital.
IconData commandEmergencyMapIcon(EmergencyType type) => switch (type) {
  EmergencyType.ambulance => Icons.medical_services_outlined,
  EmergencyType.fire => Icons.local_fire_department_outlined,
  EmergencyType.police => Icons.local_police_outlined,
};

class EmergencyMap extends StatefulWidget {
  const EmergencyMap({
    super.key,
    required this.controller,
    required this.mapController,
    required this.followEmergency,
    required this.onToggleFollow,
    required this.onUserPan,
    required this.topOverlayInset,
    this.previewPoint,
  });

  final EmergencyController controller;
  final MapController mapController;
  final bool followEmergency;
  final VoidCallback onToggleFollow;
  final VoidCallback onUserPan;
  final double topOverlayInset;
  final LatLng? previewPoint;

  @override
  State<EmergencyMap> createState() => _EmergencyMapState();
}

class _EmergencyMapState extends State<EmergencyMap>
    with SingleTickerProviderStateMixin {
  bool _coordExpanded = false;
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

  late final AnimationController _pathAnim = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 2200),
  );

  static const ColorFilter _tacticalDarkFilter = ColorFilter.matrix(<double>[
    -0.86,
    0,
    0,
    0,
    232,
    0,
    -0.86,
    0,
    0,
    232,
    0,
    0,
    -0.76,
    0,
    240,
    0,
    0,
    0,
    1,
    0,
  ]);

  static const ColorFilter _nightContrastFilter = ColorFilter.matrix(<double>[
    -0.96,
    0,
    0,
    0,
    240,
    0,
    -0.96,
    0,
    0,
    240,
    0,
    0,
    -0.88,
    0,
    248,
    0,
    0,
    0,
    1,
    0,
  ]);

  @override
  void initState() {
    super.initState();
    if (widget.controller.corridorFresh) {
      _pathAnim.repeat();
    }
  }

  @override
  void didUpdateWidget(covariant EmergencyMap oldWidget) {
    super.didUpdateWidget(oldWidget);
    final active = widget.controller.corridorFresh;
    if (active && !_pathAnim.isAnimating) {
      _pathAnim.repeat();
    } else if (!active && _pathAnim.isAnimating) {
      _pathAnim.stop();
      _pathAnim.reset();
    }
  }

  @override
  void dispose() {
    _pathAnim.dispose();
    super.dispose();
  }

  void _zoomBy(double delta) {
    try {
      final cam = widget.mapController.camera;
      final nextZoom = (cam.zoom + delta).clamp(11.0, 19.0);
      widget.mapController.move(cam.center, nextZoom);
    } catch (_) {}
  }

  @override
  Widget build(BuildContext context) {
    final ctrl = widget.controller;
    final corridor = ctrl.corridor;

    return Stack(
      children: [
        FlutterMap(
          mapController: widget.mapController,
          options: MapOptions(
            initialCenter: corridor.emergencyLocation,
            initialZoom: 16.5,
            onTap: (_, _) {
              if (ctrl.selectedVehicleId != null) {
                ctrl.selectVehicle(null);
              }
            },
            onPositionChanged: (_, hasGesture) {
              if (hasGesture) {
                widget.onUserPan();
              }
            },
          ),
          children: [
            TileLayer(
              urlTemplate: 'https://tile.openstreetmap.org/{z}/{x}/{y}.png',
              userAgentPackageName: 'com.elms.emergency_app',
              key: ValueKey(_mapRetry),
              errorTileCallback: (_, _, _) => _mapTileFailed(),
              tileBuilder: (context, tileWidget, tile) {
                return switch (ctrl.mapLayer) {
                  MapLayerStyle.tacticalDark => ColorFiltered(
                    colorFilter: _tacticalDarkFilter,
                    child: tileWidget,
                  ),
                  MapLayerStyle.nightContrast => ColorFiltered(
                    colorFilter: _nightContrastFilter,
                    child: tileWidget,
                  ),
                  MapLayerStyle.standardOsm => tileWidget,
                };
              },
            ),
            if (corridor.polygonPoints.isNotEmpty)
              PolygonLayer(
                polygons: CorridorOverlay.buildCorridorPolygons(
                  corridor.polygonPoints,
                ),
              ),
            if (corridor.waypoints.isNotEmpty)
              PolylineLayer(
                polylines: CorridorOverlay.buildPredictedPathPolylines(
                  corridor.emergencyLocation,
                  corridor.waypoints,
                ),
              ),
            if (corridor.waypoints.isNotEmpty)
              AnimatedBuilder(
                animation: _pathAnim,
                builder: (context, _) {
                  return MarkerLayer(
                    markers: CorridorOverlay.buildWaypointMarkers(
                      corridor.waypoints,
                      pulsePhase: _pathAnim.value,
                    ),
                  );
                },
              ),
            MarkerLayer(
              markers: [
                if (widget.previewPoint != null &&
                    widget.previewPoint!.latitude.abs() <= 85)
                  Marker(
                    point: widget.previewPoint!,
                    width: 80,
                    height: 52,
                    child: Column(
                      children: [
                        const Icon(
                          Icons.place,
                          color: HudColors.cyan,
                          size: 32,
                        ),
                        Text(
                          'PREVIEW',
                          style: HudTextStyles.monoSm.copyWith(
                            fontSize: 9,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                      ],
                    ),
                  ),
                if (ctrl.missionDestination != null &&
                    ctrl.missionDestination!.latitude.abs() <= 85.0 &&
                    corridor.active)
                  Marker(
                    point: ctrl.missionDestination!,
                    width: 70,
                    height: 45,
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Icon(
                          Icons.flag_circle_rounded,
                          color: HudColors.cyan,
                          size: 28,
                        ),
                        Text(
                          'DESTINATION',
                          style: HudTextStyles.monoSm.copyWith(fontSize: 8),
                        ),
                      ],
                    ),
                  ),
                for (final v in corridor.vehicles)
                  Marker(
                    point: v.latLng,
                    width: 96,
                    height: 52,
                    alignment: Alignment.center,
                    child: AnimatedVehicleMarker(
                      vehicle: v,
                      selected: ctrl.selectedVehicleId == v.vehicleId,
                      onTap: () => ctrl.selectVehicle(v.vehicleId),
                    ),
                  ),
                if (ctrl.hasKnownPosition)
                  Marker(
                    point: corridor.emergencyLocation,
                    width: 92,
                    height: 92,
                    alignment: Alignment.center,
                    child: _EmergencyUnitMarker(
                      vehicleId: corridor.emergencyId,
                      emergencyType: ctrl.emergencyType,
                      headingDeg: corridor.heading,
                      active: ctrl.corridorFresh,
                      showHeading:
                          ctrl.corridorFresh ||
                          (!corridor.active && ctrl.realGpsEnabled),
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
            top: widget.topOverlayInset + 64,
            left: 12,
            right: 70,
            child: Material(
              color: HudColors.surface.withValues(alpha: .96),
              borderRadius: BorderRadius.circular(12),
              child: Padding(
                padding: const EdgeInsets.all(8),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text(
                      'MAP UNAVAILABLE',
                      style: TextStyle(
                        color: HudColors.amber,
                        fontSize: 11,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                    const Text(
                      'Road tiles missing. Schematic only.',
                      style: TextStyle(fontSize: 11),
                    ),
                    TextButton(
                      onPressed: () => setState(() {
                        _mapRetry++;
                        _mapUnavailable = false;
                      }),
                      child: const Text('Retry map'),
                    ),
                  ],
                ),
              ),
            ),
          ),
        // Compact Expandable Telemetry Coordinate Pill (top-left below header)
        Positioned(
          top: widget.topOverlayInset + 10,
          left: 12,
          child: _ExpandableCoordPill(
            corridor: corridor,
            expanded: _coordExpanded,
            simEnabled: ctrl.simEnabled,
            realGpsEnabled: ctrl.realGpsEnabled,
            gpsAvailable: ctrl.gpsStatus.available,
            hasKnownPosition: ctrl.hasKnownPosition,
            corridorFresh: ctrl.corridorFresh,
            lastUpdatedAt: corridor.active
                ? ctrl.lastCorridorUpdateAt
                : ctrl.lastGpsObserved,
            onToggle: () => setState(() => _coordExpanded = !_coordExpanded),
          ),
        ),

        // Floating Map Control Rail (right side)
        Positioned(
          top: widget.topOverlayInset + 10,
          right: 12,
          child: _FloatingMapControls(
            followEmergency: widget.followEmergency,
            layerLabel: ctrl.mapLayer.label,
            onToggleFollow: widget.onToggleFollow,
            onRecenter: () {
              try {
                widget.mapController.move(corridor.emergencyLocation, 16.5);
              } catch (_) {}
            },
            onZoomIn: () => _zoomBy(0.8),
            onZoomOut: () => _zoomBy(-0.8),
            onCycleLayer: ctrl.cycleMapLayer,
          ),
        ),
      ],
    );
  }
}

class _EmergencyUnitMarker extends StatelessWidget {
  const _EmergencyUnitMarker({
    required this.vehicleId,
    required this.emergencyType,
    required this.headingDeg,
    required this.active,
    this.showHeading = true,
  });

  final String vehicleId;
  final EmergencyType emergencyType;
  final double headingDeg;
  final bool active;
  final bool showHeading;

  @override
  Widget build(BuildContext context) {
    final accent = active ? HudColors.crimson : HudColors.cyan;
    return Stack(
      alignment: Alignment.center,
      children: [
        RadarPulse(active: active, size: 88, color: HudColors.crimson),
        if (showHeading)
          DirectionalCone(headingDeg: headingDeg, size: 82, color: accent),
        Container(
          width: 30,
          height: 30,
          decoration: BoxDecoration(
            color: accent,
            shape: BoxShape.circle,
            border: Border.all(color: Colors.white, width: 2.0),
          ),
          child: Icon(
            active
                ? commandEmergencyMapIcon(emergencyType)
                : Icons.navigation_rounded,
            key: const ValueKey('command-map-agency-icon'),
            size: 15,
            color: active ? Colors.white : HudColors.background,
          ),
        ),
        Positioned(
          bottom: 2,
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
            decoration: BoxDecoration(
              color: HudColors.background.withValues(alpha: 0.92),
              borderRadius: BorderRadius.circular(4),
              border: Border.all(color: accent.withValues(alpha: 0.7)),
            ),
            child: Text(
              vehicleId,
              style: HudTextStyles.monoSm.copyWith(
                color: HudColors.textPrimary,
                fontSize: 8.5,
                fontWeight: FontWeight.w800,
              ),
            ),
          ),
        ),
      ],
    );
  }
}

class _ExpandableCoordPill extends StatelessWidget {
  const _ExpandableCoordPill({
    required this.corridor,
    required this.expanded,
    required this.simEnabled,
    required this.realGpsEnabled,
    required this.gpsAvailable,
    required this.lastUpdatedAt,
    required this.hasKnownPosition,
    required this.corridorFresh,
    required this.onToggle,
  });

  final CorridorState corridor;
  final bool expanded;
  final bool simEnabled;
  final bool realGpsEnabled;
  final bool gpsAvailable;
  final DateTime? lastUpdatedAt;
  final bool hasKnownPosition;
  final bool corridorFresh;
  final VoidCallback onToggle;

  @override
  Widget build(BuildContext context) {
    final sourceLabel = simEnabled
        ? 'SIMULATION'
        : (corridorFresh && !realGpsEnabled
              ? 'DEMO POSITION'
              : !hasKnownPosition
              ? 'NO FIX'
              : corridorFresh
              ? 'LIVE GPS'
              : corridor.active
              ? 'LAST KNOWN'
              : realGpsEnabled
              ? 'DEVICE GPS'
              : 'STANDBY');
    final sourceColor =
        simEnabled || !hasKnownPosition || (corridor.active && !corridorFresh)
        ? HudColors.amber
        : (realGpsEnabled ? HudColors.emerald : HudColors.slate);

    final freshness = lastUpdatedAt == null
        ? 'NO FIX'
        : '${DateTime.now().difference(lastUpdatedAt!).inSeconds}s ago';

    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: onToggle,
        borderRadius: BorderRadius.circular(10),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 180),
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
          decoration: BoxDecoration(
            color: HudColors.surface.withValues(alpha: 0.90),
            borderRadius: BorderRadius.circular(10),
            border: Border.all(color: HudColors.border),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Container(
                    width: 6,
                    height: 6,
                    decoration: BoxDecoration(
                      color: sourceColor,
                      shape: BoxShape.circle,
                    ),
                  ),
                  const SizedBox(width: 6),
                  Text(
                    !hasKnownPosition
                        ? 'Position unavailable'
                        : '${corridor.active && !corridorFresh ? 'LAST · ' : ''}${corridor.emergencyLocation.latitude.toStringAsFixed(5)}, '
                              '${corridor.emergencyLocation.longitude.toStringAsFixed(5)}',
                    style: HudTextStyles.monoSm.copyWith(
                      color: HudColors.textPrimary,
                      fontSize: 10.5,
                    ),
                  ),
                  const SizedBox(width: 4),
                  Icon(
                    expanded ? Icons.expand_less : Icons.expand_more,
                    size: 14,
                    color: HudColors.textSecondary,
                  ),
                ],
              ),
              if (expanded) ...[
                const SizedBox(height: 6),
                Text(
                  'HDG ${hasKnownPosition ? corridor.heading.toStringAsFixed(0) : '--'}°  ·  SRC $sourceLabel',
                  style: HudTextStyles.monoSm.copyWith(
                    color: sourceColor,
                    fontSize: 10,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  'FRESHNESS: $freshness  ·  GPS: ${gpsAvailable ? "READY" : "OFF"}',
                  style: HudTextStyles.monoSm.copyWith(fontSize: 9.5),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class _FloatingMapControls extends StatelessWidget {
  const _FloatingMapControls({
    required this.followEmergency,
    required this.layerLabel,
    required this.onToggleFollow,
    required this.onRecenter,
    required this.onZoomIn,
    required this.onZoomOut,
    required this.onCycleLayer,
  });

  final bool followEmergency;
  final String layerLabel;
  final VoidCallback onToggleFollow;
  final VoidCallback onRecenter;
  final VoidCallback onZoomIn;
  final VoidCallback onZoomOut;
  final VoidCallback onCycleLayer;

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: BoxDecoration(
        color: HudColors.surface.withValues(alpha: 0.90),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: HudColors.border),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          _MapCtrlBtn(
            tooltip: followEmergency ? 'Following Vehicle' : 'Follow Paused',
            icon: followEmergency
                ? Icons.gps_fixed_rounded
                : Icons.gps_not_fixed_rounded,
            color: followEmergency ? HudColors.cyan : HudColors.textSecondary,
            onTap: onToggleFollow,
          ),
          const Divider(height: 1, thickness: 1, color: HudColors.border),
          _MapCtrlBtn(
            tooltip: 'Recenter',
            icon: Icons.my_location_rounded,
            color: HudColors.textPrimary,
            onTap: onRecenter,
          ),
          const Divider(height: 1, thickness: 1, color: HudColors.border),
          _MapCtrlBtn(
            tooltip: 'Zoom In',
            icon: Icons.add_rounded,
            color: HudColors.textPrimary,
            onTap: onZoomIn,
          ),
          const Divider(height: 1, thickness: 1, color: HudColors.border),
          _MapCtrlBtn(
            tooltip: 'Zoom Out',
            icon: Icons.remove_rounded,
            color: HudColors.textPrimary,
            onTap: onZoomOut,
          ),
          const Divider(height: 1, thickness: 1, color: HudColors.border),
          _MapCtrlBtn(
            tooltip: 'Layer: $layerLabel',
            icon: Icons.layers_outlined,
            color: HudColors.textSecondary,
            onTap: onCycleLayer,
          ),
        ],
      ),
    );
  }
}

class _MapCtrlBtn extends StatelessWidget {
  const _MapCtrlBtn({
    required this.tooltip,
    required this.icon,
    required this.color,
    required this.onTap,
  });

  final String tooltip;
  final IconData icon;
  final Color color;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: tooltip,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(8),
        child: SizedBox(
          width: 40,
          height: 38,
          child: Icon(icon, size: 18, color: color),
        ),
      ),
    );
  }
}
