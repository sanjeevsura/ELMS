import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:archive/archive.dart';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:latlong2/latlong.dart';

class MappedPlace {
  const MappedPlace({
    required this.id,
    required this.kind,
    required this.name,
    required this.aliases,
    required this.point,
    this.normalizedName,
    this.searchIndex,
  });
  final String id;
  final String kind;
  final String name;
  final String aliases;
  final LatLng point;
  final String? normalizedName;
  final String? searchIndex;
  bool get isHospital => kind == 'hospital';
  bool get isFacility => const {
    'hospital',
    'fire_station',
    'police',
    'emergency_department',
  }.contains(kind);
  String get kindLabel => switch (kind) {
    'hospital' => 'Hospital',
    'fire_station' => 'Fire station',
    'police' => 'Police station',
    'emergency_department' => 'Emergency department',
    _ => kind,
  };
}

class NearbyPlace {
  const NearbyPlace(this.place, this.distanceM);
  final MappedPlace place;
  final double distanceM;
}

class PlaceDirectory {
  const PlaceDirectory({
    required this.places,
    required this.snapshot,
    required this.coverage,
    this.facilitySnapshot,
  });
  final List<MappedPlace> places;
  final String snapshot;
  final String coverage;
  final String? facilitySnapshot;

  static Future<PlaceDirectory>? _loading;
  static Future<PlaceDirectory> load() async {
    try {
      return await (_loading ??= _loadAssets());
    } catch (_) {
      _loading = null;
      rethrow;
    }
  }

  static Future<PlaceDirectory> _loadAssets() async {
    final index = jsonDecode(
      await rootBundle.loadString('assets/places/index.json'),
    ) as Map<String, dynamic>;
    final files = (index['chunks'] as List).cast<String>();
    final chunks = await Future.wait(
      files.map((name) async {
        final bytes = await rootBundle.load('assets/places/$name');
        return bytes.buffer.asUint8List(
          bytes.offsetInBytes,
          bytes.lengthInBytes,
        );
      }),
    );
    final places = await compute(_decodePlaces, chunks);
    if (places.length != index['records'])
      throw StateError('Incomplete place directory');
    final facility = index['facilities'] as Map<String, dynamic>?;
    var expandedPlaces = places;
    if (facility != null) {
      final data = await rootBundle.load('assets/places/${facility['file']}');
      final rows = await compute(_decodePlaces, [
        data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes),
      ]);
      if (rows.length != facility['records'])
        throw StateError('Incomplete offline facilities directory');
      expandedPlaces = [...places, ...rows];
    }
    return PlaceDirectory(
      places: expandedPlaces,
      facilitySnapshot: facility?['snapshot'] as String?,
      snapshot: index['snapshot'] as String,
      coverage: index['coverage'] as String,
    );
  }

  List<MappedPlace> search(String raw, {int limit = 12}) {
    final query = raw.trim().toLowerCase();
    if (query.length < 2) return const [];
    final words = query.split(RegExp(r'\s+'));
    final matches = <(MappedPlace, int)>[];
    int compare((MappedPlace, int) a, (MappedPlace, int) b) {
      final rank = a.$2.compareTo(b.$2);
      return rank == 0 ? a.$1.name.compareTo(b.$1.name) : rank;
    }

    for (final p in places) {
      final name = p.normalizedName ?? p.name.toLowerCase();
      final haystack =
          p.searchIndex ??
          '$name ${p.aliases.toLowerCase()} ${p.kindLabel.toLowerCase()}';
      if (!words.every(haystack.contains)) continue;
      final rank = name == query
          ? 0
          : name.startsWith(query)
          ? 1
          : name.contains(query)
          ? 2
          : 3;
      final candidate = (p, rank);
      if (limit <= 0) return const [];
      if (matches.length == limit && compare(candidate, matches.last) >= 0)
        continue;
      matches.add(candidate);
      matches.sort(compare);
      if (matches.length > limit) matches.removeLast();
    }
    return matches.map((p) => p.$1).toList();
  }

  List<NearbyPlace> nearbyHospitals(
    LatLng center, {
    int limit = 12,
    double radiusM = 50000,
  }) => nearbyFacilities(
    center,
    kind: 'hospital',
    limit: limit,
    radiusM: radiusM,
  );

  List<NearbyPlace> nearbyFacilities(
    LatLng center, {
    required String kind,
    int limit = 12,
    double radiusM = 50000,
  }) {
    final result = <NearbyPlace>[];
    for (final p in places) {
      if (p.kind != kind ||
          (p.point.latitude - center.latitude).abs() > radiusM / 110000)
        continue;
      final distance = distanceMeters(center, p.point);
      if (distance <= radiusM) result.add(NearbyPlace(p, distance));
    }
    result.sort((a, b) => a.distanceM.compareTo(b.distanceM));
    return result.take(limit).toList();
  }

  static double distanceMeters(LatLng a, LatLng b) {
    final r = math.pi / 180.0;
    final dLat = (b.latitude - a.latitude) * r;
    final dLon = (b.longitude - a.longitude) * r;
    final sinLat = math.sin(dLat / 2);
    final sinLon = math.sin(dLon / 2);
    final h =
        (sinLat * sinLat +
                math.cos(a.latitude * r) *
                    math.cos(b.latitude * r) *
                    sinLon *
                    sinLon)
            .clamp(0.0, 1.0)
            .toDouble();
    return 6371008.8 * 2 * math.asin(math.sqrt(h));
  }
}

List<MappedPlace> _decodePlaces(List<Uint8List> chunks) {
  final packed = BytesBuilder(copy: false);
  for (final bytes in chunks) {
    packed.add(bytes);
  }
  final decoded = GZipDecoder().decodeBytes(
    packed.takeBytes(),
    verify: true,
    maxOutputSize: 15000000,
  );
  final rows = jsonDecode(utf8.decode(decoded)) as List<dynamic>;
  final result = <MappedPlace>[];
  for (final row in rows) {
    if (row is! List || row.length != 6) continue;
    final lat = (row[4] as num).toDouble();
    final lon = (row[5] as num).toDouble();
    if (!lat.isFinite || !lon.isFinite || lat.abs() > 90 || lon.abs() > 180)
      continue;
    result.add(
      MappedPlace(
        id: row[0] as String,
        kind: row[1] as String,
        name: row[2] as String,
        aliases: row[3] as String,
        point: LatLng(lat, lon),
        normalizedName: (row[2] as String).toLowerCase(),
        searchIndex:
            '${row[2]} ${row[3]} ${row[1]} ${row[1] == 'police' ? 'police station' : (row[1] as String).replaceAll('_', ' ')}'
                .toLowerCase(),
      ),
    );
  }
  return result;
}

/// Explicit secondary map lookup, separate from ELMS telemetry and credentials.
class ExternalPlaceMaps {
  static const _channel = MethodChannel('elms/place_maps');
  static Future<void> openSearch(String query) async {
    final url = Uri.https('www.google.com', '/maps/search/', {
      'api': '1',
      'query': query,
    });
    await _channel.invokeMethod<void>('openSearch', {'url': url.toString()});
  }
}
