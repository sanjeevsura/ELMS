import 'package:flutter/material.dart';

import '../core/design/elms_components.dart';
import '../core/theme/hud_theme.dart';
import '../models/elms_models.dart';
import '../services/emergency_controller.dart';
import '../services/ws_service.dart';

class MissionActivationScreen extends StatefulWidget {
  const MissionActivationScreen({
    super.key,
    required this.controller,
  });

  final EmergencyController controller;

  @override
  State<MissionActivationScreen> createState() => _MissionActivationScreenState();
}

class _MissionActivationScreenState extends State<MissionActivationScreen> {
  late EmergencyType _selectedType = widget.controller.emergencyType;
  bool _simulationMode = false;
  bool _submitting = false;
  String? _selectedDestId;
  final TextEditingController _searchCtrl = TextEditingController();
  List<FacilityPlace> _nearbyFacilities = const [];
  List<SavedDestination> _searchResults = const [];

  @override
  void initState() {
    super.initState();
    _simulationMode = widget.controller.simEnabled;
    widget.controller.refreshReadiness();
    _loadNearbyFacilities();
  }

  Future<void> _loadNearbyFacilities() async {
    final facilityFilter = switch (_selectedType) {
      EmergencyType.ambulance => 'HOSPITAL',
      EmergencyType.fire => 'FIRE_STATION',
      EmergencyType.police => 'POLICE_STATION',
    };
    final items = await widget.controller.facilities.getNearbyOffline(
      origin: widget.controller.corridor.emergencyLocation,
      facilityType: facilityFilter,
      limit: 6,
    );
    if (!mounted) return;
    setState(() => _nearbyFacilities = items);
  }

  Future<void> _runDestinationSearch(String q) async {
    final results = await widget.controller.facilities.searchPlaces(
      query: q,
      origin: widget.controller.corridor.emergencyLocation,
    );
    if (!mounted) return;
    setState(() => _searchResults = results);
  }

  @override
  void dispose() {
    _searchCtrl.dispose();
    super.dispose();
  }

