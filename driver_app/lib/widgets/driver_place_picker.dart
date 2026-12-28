import 'dart:async';

import 'package:flutter/material.dart';
import 'package:latlong2/latlong.dart';

import '../services/driver_controller.dart';
import '../services/place_directory.dart';
import '../theme/driver_hud_theme.dart';

/// Parked lookup never changes GPS telemetry or the emergency advisory.
class DriverPlacePicker extends StatefulWidget {
  const DriverPlacePicker({
    super.key,
    required this.controller,
    this.directoryLoader,
  });
  final DriverController controller;
  final Future<PlaceDirectory> Function()? directoryLoader;
  static bool permitted(DriverController controller) =>
      !controller.state.isActionable && controller.state.speedKmh < 5;
  @override
  State<DriverPlacePicker> createState() => _DriverPlacePickerState();
}

class _DriverPlacePickerState extends State<DriverPlacePicker> {
  final _query = TextEditingController();
  PlaceDirectory? _directory;
  List<MappedPlace> _matches = [];
  Timer? _timer;
  int _generation = 0;
  bool _parked = false;
  bool _loading = false;
  bool _closing = false;
  String? _status;

  @override
  void initState() {
    super.initState();
    widget.controller.addListener(_check);
  }

  void _check() {
    if (mounted &&
        !_closing &&
        !DriverPlacePicker.permitted(widget.controller)) {
      _closing = true;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && ModalRoute.of(context)?.isCurrent == true)
          Navigator.pop(context);
      });
      setState(() {});
    }
  }

  void _search(String text) {
    _timer?.cancel();
    final generation = ++_generation;
    setState(() {
      _matches = [];
      _loading = text.trim().length >= 2;
      _status = null;
    });
    if (!_loading) return;
    _timer = Timer(const Duration(milliseconds: 150), () async {
      try {
        final directory = _directory ??=
            await (widget.directoryLoader ?? PlaceDirectory.load)();
        if (!mounted || _closing || generation != _generation) return;
        final results = directory.search(text);
        setState(() {
          _matches = results;
          _loading = false;
          _status = results.isEmpty
              ? 'No mapped match in the South India directory.'
              : null;
        });
      } catch (_) {
        if (mounted && generation == _generation)
          setState(() {
            _loading = false;
            _status = 'Directory unavailable. Try again later.';
          });
      }
    });
  }

  @override
  void dispose() {
    widget.controller.removeListener(_check);
    _timer?.cancel();
    _query.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('Search places'),
      content: SizedBox(
        width: 430,
        child: SingleChildScrollView(
          physics: const BouncingScrollPhysics(
            parent: AlwaysScrollableScrollPhysics(),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (_closing)
                const Text('Return to live guidance.')
              else if (!_parked) ...[
                const Text(
                  'Only browse while safely parked. Searching never changes your real GPS or live guidance.',
                ),
                const SizedBox(height: 12),
                FilledButton(
                  onPressed: () => setState(() => _parked = true),
                  child: const Text('I am safely parked'),
                ),
              ] else ...[
                TextField(
                  key: const ValueKey('driver_place_search'),
                  controller: _query,
                  onChanged: _search,
                  decoration: const InputDecoration(
                    prefixIcon: Icon(Icons.search),
                    hintText: 'Town, village or hospital',
                    border: OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 8),
                if (_loading) const LinearProgressIndicator(),
                if (_status != null)
                  Text(
                    _status!,
                    style: const TextStyle(
                      color: DriverHudColors.textSecondary,
                    ),
                  ),
                for (final match in _matches)
                  ListTile(
                    leading: Icon(switch (match.kind) {
                      "hospital" ||
                      "emergency_department" => Icons.local_hospital_outlined,
                      "fire_station" => Icons.local_fire_department_outlined,
                      "police" => Icons.local_police_outlined,
                      _ => Icons.place_outlined,
                    }, color: DriverHudColors.indigo),
                    title: Text(
                      match.name,
                      style: const TextStyle(fontWeight: FontWeight.w700),
                    ),
                    subtitle: Text(
                      match.isFacility
                          ? 'Mapped ${match.kindLabel.toLowerCase()} · not availability'
                          : match.kindLabel,
                    ),
                    trailing: const Icon(Icons.chevron_right),
                    onTap: () {
                      if (!_closing &&
                          DriverPlacePicker.permitted(widget.controller))
                        Navigator.pop<LatLng>(context, match.point);
                    },
                  ),
                const SizedBox(height: 8),
                Text(
                  'Offline South India map directory · © OpenStreetMap contributors · ODbL${_directory == null ? "" : " · ${_directory!.snapshot.split('T').first}"}',
                  style: const TextStyle(
                    fontSize: 11,
                    color: DriverHudColors.textSecondary,
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Close'),
        ),
      ],
    );
  }
}
