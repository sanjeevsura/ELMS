import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../models/driver_models.dart';
import '../models/road_advisory.dart';
import '../services/driver_controller.dart';
import '../theme/driver_hud_theme.dart';

enum _ReceiptFilter { all, confirmed, unconfirmed }

class AlertHistorySheet extends StatefulWidget {
  const AlertHistorySheet({super.key, required this.history, this.controller});

  final List<DriverAlertEntry> history;
  final DriverController? controller;

  static void show(BuildContext context, DriverController controller) {
    if (!canReview(controller)) return;
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      showDragHandle: true,
      backgroundColor: DriverHudColors.surface,
      builder: (_) => AlertHistorySheet(
        history: controller.history,
        controller: controller,
      ),
    );
  }

  // A stationary indication is not proof of parking. Always ask explicitly.
  // Do not open an archive over a known moving vehicle or current advisory.
  static bool canReview(DriverController controller) =>
      !controller.state.isActionable && controller.state.speedKmh < 5;

  @override
  State<AlertHistorySheet> createState() => _AlertHistorySheetState();
}

class _AlertHistorySheetState extends State<AlertHistorySheet> {
  final _search = TextEditingController();
  _ReceiptFilter _filter = _ReceiptFilter.all;
  bool _parked = false;
  bool _searchOpen = false;
  String? _copiedId;
  bool _closing = false;

  @override
  void initState() {
    super.initState();
    widget.controller?.addListener(_onLiveChange);
  }