  Future<void> _activate() async {
    if (_submitting) return;
    setState(() => _submitting = true);
    await widget.controller.startMissionWithType(
      _selectedType,
      simulationMode: _simulationMode,
    );
    if (!mounted) return;
    setState(() => _submitting = false);
    Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: widget.controller,
      builder: (context, _) {
        final p = ElmsPalette.of(context);
        final ctrl = widget.controller;
        final vehicleId = ctrl.corridor.emergencyId;
        final routePreview = ctrl.routePreview;
        final backendReady = ctrl.lastHealthCheck?.reachable == true &&
            ctrl.lastHealthCheck?.dbConnected == true;
        final wsReady = ctrl.wsStatus == WsConnectionStatus.connected;

        return Scaffold(
          backgroundColor: p.background,
          body: SafeArea(
            child: Column(
              children: [
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                  decoration: BoxDecoration(
                    color: p.surface,
                    border: Border(bottom: BorderSide(color: p.border)),
                  ),
                  child: Row(
                    children: [
                      IconButton(
                        constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
                        icon: Icon(Icons.arrow_back_rounded, color: p.textPrimary),
                        onPressed: _submitting ? null : () => Navigator.of(context).pop(),
                      ),
                      const SizedBox(width: 4),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              'MISSION ACTIVATION',
                              style: TextStyle(
                                color: p.teal,
                                fontSize: 10.5,
                                fontWeight: FontWeight.w800,
                                letterSpacing: 0.9,
                              ),
                            ),
                            Text(
                              'Select Emergency Type',
                              style: TextStyle(
                                color: p.textPrimary,
                                fontSize: 17,
                                fontWeight: FontWeight.w800,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),

                Expanded(
                  child: SingleChildScrollView(
                    padding: const EdgeInsets.all(16),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        // Locked Vehicle Identity Card
                        Container(
                          padding: const EdgeInsets.all(14),
                          decoration: BoxDecoration(
                            color: p.surface,
                            borderRadius: BorderRadius.circular(14),
                            border: Border.all(color: p.border),
                          ),
                          child: Row(
                            children: [
                              Container(
                                width: 42,
                                height: 42,
                                decoration: BoxDecoration(
                                  color: p.softMint,
                                  borderRadius: BorderRadius.circular(10),
                                  border: Border.all(color: p.teal.withValues(alpha: 0.35)),
                                ),
                                child: Icon(Icons.local_shipping_outlined, color: p.teal, size: 22),
                              ),
                              const SizedBox(width: 12),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      'REGISTERED VEHICLE ID',
                                      style: TextStyle(
                                        color: p.textSecondary,
                                        fontSize: 10,
                                        fontWeight: FontWeight.w700,
                                        letterSpacing: 0.7,
                                      ),
                                    ),
                                    const SizedBox(height: 2),
                                    Text(
                                      vehicleId,
                                      style: TextStyle(
                                        color: p.textPrimary,
                                        fontSize: 20,
                                        fontWeight: FontWeight.w800,
                                        fontFeatures: const [FontFeature.tabularFigures()],
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                              Container(
                                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                                decoration: BoxDecoration(
                                  color: p.surfaceSubtle,
                                  borderRadius: BorderRadius.circular(999),
                                  border: Border.all(color: p.border),
                                ),
                                child: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Icon(Icons.lock_outline, size: 12, color: p.textSecondary),
                                    const SizedBox(width: 4),
                                    Text(
                                      'LOCKED',
                                      style: TextStyle(
                                        color: p.textSecondary,
                                        fontSize: 10,
                                        fontWeight: FontWeight.w800,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ],
                          ),
                        ),

                        const SizedBox(height: 16),
                        Text(
                          'Mission Mode',
                          style: TextStyle(color: p.textPrimary, fontSize: 13.5, fontWeight: FontWeight.w800),
                        ),
                        const SizedBox(height: 8),
                        Row(
                          children: [
                            Expanded(
                              child: _ModeChoiceButton(
                                title: 'Live Prototype',
                                subtitle: 'Real GPS & live fleet',
                                icon: Icons.sensors_rounded,
                                selected: !_simulationMode,
                                accent: p.emerald,
                                onTap: () => setState(() => _simulationMode = false),
                              ),
                            ),
                            const SizedBox(width: 10),
                            Expanded(
                              child: _ModeChoiceButton(
                                title: 'Research Sim',
                                subtitle: 'Isolated 4-veh scenario',
                                icon: Icons.science_outlined,
                                selected: _simulationMode,
                                accent: p.amber,
                                onTap: () => setState(() => _simulationMode = true),
                              ),
                            ),
                          ],
                        ),

                        const SizedBox(height: 18),
                        Text(
                          'Mission Classification',
                          style: TextStyle(color: p.textPrimary, fontSize: 13.5, fontWeight: FontWeight.w800),
                        ),
                        const SizedBox(height: 8),
                        for (final type in EmergencyType.values) ...[
                          _MissionTypeOptionCard(
                            type: type,
                            selected: _selectedType == type,
                            onTap: () {
                              setState(() => _selectedType = type);
                              _loadNearbyFacilities();
                            },
                          ),
                          const SizedBox(height: 10),
                        ],
                        if (ctrl.unitAuthorized != null) ...[
                          const SizedBox(height: 4),
                          ElmsStatusChip(
                            label: ctrl.unitAuthorized == true
                                ? 'Authorized Unit (${ctrl.unitAgencyName ?? 'Verified'})'
                                : 'Unit Authorization Revoked',
                            color: ctrl.unitAuthorized == true ? p.emerald : p.red,
                            backgroundColor:
                                ctrl.unitAuthorized == true ? p.softMint : p.redContainer,
                            icon: ctrl.unitAuthorized == true
                                ? Icons.verified_user_outlined
                                : Icons.block_rounded,
                          ),
                          const SizedBox(height: 8),
                        ],

                        const SizedBox(height: 12),
                        Text(
                          'Destination & Cached Emergency Facilities',
                          style: TextStyle(color: p.textPrimary, fontSize: 13.5, fontWeight: FontWeight.w800),
                        ),
                        const SizedBox(height: 6),
                        TextField(
                          controller: _searchCtrl,
                          decoration: InputDecoration(
                            hintText: 'Search hospital, station, or address...',
                            prefixIcon: const Icon(Icons.search_rounded),
                            suffixIcon: _searchCtrl.text.isNotEmpty
                                ? IconButton(
                                    icon: const Icon(Icons.clear_rounded),
                                    onPressed: () {
                                      _searchCtrl.clear();
                                      setState(() => _searchResults = const []);
                                    },
                                  )
                                : null,
                            filled: true,
                            fillColor: p.surface,
                            border: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(12),
                              borderSide: BorderSide(color: p.border),
                            ),
                          ),
                          onSubmitted: _runDestinationSearch,
                          onChanged: (v) {
                            if (v.trim().isEmpty) {
                              setState(() => _searchResults = const []);
                            } else {
                              _runDestinationSearch(v);
                            }
                          },
                        ),
                        if (_searchResults.isNotEmpty) ...[
                          const SizedBox(height: 8),
                          for (final item in _searchResults.take(4))
                            Card(
                              color: p.surface,
                              child: ListTile(
                                dense: true,
                                leading: Icon(Icons.place_outlined, color: p.teal),
                                title: Text(item.name, style: const TextStyle(fontWeight: FontWeight.w700)),
                                subtitle: Text(item.subtitle, style: const TextStyle(fontSize: 11)),
                                trailing: IconButton(
                                  tooltip: 'Save Favorite',
                                  icon: Icon(item.isFavorite ? Icons.bookmark : Icons.bookmark_border),
                                  onPressed: () => ctrl.toggleSavedDestination(item),
                                ),
                                onTap: () {
                                  setState(() => _selectedDestId = item.name);
                                  ctrl.selectDestination(item.location, label: item.name);
                                },
                              ),
                            ),
                        ],
                        const SizedBox(height: 8),
                        Wrap(
                          spacing: 8,
                          runSpacing: 8,
                          children: [
                            ChoiceChip(
                              label: const Text('Heading Only'),
                              selected: _selectedDestId == null,
                              onSelected: (_) {
                                setState(() => _selectedDestId = null);
                                ctrl.selectDestination(null);
                              },
                            ),
                            for (final preset in DestinationPreset.defaults)
                              ChoiceChip(
                                label: Text(preset.name),
                                selected: _selectedDestId == preset.id,
                                onSelected: (_) {
                                  setState(() => _selectedDestId = preset.id);
                                  ctrl.selectDestination(preset.location, label: preset.name);
                                },
                              ),
                            for (final fac in _nearbyFacilities.take(4))
                              ChoiceChip(
                                label: Text(
                                  '${fac.name} (${fac.distanceKm?.toStringAsFixed(1) ?? '--'} km)',
                                ),
                                selected: _selectedDestId == fac.facilityId,
                                onSelected: (_) {
                                  setState(() => _selectedDestId = fac.facilityId);
                                  ctrl.selectDestination(fac.location, label: fac.name);
                                },
                              ),
                          ],
                        ),
                        const SizedBox(height: 6),
                        Text(
                          'Offline facility list contains cached coordinates only; bed capacity and live ED status are not verified.',
                          style: TextStyle(color: p.textSecondary, fontSize: 11),
                        ),
                        if (routePreview != null) ...[
                          const SizedBox(height: 10),
                          Container(
                            padding: const EdgeInsets.all(12),
                            decoration: BoxDecoration(
                              color: p.surfaceSubtle,
                              borderRadius: BorderRadius.circular(12),
                              border: Border.all(color: p.border),
                            ),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Row(
                                  children: [
                                    Icon(Icons.alt_route_rounded, size: 16, color: p.teal),
                                    const SizedBox(width: 6),
                                    Text(
                                      routePreview.roadMatched ? 'OSRM Road Context' : 'Geodesic Route Preview',
                                      style: TextStyle(
                                        color: p.textPrimary,
                                        fontSize: 12.5,
                                        fontWeight: FontWeight.w800,
                                      ),
                                    ),
                                    const Spacer(),
                                    Text(
                                      '${(routePreview.distanceM / 1000).toStringAsFixed(2)} km',
                                      style: TextStyle(
                                        color: p.teal,
                                        fontSize: 12,
                                        fontWeight: FontWeight.w800,
                                        fontFeatures: const [FontFeature.tabularFigures()],
                                      ),
                                    ),
                                  ],
                                ),
                                const SizedBox(height: 4),
                                Text(
                                  routePreview.disclaimer,
                                  style: TextStyle(color: p.textSecondary, fontSize: 11),
                                ),
                              ],
                            ),
                          ),
                        ],

                        const SizedBox(height: 16),
                        Text(
                          'Preflight Readiness',
                          style: TextStyle(color: p.textPrimary, fontSize: 13.5, fontWeight: FontWeight.w800),
                        ),
                        const SizedBox(height: 8),
                        Wrap(
                          spacing: 8,
                          runSpacing: 8,
                          children: [
                            ElmsStatusChip(
                              label: backendReady ? 'Backend & DB OK' : 'Backend Unverified',
                              color: backendReady ? p.emerald : p.amber,
                              backgroundColor: backendReady ? p.softMint : p.amberContainer,
                              icon: backendReady ? Icons.check_circle_outline : Icons.warning_amber_rounded,
                            ),
                            ElmsStatusChip(
                              label: wsReady ? 'WS Connected' : 'WS ${ctrl.wsStatus.name}',
                              color: wsReady ? p.emerald : p.amber,
                              backgroundColor: wsReady ? p.softMint : p.amberContainer,
                              icon: Icons.wifi_tethering_rounded,
                            ),
                            ElmsStatusChip(
                              label: _simulationMode
                                  ? 'Simulated Telemetry'
                                  : (ctrl.gpsStatus.available ? 'GPS Ready' : 'GPS ${ctrl.gpsStatus.permissionLabel}'),
                              color: (_simulationMode || ctrl.gpsStatus.available) ? p.emerald : p.amber,
                              backgroundColor: (_simulationMode || ctrl.gpsStatus.available)
                                  ? p.softMint
                                  : p.amberContainer,
                              icon: _simulationMode ? Icons.science_outlined : Icons.gps_fixed_rounded,
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ),

                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 8, 16, 14),
                  child: SizedBox(
                    width: double.infinity,
                    height: 50,
                    child: ElevatedButton.icon(
                      style: ElevatedButton.styleFrom(
                        backgroundColor: _simulationMode ? p.amber : p.red,
                        foregroundColor: Colors.white,
                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                        elevation: 0,
                      ),
                      onPressed: _submitting ? null : _activate,
                      icon: _submitting
                          ? const SizedBox(
                              width: 18,
                              height: 18,
                              child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
                            )
                          : Icon(_simulationMode ? Icons.science_rounded : Icons.emergency_share_rounded, size: 20),
                      label: Text(
                        _submitting
                            ? 'ACTIVATING...'
                            : (_simulationMode
                                ? 'START ISOLATED SIMULATION'
                                : 'CONFIRM & ACTIVATE MISSION'),
                        style: const TextStyle(
                          fontSize: 13.5,
                          fontWeight: FontWeight.w800,
                          letterSpacing: 0.7,
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}

class _ModeChoiceButton extends StatelessWidget {
  const _ModeChoiceButton({
    required this.title,
    required this.subtitle,
    required this.icon,
    required this.selected,
    required this.accent,
    required this.onTap,
  });

  final String title;
  final String subtitle;
  final IconData icon;
  final bool selected;
  final Color accent;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final p = ElmsPalette.of(context);
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(12),
      child: Container(
        constraints: const BoxConstraints(minHeight: 56),
        padding: const EdgeInsets.all(10),
        decoration: BoxDecoration(
          color: selected ? accent.withValues(alpha: 0.12) : p.surface,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: selected ? accent : p.border, width: selected ? 1.5 : 1),
        ),
        child: Row(
          children: [
            Icon(icon, color: selected ? accent : p.textSecondary, size: 20),
            const SizedBox(width: 8),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(color: p.textPrimary, fontSize: 12.5, fontWeight: FontWeight.w800),
                  ),
                  Text(
                    subtitle,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(color: p.textSecondary, fontSize: 10.5),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _MissionTypeOptionCard extends StatelessWidget {
  const _MissionTypeOptionCard({
    required this.type,
    required this.selected,
    required this.onTap,
  });

  final EmergencyType type;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final p = ElmsPalette.of(context);
    final accent = switch (type) {
      EmergencyType.ambulance => p.red,
      EmergencyType.fire => p.orange,
      EmergencyType.police => p.teal,
    };
    final icon = switch (type) {
      EmergencyType.ambulance => Icons.local_hospital_rounded,
      EmergencyType.fire => Icons.local_fire_department_rounded,
      EmergencyType.police => Icons.local_police_rounded,
    };

    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(14),
      child: Container(
        constraints: const BoxConstraints(minHeight: 64),
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: selected ? accent.withValues(alpha: 0.1) : p.surface,
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: selected ? accent : p.border, width: selected ? 1.6 : 1),
        ),
        child: Row(
          children: [
            Container(
              width: 42,
              height: 42,
              decoration: BoxDecoration(
                color: accent.withValues(alpha: 0.15),
                borderRadius: BorderRadius.circular(10),
              ),
              child: Icon(icon, color: accent, size: 22),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    type.displayTitle,
                    style: TextStyle(color: p.textPrimary, fontSize: 14, fontWeight: FontWeight.w800),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    type.description,
                    style: TextStyle(color: p.textSecondary, fontSize: 12),
                  ),
                ],
              ),
            ),
            Icon(
              selected ? Icons.radio_button_checked_rounded : Icons.radio_button_off_rounded,
              color: selected ? accent : p.textSecondary,
            ),
          ],
        ),
      ),
    );
  }
}
