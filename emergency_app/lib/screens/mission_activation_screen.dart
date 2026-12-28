import 'package:flutter/material.dart';
import 'package:latlong2/latlong.dart';

import '../core/theme/hud_theme.dart';
import '../models/elms_models.dart';
import '../services/emergency_controller.dart';
import '../widgets/destination_picker.dart';

class MissionActivationScreen extends StatefulWidget {
  const MissionActivationScreen({super.key, required this.controller});

  final EmergencyController controller;

  @override
  State<MissionActivationScreen> createState() =>
      _MissionActivationScreenState();
}

class _MissionActivationScreenState extends State<MissionActivationScreen> {
  late EmergencyType _selectedType = widget.controller.emergencyType;
  bool _submitting = false;
  LatLng? _destination;

  Future<void> _chooseDestination() async {
    if (_submitting) return;
    final selected = await showDialog<LatLng>(
      context: context,
      builder: (_) => DestinationPicker(
        initial: _destination,
        currentPosition: widget.controller.freshDevicePosition,
        requestCurrentPosition: widget.controller.lookupDevicePosition,
        stationSearch: switch (widget.controller.assignedEmergencyType ??
            _selectedType) {
          EmergencyType.fire => "fire stations",
          EmergencyType.police => "police stations",
          _ => null,
        },
      ),
    );
    if (mounted && selected != null) setState(() => _destination = selected);
  }

