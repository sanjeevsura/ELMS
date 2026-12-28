import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart';

import '../core/theme/hud_theme.dart';
import '../models/elms_models.dart';

class CorridorOverlay {
  /// Translucent 7m corridor polygon with outer glow border using exact backend coordinates.
  static List<Polygon> buildCorridorPolygons(List<LatLng> points) {
    if (points.length < 3) return const [];
    return [
      Polygon(
        points: points,
        color: HudColors.crimson.withValues(alpha: 0.10),
        borderColor: HudColors.crimson.withValues(alpha: 0.35),
        borderStrokeWidth: 5.0,
      ),
      Polygon(
        points: points,
        color: HudColors.crimson.withValues(alpha: 0.22),
        borderColor: HudColors.crimson.withValues(alpha: 0.90),
        borderStrokeWidth: 1.8,
      ),
    ];
  }

  /// Predicted 30s centerline trajectory polyline in Electric Cyan.
  static List<Polyline> buildPredictedPathPolylines(
    LatLng origin,
    List<WaypointModel> waypoints,
  ) {
    if (waypoints.isEmpty) return const [];
    return [
      Polyline(
        points: [origin, ...waypoints.map((w) => w.latLng)],
        color: HudColors.cyan.withValues(alpha: 0.92),
        strokeWidth: 2.6,
      ),
    ];
  }

  /// Animated directional waypoint nodes plus distinct terminus target marker.
  static List<Marker> buildWaypointMarkers(
    List<WaypointModel> waypoints, {
    double pulsePhase = 0.0,
  }) {
    if (waypoints.isEmpty) return const [];
    final markers = <Marker>[];
    for (var i = 0; i < waypoints.length; i++) {
      final isLast = i == waypoints.length - 1;
      final wave = ((pulsePhase * waypoints.length) - i).abs();
      final highlighted = wave < 0.8 || (waypoints.length - wave) < 0.8;

      if (isLast) {
        markers.add(
          Marker(
            point: waypoints[i].latLng,
            width: 22,
            height: 22,
            child: Container(
              decoration: BoxDecoration(
                color: HudColors.background.withValues(alpha: 0.92),
                shape: BoxShape.circle,
                border: Border.all(color: HudColors.cyan, width: 2.0),
              ),
              child: const Center(
                child: Icon(Icons.flag_rounded, size: 11, color: HudColors.cyan),
              ),
            ),
          ),
        );
      } else {
        markers.add(
          Marker(
            point: waypoints[i].latLng,
            width: highlighted ? 14 : 10,
            height: highlighted ? 14 : 10,
            child: Container(
              decoration: BoxDecoration(
                color: highlighted ? HudColors.cyan : HudColors.cyan.withValues(alpha: 0.55),
                shape: BoxShape.circle,
                border: Border.all(color: HudColors.background, width: 1.5),
              ),
            ),
          ),
        );
      }
    }
    return markers;
  }
}
