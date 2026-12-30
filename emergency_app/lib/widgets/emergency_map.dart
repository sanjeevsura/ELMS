import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart';

import '../core/theme/hud_theme.dart';
import '../models/elms_models.dart';
import '../services/emergency_controller.dart';
import 'animated_vehicle_marker.dart';
import 'corridor_overlay.dart';
import 'directional_cone.dart';

class EmergencyMap extends StatefulWidget {
  const EmergencyMap({
    super.key,
    required this.controller,
    required this.mapController,
    required this.followEmergency,
    required this.onToggleFollow,
    required this.onUserPan,
    required this.topOverlayInset,
    this.onLongPressPickDestination,
  });

  final EmergencyController controller;
  final MapController mapController;
  final bool followEmergency;
  final VoidCallback onToggleFollow;
  final VoidCallback onUserPan;
  final double topOverlayInset;
  final void Function(LatLng latLng)? onLongPressPickDestination;

  @override
  State<EmergencyMap> createState() => _EmergencyMapState();
}

class _EmergencyMapState extends State<EmergencyMap> {
  bool _coordExpanded = false;

  static const ColorFilter _crispSageFilter = ColorFilter.matrix(<double>[
    0.94, 0, 0, 0, 4,
    0, 0.98, 0, 0, 6,
    0, 0, 0.92, 0, 2,
    0, 0, 0, 1, 0,
  ]);

  static const ColorFilter _lowLightOliveFilter = ColorFilter.matrix(<double>[
    -0.78, 0, 0, 0, 215,
    0, -0.74, 0, 0, 218,
    0, 0, -0.80, 0, 210,
    0, 0, 0, 1, 0,
  ]);

  void _zoomBy(double delta) {
    try {
      final cam = widget.mapController.camera;
      final nextZoom = (cam.zoom + delta).clamp(11.0, 19.0);
      widget.mapController.move(cam.center, nextZoom);
    } catch (_) {}
  }

