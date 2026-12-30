import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:latlong2/latlong.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../models/elms_models.dart';

class FacilityRepository {
  FacilityRepository({
    http.Client? httpClient,
    this.assetLoader,
  }) : _client = httpClient ?? http.Client();

  final http.Client _client;
  final Future<String> Function()? assetLoader;
  static const String _prefRecentsKey = 'elms_recent_destinations';
  static const String _prefSavedKey = 'elms_saved_destinations';

  List<FacilityPlace>? _cachedFacilities;
  String? _datasetDisclaimer;
  String? get datasetDisclaimer => _datasetDisclaimer;

  Future<List<FacilityPlace>> loadBundledFacilities() async {
    if (_cachedFacilities != null) return _cachedFacilities!;
    try {
      final raw = await (assetLoader != null
          ? assetLoader!()
          : rootBundle.loadString('assets/facilities_in.json'));
      final decoded = jsonDecode(raw) as Map<String, dynamic>;
      _datasetDisclaimer = decoded['disclaimer'] as String?;
      final items = decoded['facilities'] as List<dynamic>? ?? const [];
      _cachedFacilities = items
          .whereType<Map<String, dynamic>>()
          .map(FacilityPlace.fromJson)
          .toList();
    } catch (_) {
      _cachedFacilities = const [];
    }
    return _cachedFacilities!;
  }

  Future<List<FacilityPlace>> getNearbyOffline({
    required LatLng origin,
    String? facilityType,
    int limit = 15,
  }) async {
    final all = await loadBundledFacilities();
    final filtered = all.where((f) {
      if (facilityType != null && facilityType.isNotEmpty) {
        return f.facilityType.toUpperCase() == facilityType.toUpperCase();
      }
      return true;
    }).map((f) {
      final distKm = _haversineKm(origin, f.location);
      return FacilityPlace(
        facilityId: f.facilityId,
        name: f.name,
        facilityType: f.facilityType,
        city: f.city,
        state: f.state,
        location: f.location,
        distanceKm: double.parse(distKm.toStringAsFixed(2)),
        offlineCached: true,
        capabilitiesVerified: f.capabilitiesVerified,
        bedAvailabilityKnown: f.bedAvailabilityKnown,
      );
    }).toList();
    filtered.sort((a, b) => (a.distanceKm ?? 99999).compareTo(b.distanceKm ?? 99999));
    return filtered.take(limit).toList();
  }

  Future<List<SavedDestination>> searchPlaces({
    required String query,
    required LatLng origin,
    String? facilityType,
  }) async {
    final trimmed = query.trim();
    final offline = await getNearbyOffline(origin: origin, facilityType: facilityType, limit: 25);
    final results = <SavedDestination>[];
    for (final f in offline) {
      final hay = '${f.name} ${f.city} ${f.state}'.toLowerCase();
      if (trimmed.isEmpty || hay.contains(trimmed.toLowerCase())) {
        results.add(
          SavedDestination(
            name: f.name,
            subtitle:
                '${f.city}, ${f.state} · ${f.distanceKm?.toStringAsFixed(1) ?? '--'} km (Cached coordinates only)',
            latitude: f.location.latitude,
            longitude: f.location.longitude,
          ),
        );
      }
    }

    if (trimmed.length >= 3) {
      try {
        final uri = Uri.https('nominatim.openstreetmap.org', '/search', {
          'q': trimmed,
          'format': 'jsonv2',
          'limit': '5',
          'countrycodes': 'in',
        });
        final resp = await _client.get(
          uri,
          headers: const {'User-Agent': 'ELMS-Emergency-Command/2.1 (research-prototype)'},
        ).timeout(const Duration(seconds: 4));
        if (resp.statusCode == 200) {
          final arr = jsonDecode(resp.body) as List<dynamic>;
          for (final item in arr) {
            if (item is Map<String, dynamic>) {
              final lat = double.tryParse('${item['lat']}');
              final lon = double.tryParse('${item['lon']}');
              final display = item['display_name'] as String? ?? trimmed;
              if (lat != null && lon != null) {
                results.add(
                  SavedDestination(
                    name: display.split(',').first.trim(),
                    subtitle: 'OSM Nominatim · ${display.split(',').skip(1).take(2).join(', ').trim()}',
                    latitude: lat,
                    longitude: lon,
                  ),
                );
              }
            }
          }
        }
      } catch (_) {}
    }
    return results;
  }

  Future<List<SavedDestination>> loadRecents() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getStringList(_prefRecentsKey) ?? const [];
    return raw.map((e) => SavedDestination.fromJson(jsonDecode(e) as Map<String, dynamic>)).toList();
  }

  Future<List<SavedDestination>> loadSavedFavorites() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getStringList(_prefSavedKey) ?? const [];
    return raw.map((e) => SavedDestination.fromJson(jsonDecode(e) as Map<String, dynamic>)).toList();
  }

  Future<void> recordRecent(SavedDestination dest) async {
    final prefs = await SharedPreferences.getInstance();
    final existing = await loadRecents();
    final next = [
      dest,
      ...existing.where((d) => d.name != dest.name),
    ].take(8).toList();
    await prefs.setStringList(_prefRecentsKey, next.map((e) => jsonEncode(e.toJson())).toList());
  }

  Future<void> toggleSavedFavorite(SavedDestination dest) async {
    final prefs = await SharedPreferences.getInstance();
    final existing = await loadSavedFavorites();
    final has = existing.any((d) => d.name == dest.name);
    final next = has
        ? existing.where((d) => d.name != dest.name).toList()
        : [
            SavedDestination(
              name: dest.name,
              subtitle: dest.subtitle,
              latitude: dest.latitude,
              longitude: dest.longitude,
              isFavorite: true,
            ),
            ...existing,
          ].take(12).toList();
    await prefs.setStringList(_prefSavedKey, next.map((e) => jsonEncode(e.toJson())).toList());
  }

  static double _haversineKm(LatLng a, LatLng b) {
    const r = 6371.0;
    final dLat = (b.latitude - a.latitude) * math.pi / 180.0;
    final dLon = (b.longitude - a.longitude) * math.pi / 180.0;
    final sinDLat = math.sin(dLat / 2);
    final sinDLon = math.sin(dLon / 2);
    final h = sinDLat * sinDLat +
        math.cos(a.latitude * math.pi / 180.0) *
            math.cos(b.latitude * math.pi / 180.0) *
            sinDLon *
            sinDLon;
    return r * 2.0 * math.atan2(math.sqrt(h), math.sqrt(math.max(0.0, 1.0 - h)));
  }
}
