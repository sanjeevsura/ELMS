import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

class QueuedSyncOp {
  const QueuedSyncOp({
    required this.id,
    required this.kind,
    required this.payload,
    required this.createdAtIso,
    this.attempts = 0,
  });

  final String id;
  final String kind; // 'acknowledge' | 'consent' | 'location'
  final Map<String, dynamic> payload;
  final String createdAtIso;
  final int attempts;

  QueuedSyncOp withAttempt() => QueuedSyncOp(
        id: id,
        kind: kind,
        payload: payload,
        createdAtIso: createdAtIso,
        attempts: attempts + 1,
      );

  Map<String, dynamic> toJson() => {
        'id': id,
        'kind': kind,
        'payload': payload,
        'createdAtIso': createdAtIso,
        'attempts': attempts,
      };

  factory QueuedSyncOp.fromJson(Map<String, dynamic> json) => QueuedSyncOp(
        id: json['id'] as String? ?? 'op',
        kind: json['kind'] as String? ?? 'location',
        payload: (json['payload'] as Map<String, dynamic>?) ?? const {},
        createdAtIso: json['createdAtIso'] as String? ?? '',
        attempts: (json['attempts'] as num?)?.toInt() ?? 0,
      );
}

class OfflineSyncQueue {
  static const String _prefKey = 'elms_driver_offline_sync_queue';
  List<QueuedSyncOp> _ops = [];

  List<QueuedSyncOp> get pending => List.unmodifiable(_ops);
  int get count => _ops.length;

  Future<void> load() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getStringList(_prefKey) ?? const [];
      _ops = raw
          .map((e) => QueuedSyncOp.fromJson(jsonDecode(e) as Map<String, dynamic>))
          .toList();
    } catch (_) {
      _ops = [];
    }
  }

  Future<void> _save() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setStringList(_prefKey, _ops.map((e) => jsonEncode(e.toJson())).toList());
    } catch (_) {}
  }

  Future<void> enqueue(QueuedSyncOp op) async {
    // Deduplicate idempotent ops by same (kind, id) keeping newest payload
    _ops.removeWhere((existing) => existing.kind == op.kind && existing.id == op.id);
    _ops.add(op);
    if (_ops.length > 40) {
      _ops = _ops.sublist(_ops.length - 40);
    }
    await _save();
  }

  Future<void> remove(String kind, String id) async {
    _ops.removeWhere((op) => op.kind == kind && op.id == id);
    await _save();
  }

  Future<void> replaceAll(List<QueuedSyncOp> next) async {
    _ops = List.of(next);
    await _save();
  }

  Future<void> clear() async {
    _ops.clear();
    await _save();
  }
}