  @override
  Widget build(BuildContext context) {
    final p = ElmsPalette.of(context);
    final ctrl = widget.controller;
    final corridor = ctrl.corridor;
    final uncertM = corridor.gpsUncertaintyM ?? ctrl.gpsAccuracyM;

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
            onLongPress: (_, latLng) {
              widget.onLongPressPickDestination?.call(latLng);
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
              userAgentPackageName: 'com.elms.emergency',
              errorTileCallback: (tile, error, stackTrace) {},
              tileBuilder: (context, tileWidget, tile) {
                return switch (ctrl.mapLayer) {
                  MapLayerStyle.standardOsm => tileWidget,
                  MapLayerStyle.crispSage =>
                    ColorFiltered(colorFilter: _crispSageFilter, child: tileWidget),
                  MapLayerStyle.lowLightOlive =>
                    ColorFiltered(colorFilter: _lowLightOliveFilter, child: tileWidget),
                };
              },
            ),
            if (ctrl.routePreview != null && ctrl.routePreview!.routePoints.length >= 2)
              PolylineLayer(
                polylines: [
                  Polyline(
                    points: ctrl.routePreview!.routePoints,
                    color: p.teal.withValues(alpha: 0.45),
                    strokeWidth: 4.0,
                  ),
                ],
              ),
            if (uncertM != null && uncertM > 0)
              CircleLayer(
                circles: [
                  CircleMarker(
                    point: corridor.emergencyLocation,
                    radius: uncertM.clamp(4.0, 60.0),
                    useRadiusInMeter: true,
                    color: p.teal.withValues(alpha: 0.14),
                    borderColor: p.teal.withValues(alpha: 0.45),
                    borderStrokeWidth: 1.2,
                  ),
                ],
              ),
            if (corridor.polygonPoints.isNotEmpty)
              PolygonLayer(
                polygons: CorridorOverlay.buildCorridorPolygons(corridor.polygonPoints),
              ),
            if (corridor.waypoints.isNotEmpty)
              PolylineLayer(
                polylines: CorridorOverlay.buildPredictedPathPolylines(
                  corridor.emergencyLocation,
                  corridor.waypoints,
                ),
              ),
            if (corridor.waypoints.isNotEmpty)
              MarkerLayer(
                markers: CorridorOverlay.buildWaypointMarkers(corridor.waypoints),
              ),
            MarkerLayer(
              markers: [
                if (corridor.destination != null)
                  Marker(
                    point: corridor.destination!,
                    width: 34,
                    height: 34,
                    child: Icon(Icons.flag_circle_rounded, color: p.teal, size: 30),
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
                Marker(
                  point: corridor.emergencyLocation,
                  width: 88,
                  height: 88,
                  alignment: Alignment.center,
                  child: _EmergencyUnitMarker(
                    vehicleId: corridor.emergencyId,
                    headingDeg: corridor.heading,
                    active: corridor.active,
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

        Positioned(
          top: widget.topOverlayInset + 10,
          left: 12,
          child: _ExpandableCoordPill(
            corridor: corridor,
            expanded: _coordExpanded,
            simEnabled: ctrl.simEnabled,
            realGpsEnabled: ctrl.realGpsEnabled,
            gpsAvailable: ctrl.gpsStatus.available,
            lastUpdatedAt: ctrl.lastCorridorUpdateAt,
            isStale: ctrl.isDataStale,
            onToggle: () => setState(() => _coordExpanded = !_coordExpanded),
          ),
        ),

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
    required this.headingDeg,
    required this.active,
  });

  final String vehicleId;
  final double headingDeg;
  final bool active;

  @override
  Widget build(BuildContext context) {
    final p = ElmsPalette.of(context);
    final accent = active ? p.red : p.teal;
    return Stack(
      alignment: Alignment.center,
      children: [
        DirectionalCone(headingDeg: headingDeg, size: 78, color: accent),
        Container(
          width: 32,
          height: 32,
          decoration: BoxDecoration(
            color: accent,
            shape: BoxShape.circle,
            border: Border.all(color: Colors.white, width: 2.2),
          ),
          child: Icon(
            active ? Icons.local_hospital_rounded : Icons.navigation_rounded,
            size: 16,
            color: Colors.white,
          ),
        ),
        Positioned(
          bottom: 2,
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
            decoration: BoxDecoration(
              color: p.surface,
              borderRadius: BorderRadius.circular(4),
              border: Border.all(color: accent),
            ),
            child: Text(
              vehicleId,
              style: TextStyle(
                color: p.textPrimary,
                fontSize: 9,
                fontWeight: FontWeight.w800,
                fontFeatures: const [FontFeature.tabularFigures()],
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
    required this.isStale,
    required this.onToggle,
  });

  final CorridorState corridor;
  final bool expanded;
  final bool simEnabled;
  final bool realGpsEnabled;
  final bool gpsAvailable;
  final DateTime? lastUpdatedAt;
  final bool isStale;
  final VoidCallback onToggle;

  @override
  Widget build(BuildContext context) {
    final p = ElmsPalette.of(context);
    final sourceLabel = simEnabled
        ? 'SIMULATION'
        : (realGpsEnabled ? 'LIVE GPS' : 'STANDBY');
    final sourceColor = isStale
        ? p.red
        : (simEnabled ? p.amber : (realGpsEnabled ? p.emerald : p.textSecondary));

    final freshness = lastUpdatedAt == null
        ? 'NO FIX'
        : '${DateTime.now().difference(lastUpdatedAt!).inSeconds}s ago';

    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: onToggle,
        borderRadius: BorderRadius.circular(10),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
          decoration: BoxDecoration(
            color: p.surface,
            borderRadius: BorderRadius.circular(10),
            border: Border.all(color: p.border),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Container(
                    width: 7,
                    height: 7,
                    decoration: BoxDecoration(color: sourceColor, shape: BoxShape.circle),
                  ),
                  const SizedBox(width: 6),
                  Text(
                    '${corridor.emergencyLocation.latitude.toStringAsFixed(5)}, '
                    '${corridor.emergencyLocation.longitude.toStringAsFixed(5)}',
                    style: TextStyle(
                      color: p.textPrimary,
                      fontSize: 10.5,
                      fontWeight: FontWeight.w700,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                  const SizedBox(width: 4),
                  Icon(
                    expanded ? Icons.expand_less : Icons.expand_more,
                    size: 14,
                    color: p.textSecondary,
                  ),
                ],
              ),
              if (expanded) ...[
                const SizedBox(height: 5),
                Text(
                  'HDG ${corridor.heading.toStringAsFixed(0)}° · SRC $sourceLabel',
                  style: TextStyle(color: sourceColor, fontSize: 10, fontWeight: FontWeight.w700),
                ),
                const SizedBox(height: 2),
                Text(
                  'SYNC: $freshness · GPS: ${gpsAvailable ? "READY" : "OFF"}',
                  style: TextStyle(
                    color: p.textSecondary,
                    fontSize: 9.5,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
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
    final p = ElmsPalette.of(context);
    return Container(
      decoration: BoxDecoration(
        color: p.surface,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: p.border),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          _MapCtrlBtn(
            tooltip: followEmergency ? 'Following Vehicle' : 'Follow Paused',
            icon: followEmergency ? Icons.gps_fixed_rounded : Icons.gps_not_fixed_rounded,
            color: followEmergency ? p.teal : p.textSecondary,
            onTap: onToggleFollow,
          ),
          Divider(height: 1, thickness: 1, color: p.border),
          _MapCtrlBtn(
            tooltip: 'Recenter',
            icon: Icons.my_location_rounded,
            color: p.textPrimary,
            onTap: onRecenter,
          ),
          Divider(height: 1, thickness: 1, color: p.border),
          _MapCtrlBtn(
            tooltip: 'Zoom In',
            icon: Icons.add_rounded,
            color: p.textPrimary,
            onTap: onZoomIn,
          ),
          Divider(height: 1, thickness: 1, color: p.border),
          _MapCtrlBtn(
            tooltip: 'Zoom Out',
            icon: Icons.remove_rounded,
            color: p.textPrimary,
            onTap: onZoomOut,
          ),
          Divider(height: 1, thickness: 1, color: p.border),
          _MapCtrlBtn(
            tooltip: 'Layer: $layerLabel',
            icon: Icons.layers_outlined,
            color: p.textSecondary,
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
          width: 44,
          height: 44,
          child: Icon(icon, size: 19, color: color),
        ),
      ),
    );
  }
}