  Future<void> _activate() async {
    if (_submitting) return;
    setState(() => _submitting = true);
    await widget.controller.startMissionWithType(
      _selectedType,
      destination: _destination,
    );
    if (!mounted) return;
    setState(() => _submitting = false);
    if (widget.controller.corridor.active) {
      Navigator.of(context).pop();
    } else {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            widget.controller.errorMessage ?? 'Mission could not be activated.',
          ),
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final vehicleId = widget.controller.corridor.emergencyId;
    final assigned = widget.controller.assignedEmergencyType;
    final secure = widget.controller.secureMode;
    final missionType = assigned ?? _selectedType;

    return Scaffold(
      backgroundColor: HudColors.background,
      body: SafeArea(
        child: Column(
          children: [
            // Header
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
              decoration: const BoxDecoration(
                color: HudColors.surface,
                border: Border(bottom: BorderSide(color: HudColors.border)),
              ),
              child: Row(
                children: [
                  IconButton(
                    icon: const Icon(
                      Icons.arrow_back_rounded,
                      color: HudColors.textPrimary,
                    ),
                    onPressed: _submitting
                        ? null
                        : () => Navigator.of(context).pop(),
                  ),
                  const SizedBox(width: 4),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'MISSION ACTIVATION',
                          style: HudTextStyles.labelSm.copyWith(
                            color: HudColors.cyan,
                            fontSize: 10,
                          ),
                        ),
                        const Text(
                          'Select Emergency Type',
                          style: TextStyle(
                            color: HudColors.textPrimary,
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
                physics: const BouncingScrollPhysics(
                  parent: AlwaysScrollableScrollPhysics(),
                ),
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    // Locked Vehicle Identity Card
                    Container(
                      padding: const EdgeInsets.all(14),
                      decoration: BoxDecoration(
                        color: HudColors.surface,
                        borderRadius: BorderRadius.circular(14),
                        border: Border.all(color: HudColors.border),
                      ),
                      child: Row(
                        children: [
                          Container(
                            width: 40,
                            height: 40,
                            decoration: BoxDecoration(
                              color: HudColors.cyanContainer,
                              borderRadius: BorderRadius.circular(10),
                              border: Border.all(
                                color: HudColors.cyan.withValues(alpha: 0.5),
                              ),
                            ),
                            child: const Icon(
                              Icons.directions_car_rounded,
                              color: HudColors.cyan,
                              size: 20,
                            ),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  'REGISTERED VEHICLE ID',
                                  style: HudTextStyles.labelSm.copyWith(
                                    fontSize: 9.5,
                                  ),
                                ),
                                const SizedBox(height: 2),
                                Text(
                                  vehicleId,
                                  style: HudTextStyles.monoLg.copyWith(
                                    fontSize: 20,
                                  ),
                                ),
                              ],
                            ),
                          ),
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 8,
                              vertical: 4,
                            ),
                            decoration: BoxDecoration(
                              color: HudColors.surfaceElevated,
                              borderRadius: BorderRadius.circular(999),
                              border: Border.all(color: HudColors.border),
                            ),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                const Icon(
                                  Icons.lock_outline,
                                  size: 11,
                                  color: HudColors.textSecondary,
                                ),
                                const SizedBox(width: 4),
                                Text(
                                  'LOCKED',
                                  style: HudTextStyles.monoSm.copyWith(
                                    fontSize: 9.5,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),

                    const SizedBox(height: 14),
                    SizedBox(
                      width: double.infinity,
                      child: FilledButton.tonalIcon(
                        style: FilledButton.styleFrom(
                          backgroundColor: HudColors.cyan,
                          foregroundColor: Colors.white,
                        ),
                        onPressed: _submitting ? null : _chooseDestination,
                        icon: const Icon(Icons.search),
                        label: Text(
                          missionType == EmergencyType.ambulance
                              ? 'Search place or nearby hospital'
                              : 'Search incident / response place',
                        ),
                      ),
                    ),
                    const SizedBox(height: 12),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        const Expanded(
                          child: Text(
                            'Mission Classification',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              color: HudColors.textPrimary,
                              fontSize: 13,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Flexible(
                          child: Text(
                            'Active dispatch class',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            textAlign: TextAlign.end,
                            style: HudTextStyles.labelSm.copyWith(fontSize: 10),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 10),

                    for (final type
                        in (secure && assigned != null
                            ? [assigned]
                            : secure
                            ? <EmergencyType>[]
                            : EmergencyType.values)) ...[
                      _MissionTypeOptionCard(
                        type: type,
                        selected: missionType == type,
                        onTap: () {
                          if (!secure) setState(() => _selectedType = type);
                        },
                      ),
                      const SizedBox(height: 10),
                    ],

                    if (secure && assigned == null)
                      const Text(
                        'Pair a provisioned vehicle ID to load its assigned emergency category.',
                      ),
                    if (secure && assigned != null)
                      const Text(
                        'Category verified from your assigned vehicle ID.',
                      ),
                    const SizedBox(height: 10),

                    // Optional, parked-only research destination input.
                    Container(
                      padding: const EdgeInsets.all(14),
                      decoration: BoxDecoration(
                        color: HudColors.surface,
                        borderRadius: BorderRadius.circular(14),
                        border: Border.all(color: HudColors.border),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              Container(
                                width: 38,
                                height: 38,
                                decoration: BoxDecoration(
                                  color: HudColors.cyanContainer,
                                  borderRadius: BorderRadius.circular(10),
                                ),
                                child: Icon(
                                  _destination == null
                                      ? Icons.flag_outlined
                                      : Icons.check_circle_outline,
                                  color: HudColors.cyan,
                                ),
                              ),
                              const SizedBox(width: 12),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      switch (missionType) {
                                        EmergencyType.ambulance =>
                                          'Patient pickup / hospital',
                                        EmergencyType.fire =>
                                          'Fire / rescue incident',
                                        EmergencyType.police =>
                                          'Police response location',
                                      },
                                      style: const TextStyle(
                                        fontWeight: FontWeight.w800,
                                        fontSize: 14,
                                        color: HudColors.textPrimary,
                                      ),
                                    ),
                                    const SizedBox(height: 3),
                                    Text(
                                      _destination == null
                                          ? 'Heading only if omitted'
                                          : '${_destination!.latitude.toStringAsFixed(5)}, ${_destination!.longitude.toStringAsFixed(5)}',
                                      style: HudTextStyles.monoSm,
                                    ),
                                  ],
                                ),
                              ),
                              if (_destination != null)
                                IconButton(
                                  tooltip: 'Clear destination',
                                  onPressed: _submitting
                                      ? null
                                      : () =>
                                            setState(() => _destination = null),
                                  icon: const Icon(Icons.close),
                                ),
                            ],
                          ),
                          const SizedBox(height: 8),
                          const Text(
                            'Choose while parked. Used for corridor prediction, not road navigation.',
                            style: TextStyle(
                              fontSize: 11,
                              color: HudColors.textSecondary,
                            ),
                          ),
                          const SizedBox(height: 6),
                          SizedBox(
                            width: double.infinity,
                            child: OutlinedButton.icon(
                              onPressed: _submitting
                                  ? null
                                  : _chooseDestination,
                              icon: const Icon(Icons.location_on_outlined),
                              label: Text(
                                _destination == null
                                    ? switch (missionType) {
                                        EmergencyType.ambulance =>
                                          'Search hospital or pickup',
                                        EmergencyType.fire =>
                                          'Search incident location',
                                        EmergencyType.police =>
                                          'Search response location',
                                      }
                                    : 'Change destination',
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 14),

                    // Dispatch Payload Confirmation
                    Container(
                      padding: const EdgeInsets.all(14),
                      decoration: BoxDecoration(
                        color: HudColors.surface,
                        borderRadius: BorderRadius.circular(14),
                        border: Border.all(color: HudColors.border),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'DISPATCH PAYLOAD CONFIRMATION',
                            style: HudTextStyles.labelSm.copyWith(
                              fontSize: 9.5,
                            ),
                          ),
                          const SizedBox(height: 10),
                          Row(
                            mainAxisAlignment: MainAxisAlignment.spaceBetween,
                            children: [
                              const Text(
                                'Vehicle ID',
                                style: TextStyle(
                                  color: HudColors.textSecondary,
                                  fontSize: 13,
                                ),
                              ),
                              Text(
                                vehicleId,
                                style: HudTextStyles.monoMd.copyWith(
                                  fontSize: 13,
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 6),
                          Row(
                            mainAxisAlignment: MainAxisAlignment.spaceBetween,
                            children: [
                              const Text(
                                'Mission Type',
                                style: TextStyle(
                                  color: HudColors.textSecondary,
                                  fontSize: 13,
                                ),
                              ),
                              Text(
                                missionType.apiValue,
                                style: HudTextStyles.monoMd.copyWith(
                                  color: _colorForType(missionType),
                                  fontSize: 13,
                                ),
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),

            Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 14),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  SizedBox(
                    width: double.infinity,
                    height: 50,
                    child: ElevatedButton.icon(
                      style: ElevatedButton.styleFrom(
                        backgroundColor: HudColors.crimson,
                        foregroundColor: Colors.white,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(12),
                        ),
                      ),
                      onPressed: _submitting ? null : _activate,
                      icon: _submitting
                          ? const SizedBox(
                              width: 18,
                              height: 18,
                              child: CircularProgressIndicator(
                                strokeWidth: 2,
                                color: Colors.white,
                              ),
                            )
                          : const Icon(Icons.emergency_share_rounded),
                      label: const Text(
                        'CONFIRM & ACTIVATE MISSION',
                        style: TextStyle(
                          fontSize: 13.5,
                          fontWeight: FontWeight.w800,
                          letterSpacing: 0.8,
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(height: 4),
                  TextButton(
                    onPressed: _submitting
                        ? null
                        : () => Navigator.of(context).pop(),
                    child: const Text(
                      'Cancel',
                      style: TextStyle(color: HudColors.textSecondary),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  static Color _colorForType(EmergencyType type) {
    return switch (type) {
      EmergencyType.ambulance => HudColors.crimson,
      EmergencyType.fire => HudColors.amber,
      EmergencyType.police => HudColors.cyan,
    };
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
    final (Color color, IconData icon) = switch (type) {
      EmergencyType.ambulance => (
        HudColors.crimson,
        Icons.medical_services_rounded,
      ),
      EmergencyType.fire => (
        HudColors.amber,
        Icons.local_fire_department_rounded,
      ),
      EmergencyType.police => (HudColors.cyan, Icons.local_police_rounded),
    };

    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(14),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 180),
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: selected ? color.withValues(alpha: 0.12) : HudColors.surface,
            borderRadius: BorderRadius.circular(14),
            border: Border.all(
              color: selected ? color : HudColors.border,
              width: selected ? 1.5 : 1.0,
            ),
          ),
          child: Row(
            children: [
              Container(
                width: 42,
                height: 42,
                decoration: BoxDecoration(
                  color: color.withValues(alpha: 0.16),
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: color.withValues(alpha: 0.45)),
                ),
                child: Icon(icon, color: color, size: 22),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      type.displayTitle,
                      style: const TextStyle(
                        color: HudColors.textPrimary,
                        fontSize: 14,
                        fontWeight: FontWeight.w800,
                        letterSpacing: 0.5,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      type.description,
                      style: const TextStyle(
                        color: HudColors.textSecondary,
                        fontSize: 11.5,
                      ),
                    ),
                  ],
                ),
              ),
              Icon(
                selected
                    ? Icons.check_circle_rounded
                    : Icons.radio_button_unchecked,
                color: selected ? color : HudColors.textSecondary,
                size: 20,
              ),
            ],
          ),
        ),
      ),
    );
  }
}
