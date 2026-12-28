import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart';

import '../core/theme/hud_theme.dart';
import '../services/place_directory.dart';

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
  const DestinationPicker({
    super.key,
    this.initial,
    this.currentPosition,
    this.requestCurrentPosition,
    this.browseOnly = false,
    this.startWithHospitals = false,
    this.stationSearch,
    this.directoryLoader,
  });
  final LatLng? initial;
  final LatLng? currentPosition;
  final Future<LatLng?> Function()? requestCurrentPosition;
  final bool browseOnly;
  final bool startWithHospitals;
  final String? stationSearch;
  final Future<PlaceDirectory> Function()? directoryLoader;

  @override
  State<DestinationPicker> createState() => _DestinationPickerState();
}

class _DestinationPickerState extends State<DestinationPicker> {
  final _map = MapController();
  final _scroll = ScrollController();
  final _query = TextEditingController();
  late final _lat = TextEditingController(
    text: widget.initial?.latitude.toStringAsFixed(6) ?? '',
  );
  late final _lon = TextEditingController(
    text: widget.initial?.longitude.toStringAsFixed(6) ?? '',
  );
  late LatLng? _pin = widget.initial;
  late LatLng? _origin = widget.currentPosition;
  String? _selectedName;
  bool _mapFailed = false;
  bool _errorScheduled = false;
  int _mapRetry = 0;
  int _generation = 0;
  Timer? _debounce;
  bool _loading = false;
  bool _locating = false;
  bool _nearbyMode = false;
  String _facilityKind = 'hospital';
  String _facilityName(String kind) => switch (kind) {
    'fire_station' => 'fire stations',
    'police' => 'police stations',
    'emergency_department' => 'emergency departments',
    _ => 'hospitals',
  };
  String get _preferredKind => switch (widget.stationSearch) {
    'fire stations' => 'fire_station',
    'police stations' => 'police',
    _ => 'hospital',
  };
  String? _message;
  PlaceDirectory? _directory;
  List<MappedPlace> _matches = [];
  Map<String, double> _distances = {};

