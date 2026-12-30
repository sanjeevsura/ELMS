import 'package:flutter/material.dart';

import '../core/design/elms_components.dart';
import '../core/theme/hud_theme.dart';
import '../models/elms_models.dart';
import '../services/emergency_controller.dart';
import 'mission_report_screen.dart';

class MissionHistoryScreen extends StatefulWidget {
  const MissionHistoryScreen({super.key, required this.controller});

  final EmergencyController controller;

  @override
  State<MissionHistoryScreen> createState() => _MissionHistoryScreenState();
}

class _MissionHistoryScreenState extends State<MissionHistoryScreen> {
  String _query = '';
  String _filterType = 'ALL';
  bool _loading = true;
  List<MissionHistoryEntry> _entries = const [];

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() => _loading = true);
    final items = await widget.controller.loadMissionHistory();
    if (!mounted) return;
    setState(() {
      _entries = items;
      _loading = false;
    });
  }

  Future<void> _openReport(String emergencyId) async {
    final report = await widget.controller.loadReportForMission(emergencyId);
    if (!mounted || report == null) return;
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => MissionReportScreen(report: report),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final p = ElmsPalette.of(context);
    final filtered = _entries.where((m) {
      if (_filterType != 'ALL' && m.emergencyType.toUpperCase() != _filterType) {
        return false;
      }
      if (_query.isNotEmpty) {
        final q = _query.toLowerCase();
        return m.emergencyId.toLowerCase().contains(q) ||
            m.emergencyType.toLowerCase().contains(q) ||
            m.status.toLowerCase().contains(q);
      }
      return true;
    }).toList();

    return Scaffold(
      backgroundColor: p.background,
      appBar: AppBar(
        backgroundColor: p.surface,
        foregroundColor: p.textPrimary,
        elevation: 0,
        title: const Text(
          'Mission History & Reports',
          style: TextStyle(fontSize: 17, fontWeight: FontWeight.w800),
        ),
        actions: [
          IconButton(
            tooltip: 'Refresh',
            onPressed: _load,
            icon: const Icon(Icons.refresh_rounded),
          ),
        ],
      ),
      body: SafeArea(
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
              child: TextField(
                decoration: InputDecoration(
                  hintText: 'Search by mission ID, type, or status...',
                  prefixIcon: const Icon(Icons.search_rounded),
                  filled: true,
                  fillColor: p.surface,
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(12),
                    borderSide: BorderSide(color: p.border),
                  ),
                ),
                onChanged: (v) => setState(() => _query = v.trim()),
              ),
            ),
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: Row(
                children: ['ALL', 'AMBULANCE', 'FIRE', 'POLICE'].map((t) {
                  return Padding(
                    padding: const EdgeInsets.only(right: 8),
                    child: ChoiceChip(
                      label: Text(t),
                      selected: _filterType == t,
                      onSelected: (_) => setState(() => _filterType = t),
                    ),
                  );
                }).toList(),
              ),
            ),
            const SizedBox(height: 8),
            Expanded(
              child: _loading
                  ? const Center(child: CircularProgressIndicator())
                  : filtered.isEmpty
                      ? Center(
                          child: Text(
                            'No matching mission history found.',
                            style: TextStyle(color: p.textSecondary),
                          ),
                        )
                      : ListView.separated(
                          padding: const EdgeInsets.all(16),
                          itemCount: filtered.length,
                          separatorBuilder: (_, _) => const SizedBox(height: 10),
                          itemBuilder: (_, idx) {
                            final item = filtered[idx];
                            final isAct = item.status == 'ACTIVE';
                            return InkWell(
                              onTap: () => _openReport(item.emergencyId),
                              borderRadius: BorderRadius.circular(12),
                              child: Container(
                                padding: const EdgeInsets.all(14),
                                decoration: BoxDecoration(
                                  color: p.surface,
                                  borderRadius: BorderRadius.circular(12),
                                  border: Border.all(color: p.border),
                                ),
                                child: Row(
                                  children: [
                                    ElmsStatusChip(
                                      label: item.status,
                                      color: isAct ? p.red : p.emerald,
                                      backgroundColor: isAct ? p.redContainer : p.softMint,
                                      icon: isAct ? Icons.sensors_rounded : Icons.check_circle_outline,
                                    ),
                                    const SizedBox(width: 10),
                                    Expanded(
                                      child: Column(
                                        crossAxisAlignment: CrossAxisAlignment.start,
                                        children: [
                                          Text(
                                            '${item.emergencyId} · ${item.emergencyType}',
                                            style: TextStyle(
                                              color: p.textPrimary,
                                              fontWeight: FontWeight.w800,
                                            ),
                                          ),
                                          const SizedBox(height: 2),
                                          Text(
                                            '${item.isSimulated ? 'SIMULATION' : 'LIVE'} · Rev v${item.routeVersion} · ${item.updatedAt ?? ''}',
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                            style: TextStyle(color: p.textSecondary, fontSize: 11.5),
                                          ),
                                        ],
                                      ),
                                    ),
                                    Icon(Icons.chevron_right_rounded, color: p.textSecondary),
                                  ],
                                ),
                              ),
                            );
                          },
                        ),
            ),
          ],
        ),
      ),
    );
  }
}