  void _onLiveChange() {
    if (!mounted || _closing) return;
    if (!AlertHistorySheet.canReview(widget.controller!)) {
      _closing = true;
      // The route is only this archive; never pop an underlying dashboard.
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && ModalRoute.of(context)?.isCurrent == true) {
          Navigator.of(context).pop();
        }
      });
    }
    setState(() {});
  }

  @override
  void dispose() {
    widget.controller?.removeListener(_onLiveChange);
    _search.dispose();
    super.dispose();
  }

  String _actionLabel(String action) => switch (action) {
    'MOVE_LEFT_WHEN_SAFE' => 'Safe yielding advisory',
    'MOVE_RIGHT_WHEN_SAFE' => 'Safe yielding advisory',
    'SLOW_DOWN_AND_KEEP_CLEAR' => 'Emergency vehicle very close',
    'GENERAL_WARNING' => 'General warning',
    'STAY_IN_LANE' => 'Passing advisory',
    'NO_ALERT' => 'No advisory',
    _ => action.replaceAll('_', ' '),
  };

  String _dateLabel(String raw) {
    final parsed = DateTime.tryParse(raw);
    if (parsed == null || !parsed.isUtc) return 'Time unavailable';
    final local = parsed.toLocal();
    final material = MaterialLocalizations.of(context);
    return '${material.formatMediumDate(local)} · ${material.formatTimeOfDay(TimeOfDay.fromDateTime(local))}';
  }

  bool _isServerReference(DriverAlertEntry entry) =>
      RegExp(r'^ALT-[A-F0-9]{12}$').hasMatch(entry.alertId);

  Future<void> _copy(DriverAlertEntry entry) async {
    if (!_parked || _closing || !_isServerReference(entry)) return;
    try {
      await Clipboard.setData(ClipboardData(text: entry.alertId));
      if (mounted) setState(() => _copiedId = entry.alertId);
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Could not copy alert reference.')),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final entries = widget.controller?.history ?? widget.history;
    final term = _search.text.trim().toLowerCase();
    final visible = entries.where((entry) {
      if (_filter == _ReceiptFilter.confirmed && !entry.acknowledged)
        return false;
      if (_filter == _ReceiptFilter.unconfirmed && entry.acknowledged)
        return false;
      return term.isEmpty ||
          '${entry.alertId} ${entry.emergencyId} ${_actionLabel(entry.action)}'
              .toLowerCase()
              .contains(term);
    }).toList();
    final reducedMotion = MediaQuery.disableAnimationsOf(context);
    final safeToReview =
        !_closing &&
        (widget.controller == null ||
            AlertHistorySheet.canReview(widget.controller!));

    return SafeArea(
      top: false,
      child: Padding(
        padding: EdgeInsets.fromLTRB(
          18,
          0,
          18,
          16 + MediaQuery.viewInsetsOf(context).bottom,
        ),
        child: SizedBox(
          height: MediaQuery.sizeOf(context).height * 0.74,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  const Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Alert archive',
                          style: TextStyle(
                            fontSize: 23,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                        Text(
                          'Past events · not live guidance',
                          style: TextStyle(
                            color: DriverHudColors.textSecondary,
                          ),
                        ),
                      ],
                    ),
                  ),
                  IconButton(
                    tooltip: 'Close archive',
                    onPressed: () => Navigator.of(context).pop(),
                    icon: const Icon(Icons.close),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              if (!safeToReview)
                const Expanded(
                  child: Center(child: Text('Return to live guidance.')),
                )
              else if (!_parked)
                Expanded(
                  child: Center(
                    child: SingleChildScrollView(
                      child: Column(
                        children: [
                          const Icon(
                            Icons.local_parking_rounded,
                            size: 52,
                            color: DriverHudColors.indigo,
                          ),
                          const SizedBox(height: 12),
                          const Text(
                            'Review only when parked',
                            textAlign: TextAlign.center,
                            style: TextStyle(
                              fontSize: 20,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                          const SizedBox(height: 8),
                          const Text(
                            'Past alerts cannot tell you whether the road is clear now. Never browse while driving.',
                            textAlign: TextAlign.center,
                          ),
                          const SizedBox(height: 20),
                          FilledButton.icon(
                            onPressed: () => setState(() => _parked = true),
                            icon: const Icon(Icons.check),
                            label: const Text('I am safely parked'),
                          ),
                        ],
                      ),
                    ),
                  ),
                )
              else
                Expanded(
                  child: ListView(
                    keyboardDismissBehavior:
                        ScrollViewKeyboardDismissBehavior.onDrag,
                    children: [
                      Row(
                        children: [
                          Expanded(
                            child: Text(
                              '${visible.length} of ${entries.length} saved events',
                              style: const TextStyle(
                                color: DriverHudColors.textSecondary,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),
                          IconButton(
                            tooltip: _searchOpen
                                ? 'Close search'
                                : 'Search archive',
                            onPressed: () => setState(() {
                              _searchOpen = !_searchOpen;
                              if (!_searchOpen) _search.clear();
                            }),
                            icon: Icon(
                              _searchOpen ? Icons.close : Icons.search,
                            ),
                          ),
                        ],
                      ),
                      AnimatedSize(
                        alignment: Alignment.topCenter,
                        duration: reducedMotion
                            ? Duration.zero
                            : const Duration(milliseconds: 180),
                        child: _searchOpen
                            ? Padding(
                                padding: const EdgeInsets.only(bottom: 8),
                                child: TextField(
                                  key: const ValueKey('archive-search'),
                                  controller: _search,
                                  onChanged: (_) => setState(() {}),
                                  textInputAction: TextInputAction.search,
                                  decoration: const InputDecoration(
                                    prefixIcon: Icon(Icons.search),
                                    hintText: 'Alert, vehicle or advisory',
                                    border: OutlineInputBorder(),
                                  ),
                                ),
                              )
                            : const SizedBox(width: double.infinity),
                      ),
                      Wrap(
                        spacing: 8,
                        children: [
                          for (final option in _ReceiptFilter.values)
                            ChoiceChip(
                              label: Text(switch (option) {
                                _ReceiptFilter.all => 'All',
                                _ReceiptFilter.confirmed => 'Acknowledged',
                                _ReceiptFilter.unconfirmed => 'Not confirmed',
                              }),
                              selected: _filter == option,
                              selectedColor: DriverHudColors.indigo,
                              checkmarkColor: Colors.white,
                              labelStyle: TextStyle(
                                color: _filter == option
                                    ? Colors.white
                                    : DriverHudColors.textPrimary,
                                fontWeight: FontWeight.w600,
                              ),
                              onSelected: (_) =>
                                  setState(() => _filter = option),
                            ),
                        ],
                      ),
                      const Padding(
                        padding: EdgeInsets.symmetric(vertical: 8),
                        child: Text(
                          'Acknowledged means receipt recorded, not that a driver moved or a lane cleared.',
                          style: TextStyle(
                            fontSize: 12,
                            color: DriverHudColors.textSecondary,
                          ),
                        ),
                      ),
                      if (visible.isEmpty)
                        Padding(
                          padding: const EdgeInsets.symmetric(vertical: 24),
                          child: Center(
                            child: Text(
                              entries.isEmpty
                                  ? 'No saved alerts yet.'
                                  : 'No matching alerts.',
                              style: const TextStyle(
                                color: DriverHudColors.textSecondary,
                              ),
                            ),
                          ),
                        )
                      else
                        for (final entry in visible)
                          Padding(
                            padding: const EdgeInsets.only(bottom: 8),
                            child: _entryCard(entry, reducedMotion),
                          ),
                    ],
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _entryCard(DriverAlertEntry item, bool reducedMotion) {
    final copied = _copiedId == item.alertId;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: DriverHudColors.background,
        border: Border.all(color: DriverHudColors.border),
        borderRadius: BorderRadius.circular(16),
      ),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                const Icon(
                  Icons.history,
                  color: DriverHudColors.indigo,
                  size: 20,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    '${RoadAdvisory(action: item.action, vehicleType: item.emergencyType, multiple: item.safetyStatus == 'MULTIPLE_EMERGENCIES').typeLabel} · ${item.emergencyId}',
                    style: const TextStyle(fontWeight: FontWeight.w800),
                  ),
                ),
                if (_isServerReference(item))
                  IconButton(
                    tooltip: copied
                        ? 'Alert reference copied'
                        : 'Copy alert reference',
                    onPressed: () => _copy(item),
                    icon: AnimatedSwitcher(
                      duration: reducedMotion
                          ? Duration.zero
                          : const Duration(milliseconds: 170),
                      child: Icon(
                        copied ? Icons.check_rounded : Icons.copy_outlined,
                        key: ValueKey(copied),
                        color: DriverHudColors.indigo,
                      ),
                    ),
                  ),
              ],
            ),
            Text(
              _actionLabel(item.action),
              style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
            ),
            const SizedBox(height: 4),
            Text(
              _dateLabel(item.timestamp),
              style: const TextStyle(
                color: DriverHudColors.textSecondary,
                fontSize: 12,
              ),
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 6,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Icon(
                  item.acknowledged
                      ? Icons.check_circle_outline
                      : Icons.schedule,
                  size: 16,
                  color: item.acknowledged
                      ? DriverHudColors.emerald
                      : DriverHudColors.amber,
                ),
                Text(
                  item.acknowledged
                      ? 'Receipt acknowledged'
                      : 'Receipt not confirmed',
                  style: TextStyle(
                    fontWeight: FontWeight.w600,
                    color: item.acknowledged
                        ? DriverHudColors.emerald
                        : DriverHudColors.amber,
                  ),
                ),
              ],
            ),
            if (_isServerReference(item))
              Padding(
                padding: const EdgeInsets.only(top: 6),
                child: Text(
                  copied ? 'Copied · ${item.alertId}' : item.alertId,
                  style: const TextStyle(
                    fontSize: 11,
                    color: DriverHudColors.textSecondary,
                  ),
                ),
              )
            else
              const Padding(
                padding: EdgeInsets.only(top: 6),
                child: Text(
                  'Local event · no server reference',
                  style: TextStyle(
                    fontSize: 11,
                    color: DriverHudColors.textSecondary,
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}