  @override
  void initState() {
    super.initState();
    if (widget.startWithHospitals) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _showFacilities(_preferredKind);
      });
    }
  }

  void _mapError() {
    if (!mounted || _mapFailed || _errorScheduled) return;
    _errorScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _errorScheduled = false;
      if (mounted) setState(() => _mapFailed = true);
    });
  }

  void _updateFields() => setState(() {
    _pin = parseMissionDestination(_lat.text, _lon.text);
    _selectedName = null;
  });

  void _select(LatLng point, {String? name, bool fromMap = false}) {
    if (fromMap && _mapFailed) return;
    setState(() {
      _lat.text = point.latitude.toStringAsFixed(6);
      _lon.text = point.longitude.toStringAsFixed(6);
      _pin = point;
      _selectedName = name;
      if (name != null) {
        _debounce?.cancel();
        _generation++;
        _query.text = name;
        _matches = [];
        _distances = {};
        _nearbyMode = false;
        _loading = false;
        _message =
            'Mapped point selected. Verify the location before confirming.';
      }
    });
    if (name != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _scroll.hasClients) _scroll.jumpTo(0);
      });
    }
    if (point.latitude.abs() <= 85) {
      try {
        _map.move(point, 15);
      } catch (_) {}
    }
  }

  Future<PlaceDirectory> _getDirectory() async =>
      _directory ??= await (widget.directoryLoader ?? PlaceDirectory.load)();

  void _searchChanged(String text) {
    _debounce?.cancel();
    final generation = ++_generation;
    setState(() {
      _matches = [];
      _distances = {};
      _nearbyMode = false;
      _message = null;
      _loading = text.trim().length >= 2;
    });
    if (text.trim().length < 2) return;
    _debounce = Timer(const Duration(milliseconds: 150), () async {
      await _search(text, generation);
    });
  }

  Future<void> _search(String text, int generation) async {
    try {
      final directory = await _getDirectory();
      if (!mounted || generation != _generation) return;
      final results = directory.search(text);
      setState(() {
        _matches = results;
        _loading = false;
        _message = results.isEmpty
            ? 'No mapped match in the South India directory. Try another name, coordinates or Google Maps.'
            : null;
      });
    } catch (_) {
      if (mounted && generation == _generation)
        setState(() {
          _loading = false;
          _message =
              'Place directory unavailable. Try again or enter coordinates.';
        });
    }
  }

  Future<void> _locate() async {
    if (_locating || widget.requestCurrentPosition == null) return;
    setState(() {
      _locating = true;
      _message = 'Acquiring a fresh GPS fix…';
    });
    try {
      final point = await widget.requestCurrentPosition!();
      if (!mounted) return;
      if (point == null) throw StateError('No fresh GPS fix');
      setState(() {
        _origin = point;
        _message = 'Current GPS available. Choose a nearby facility category.';
      });
      try {
        _map.move(point, 14);
      } catch (_) {}
    } catch (_) {
      if (mounted)
        setState(
          () => _message = 'GPS unavailable. Enable location or select a known place as the search origin.',
        );
    } finally {
      if (mounted) setState(() => _locating = false);
    }
  }

  Future<void> _showFacilities(String kind) async {
    _debounce?.cancel();
    final generation = ++_generation;
    // A manually selected place is an explicit alternate search origin.
    final center = _pin ?? _origin;
    setState(() {
      _nearbyMode = true;
      _facilityKind = kind;
      _query.clear();
      _matches = [];
      _distances = {};
      _loading = center != null;
      _message = center == null
          ? 'Use current GPS or choose a place first. No simulated position is used.'
          : null;
    });
    if (center == null) {
      if (widget.requestCurrentPosition != null && !_locating) {
        await _locate();
        if (mounted && _origin != null && generation == _generation) {
          await _showFacilities(kind);
        }
      }
      return;
    }
    try {
      final directory = await _getDirectory();
      if (!mounted || generation != _generation) return;
      final hospitals = directory.nearbyFacilities(center, kind: kind);
      setState(() {
        _matches = hospitals.map((h) => h.place).toList();
        _distances = {for (final h in hospitals) h.place.id: h.distanceM};
        _loading = false;
        _message = hospitals.isEmpty
            ? 'No named mapped ${_facilityName(kind)} within 50 km. Directory coverage is incomplete; check a current map or dispatch.'
            : 'Mapped ${_facilityName(kind)} near ${_pin != null ? (_selectedName ?? "selected point") : "current GPS"} · straight-line distance only.';
      });
    } catch (_) {
      if (mounted && generation == _generation)
        setState(() {
          _loading = false;
          _message =
              'Facility directory unavailable. Try again or use a current map.';
        });
    }
  }

  Future<void> _openMaps() async {
    final text = _nearbyMode
        ? '${_facilityName(_facilityKind)} near ${(_pin ?? _origin) == null ? "me" : "${(_pin ?? _origin)!.latitude},${(_pin ?? _origin)!.longitude}"}'
        : _query.text.trim();
    final query = text.isEmpty
        ? '${_facilityName(_preferredKind)} near me'
        : text;
    try {
      await ExternalPlaceMaps.openSearch(query);
    } catch (_) {
      if (mounted)
        setState(
          () => _message =
              'Could not open Maps. Search manually in your preferred map app.',
        );
    }
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _query.dispose();
    _lat.dispose();
    _lon.dispose();
    _map.dispose();
    _scroll.dispose();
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
    final date = _directory?.snapshot.split('T').first;
    return AlertDialog(
      backgroundColor: HudColors.surface,
      insetPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 16),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(24),
        side: const BorderSide(color: HudColors.border),
      ),
      title: Text(
        widget.browseOnly ? 'Places & hospitals' : 'Find destination',
        style: const TextStyle(
          fontSize: 21,
          fontWeight: FontWeight.w800,
          color: HudColors.textPrimary,
        ),
      ),
      content: SizedBox(
        width: 460,
        child: SingleChildScrollView(
          controller: _scroll,
          physics: const BouncingScrollPhysics(
            parent: AlwaysScrollableScrollPhysics(),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                'Only browse while parked or as a passenger. Mapped locations are not verified hospital availability or navigation.',
                style: TextStyle(fontSize: 12, color: HudColors.textSecondary),
              ),
              const SizedBox(height: 10),
              TextField(
                key: const ValueKey('place_search'),
                controller: _query,
                onChanged: _searchChanged,
                textInputAction: TextInputAction.search,
                onSubmitted: (value) {
                  FocusScope.of(context).unfocus();
                  _searchChanged(value);
                },
                decoration: InputDecoration(
                  prefixIcon: const Icon(Icons.search),
                  suffixIcon: _query.text.isEmpty
                      ? null
                      : IconButton(
                          tooltip: 'Clear search',
                          onPressed: () {
                            _query.clear();
                            _searchChanged('');
                          },
                          icon: const Icon(Icons.close),
                        ),
                  hintText: 'Type town, village or hospital',
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(16),
                    borderSide: const BorderSide(color: HudColors.border),
                  ),
                  focusedBorder: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(16),
                    borderSide: const BorderSide(
                      color: HudColors.cyan,
                      width: 2,
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                runSpacing: 6,
                children: [
                  for (final kind in <String>[
                    _preferredKind,
                    ...[
                      'hospital',
                      'fire_station',
                      'police',
                      'emergency_department',
                    ].where((k) => k != _preferredKind),
                  ])
                    if (kind == _preferredKind || kind == 'hospital')
                      FilledButton.tonalIcon(
                        style: FilledButton.styleFrom(
                          backgroundColor: HudColors.cyan,
                          foregroundColor: Colors.white,
                        ),
                        onPressed: _loading && _nearbyMode
                            ? null
                            : () => _showFacilities(kind),
                        icon: Icon(switch (kind) {
                          'fire_station' =>
                            Icons.local_fire_department_outlined,
                          'police' => Icons.local_police_outlined,
                          _ => Icons.local_hospital_outlined,
                        }),
                        label: Text('Nearby ${_facilityName(kind)}'),
                      )
                    else
                      OutlinedButton(
                        onPressed: _loading && _nearbyMode
                            ? null
                            : () => _showFacilities(kind),
                        child: Text('Nearby ${_facilityName(kind)}'),
                      ),
                  if (widget.requestCurrentPosition != null)
                    OutlinedButton.icon(
                      onPressed: _locating ? null : _locate,
                      icon: _locating
                          ? const SizedBox(
                              width: 16,
                              height: 16,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            )
                          : const Icon(Icons.my_location),
                      label: const Text('Use GPS'),
                    ),
                  TextButton.icon(
                    style: TextButton.styleFrom(
                      foregroundColor: HudColors.cyan,
                    ),
                    onPressed: _openMaps,
                    icon: const Icon(Icons.open_in_new),
                    label: const Text('Google Maps'),
                  ),
                ],
              ),
              if (_loading)
                const Padding(
                  padding: EdgeInsets.symmetric(vertical: 8),
                  child: LinearProgressIndicator(),
                ),
              if (_message != null)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 8),
                  child: Text(
                    _message!,
                    style: const TextStyle(
                      fontSize: 12,
                      color: HudColors.textSecondary,
                    ),
                  ),
                ),
              if (_selectedName != null)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 6),
                  child: Text(
                    'Selected: $_selectedName',
                    style: const TextStyle(
                      fontWeight: FontWeight.w800,
                      color: HudColors.cyan,
                    ),
                  ),
                ),
              for (final place in _matches)
                Card(
                  elevation: 0,
                  surfaceTintColor: Colors.transparent,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(14),
                    side: const BorderSide(color: HudColors.border),
                  ),

                  margin: const EdgeInsets.only(bottom: 5),
                  color: _pin == place.point
                      ? HudColors.cyanContainer
                      : HudColors.background,
                  child: ListTile(
                    dense: true,
                    leading: Icon(
                      switch (place.kind) {
                        "hospital" ||
                        "emergency_department" => Icons.local_hospital,
                        "fire_station" => Icons.local_fire_department,
                        "police" => Icons.local_police,
                        _ => Icons.place_outlined,
                      },
                      color: place.isHospital
                          ? HudColors.crimson
                          : HudColors.cyan,
                    ),
                    title: Text(
                      place.name,
                      style: const TextStyle(fontWeight: FontWeight.w700),
                    ),
                    subtitle: Text(
                      place.isFacility
                          ? 'Mapped ${place.kindLabel.toLowerCase()} · verify with dispatch'
                          : place.kindLabel,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                    ),
                    trailing: _distances.containsKey(place.id)
                        ? Text(
                            '${(_distances[place.id]! / 1000).toStringAsFixed(1)} km',
                            style: const TextStyle(fontWeight: FontWeight.w700),
                          )
                        : const Icon(Icons.chevron_right),
                    onTap: () {
                      FocusScope.of(context).unfocus();
                      _select(place.point, name: place.name);
                    },
                  ),
                ),
              if (_matches.isNotEmpty || date != null)
                Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: Text(
                    'Offline South India directory · © OpenStreetMap contributors · ODbL · snapshot ${date ?? "unavailable"}. Not live bed, emergency department or opening status.',
                    style: const TextStyle(
                      fontSize: 10,
                      color: HudColors.textSecondary,
                    ),
                  ),
                ),
              ClipRRect(
                borderRadius: BorderRadius.circular(12),
                child: SizedBox(
                  height: 140,
                  child: Stack(
                    children: [
                      FlutterMap(
                        mapController: _map,
                        options: MapOptions(
                          initialCenter: mapCenter,
                          initialZoom:
                              widget.initial != null ||
                                  widget.currentPosition != null
                              ? 14
                              : 4.5,
                          onTap: (_, point) => _select(point, fromMap: true),
                        ),
                        children: [
                          TileLayer(
                            key: ValueKey(_mapRetry),
                            urlTemplate: 'https://tile.openstreetmap.org/{z}/{x}/{y}.png',
                            userAgentPackageName: 'com.elms.emergency_app',
                            errorTileCallback: (_, _, _) => _mapError(),
                          ),
                          if (_pin != null && _pin!.latitude.abs() <= 85)
                            MarkerLayer(
                              markers: [
                                Marker(
                                  point: _pin!,
                                  width: 40,
                                  height: 40,
                                  child: const Icon(
                                    Icons.flag_circle_rounded,
                                    color: HudColors.cyan,
                                    size: 38,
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
                        Positioned(
                          top: 4,
                          left: 4,
                          right: 4,
                          child: Material(
                            color: HudColors.surface,
                            borderRadius: BorderRadius.circular(8),
                            child: Row(
                              children: [
                                const Expanded(
                                  child: Padding(
                                    padding: EdgeInsets.all(6),
                                    child: Text(
                                      'Map tiles unavailable. Search or enter coordinates.',
                                      style: TextStyle(
                                        fontSize: 10,
                                        color: HudColors.amber,
                                      ),
                                    ),
                                  ),
                                ),
                                TextButton(
                                  onPressed: () => setState(() {
                                    _mapFailed = false;
                                    _mapRetry++;
                                  }),
                                  child: const Text('Retry'),
                                ),
                              ],
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 10),
              const Text(
                'Manual coordinates',
                style: TextStyle(fontWeight: FontWeight.w700),
              ),
              const SizedBox(height: 6),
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
              const SizedBox(height: 8),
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
              const SizedBox(height: 6),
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
          style: TextButton.styleFrom(foregroundColor: HudColors.textSecondary),
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        FilledButton.icon(
          style: FilledButton.styleFrom(
            backgroundColor: HudColors.cyan,
            foregroundColor: Colors.white,
          ),
          onPressed: _pin == null ? null : () => Navigator.pop(context, _pin),
          icon: const Icon(Icons.check_rounded),
          label: Text(widget.browseOnly ? 'Show on map' : 'Set destination'),
        ),
      ],
    );
  }
}
