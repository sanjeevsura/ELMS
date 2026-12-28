import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart';

import '../core/theme/hud_theme.dart';

/// A coordinate picker, not a router. A destination only influences the
/// research model's predicted bearing/distance.
LatLng? parseMissionDestination(String latitude, String longitude) {
  final lat = double.tryParse(latitude.trim());
  final lon = double.tryParse(longitude.trim());
  if (lat == null ||
      lon == null ||
      !lat.isFinite ||
      !lon.isFinite ||
      lat < -90 ||
      lat > 90 ||
      lon < -180 ||
      lon > 180)
    return null;
  return LatLng(lat, lon);
}

class DestinationPicker extends StatefulWidget {
  const DestinationPicker({super.key, this.initial, this.currentPosition});
  final LatLng? initial;
  final LatLng? currentPosition;

  @override
  State<DestinationPicker> createState() => _DestinationPickerState();
}

class _DestinationPickerState extends State<DestinationPicker> {
  late final _lat = TextEditingController(
    text: widget.initial?.latitude.toStringAsFixed(6) ?? '',
  );
  late final _lon = TextEditingController(
    text: widget.initial?.longitude.toStringAsFixed(6) ?? '',
  );
  late LatLng? _pin = widget.initial;
  bool _mapFailed = false;
  bool _errorScheduled = false;

  void _mapError() {
    if (!mounted || _mapFailed || _errorScheduled) return;
    _errorScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _errorScheduled = false;
      if (mounted) setState(() => _mapFailed = true);
    });
  }

  void _updateFields() =>
      setState(() => _pin = parseMissionDestination(_lat.text, _lon.text));
  void _select(LatLng point) {
    if (_mapFailed) return;
    setState(() {
      _lat.text = point.latitude.toStringAsFixed(6);
      _lon.text = point.longitude.toStringAsFixed(6);
      _pin = point;
    });
  }

  @override
  void dispose() {
    _lat.dispose();
    _lon.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final requestedCenter =
        widget.initial ??
        widget.currentPosition ??
        const LatLng(20.5937, 78.9629);
    final mapCenter = LatLng(
      requestedCenter.latitude.clamp(-85.0, 85.0).toDouble(),
      requestedCenter.longitude,
    );
    return AlertDialog(
      backgroundColor: HudColors.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(18),
        side: const BorderSide(color: HudColors.border),
      ),
      title: const Text(
        'Optional destination',
        style: TextStyle(
          fontSize: 20,
          fontWeight: FontWeight.w800,
          color: HudColors.textPrimary,
        ),
      ),
      content: SizedBox(
        width: 420,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                'Pin a destination or enter coordinates while parked. This influences the predicted corridor, not turn-by-turn navigation.',
                style: TextStyle(color: HudColors.textSecondary, fontSize: 12),
              ),
              const SizedBox(height: 12),
              ClipRRect(
                borderRadius: BorderRadius.circular(12),
                child: SizedBox(
                  height: 160,
                  child: Stack(
                    children: [
                      FlutterMap(
                        options: MapOptions(
                          initialCenter: mapCenter,
                          initialZoom:
                              widget.initial != null ||
                                  widget.currentPosition != null
                              ? 14
                              : 4.5,
                          onTap: (_, point) => _select(point),
                        ),
                        children: [
                          TileLayer(
                            urlTemplate: 'https://tile.openstreetmap.org/{z}/{x}/{y}.png',
                            userAgentPackageName: 'com.elms.emergency',
                            errorTileCallback: (_, _, _) => _mapError(),
                          ),
                          if (_pin != null && _pin!.latitude.abs() <= 85.0)
                            MarkerLayer(
                              markers: [
                                Marker(
                                  point: _pin!,
                                  width: 38,
                                  height: 38,
                                  child: const Icon(
                                    Icons.flag_circle_rounded,
                                    color: HudColors.cyan,
                                    size: 36,
                                  ),
                                ),
                              ],
                            ),
                          const RichAttributionWidget(
                            showFlutterMapAttribution: false,
                            attributions: [
                              TextSourceAttribution(
                                'OpenStreetMap contributors',
                              ),
                            ],
                          ),
                        ],
                      ),
                      if (_mapFailed)
                        const Positioned.fill(
                          child: ColoredBox(
                            color: HudColors.background,
                            child: Center(
                              child: Padding(
                                padding: EdgeInsets.all(12),
                                child: Text(
                                  'Map unavailable. Enter coordinates below.',
                                  textAlign: TextAlign.center,
                                  style: TextStyle(
                                    fontSize: 12,
                                    color: HudColors.amber,
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 12),
              TextField(
                key: const Key('destination_latitude'),
                controller: _lat,
                onChanged: (_) => _updateFields(),
                keyboardType: const TextInputType.numberWithOptions(
                  decimal: true,
                  signed: true,
                ),
                decoration: const InputDecoration(
                  labelText: 'Latitude (−90 to 90)',
                  border: OutlineInputBorder(),
                ),
              ),
              const SizedBox(height: 10),
              TextField(
                key: const Key('destination_longitude'),
                controller: _lon,
                onChanged: (_) => _updateFields(),
                keyboardType: const TextInputType.numberWithOptions(
                  decimal: true,
                  signed: true,
                ),
                decoration: const InputDecoration(
                  labelText: 'Longitude (−180 to 180)',
                  border: OutlineInputBorder(),
                ),
              ),
              const SizedBox(height: 8),
              Text(
                _pin != null
                    ? 'Coordinates ready'
                    : 'Enter both valid coordinates',
                style: TextStyle(
                  color: _pin != null
                      ? HudColors.emerald
                      : HudColors.textSecondary,
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        FilledButton.icon(
          onPressed: _pin == null ? null : () => Navigator.pop(context, _pin),
          icon: const Icon(Icons.check_rounded),
          label: const Text('Set destination'),
        ),
      ],
    );
  }
}
