import 'package:emergency_app/services/place_directory.dart';
import 'package:emergency_app/widgets/destination_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:latlong2/latlong.dart';

const center = LatLng(10, 78);
const fixture = PlaceDirectory(
  snapshot: '2026-12-27T21:21:36Z',
  coverage: 'synthetic widget fixtures only',
  places: [
    MappedPlace(
      id: 'fixture-1',
      kind: 'hospital',
      name: 'Test Hospital East',
      aliases: 'Test East',
      point: LatLng(10, 78.01),
    ),
    MappedPlace(
      id: 'fixture-2',
      kind: 'hospital',
      name: 'Test Hospital Far',
      aliases: '',
      point: LatLng(10, 78.07),
    ),
    MappedPlace(
      id: 'fixture-3',
      kind: 'town',
      name: 'Test Town',
      aliases: 'Example Alias',
      point: LatLng(10, 78),
    ),
    MappedPlace(
      id: 'fixture-4',
      kind: 'hospital',
      name: 'Outside Radius',
      aliases: '',
      point: LatLng(11, 78),
    ),
  ],
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'directory search handles aliases and nearby hospital distance filters',
    () {
      expect(fixture.search('example alias').single.name, 'Test Town');
      expect(fixture.search('hospital').length, 3);
      final hospitals = fixture.nearbyHospitals(center);
      expect(hospitals.map((h) => h.place.name), [
        'Test Hospital East',
        'Test Hospital Far',
      ]);
      expect(hospitals.first.distanceM, closeTo(1095, 25));
      expect(fixture.nearbyHospitals(center, radiusM: 100), isEmpty);
    },
  );

  test(
    'bundled OSM public directory contains real named places and hospitals',
    () async {
      final directory = await PlaceDirectory.load();
      expect(
        directory.places.where((p) => p.isHospital).length,
        greaterThan(1000),
      );
      expect(
        directory.places.where((p) => !p.isHospital).length,
        greaterThan(10000),
      );
      expect(
        directory
            .search('Madurai')
            .any((p) => p.name.toLowerCase().contains('madurai')),
        isTrue,
      );
      final center = const LatLng(9.9252, 78.1198);
      for (final kind in ['fire_station', 'police']) {
        final facilities = directory.nearbyFacilities(center, kind: kind);
        expect(facilities, isNotEmpty);
        expect(
          facilities.every((f) => f.place.kind == kind && f.distanceM <= 50000),
          isTrue,
        );
      }
      expect(
        directory
            .search('Madurai Airport Fire Station')
            .any((p) => p.kind == 'fire_station'),
        isTrue,
      );
      expect(
        directory
            .search('Anna Nagar Police Station')
            .any((p) => p.kind == 'police'),
        isTrue,
      );
      final nearby = directory.nearbyHospitals(center);
      expect(nearby, isNotEmpty);
      expect(
        nearby.every((p) => p.place.isHospital && p.distanceM <= 50000),
        isTrue,
      );
    },
  );

  testWidgets(
    'parked search selects typed place and checks nearby hospitals without backend',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(390, 844));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      LatLng? result;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (context) {
                return TextButton(
                  onPressed: () async {
                    result = await showDialog<LatLng>(
                      context: context,
                      builder: (_) => DestinationPicker(
                        directoryLoader: () async => fixture,
                        requestCurrentPosition: () async => center,
                      ),
                    );
                  },
                  child: const Text('Open'),
                );
              },
            ),
          ),
        ),
      );
      await tester.tap(find.text('Open'));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const ValueKey('place_search')),
        'Test Town',
      );
      await tester.pump(const Duration(milliseconds: 200));
      await tester.pumpAndSettle();
      expect(find.widgetWithText(ListTile, 'Test Town'), findsOneWidget);
      await tester.ensureVisible(find.widgetWithText(ListTile, 'Test Town'));
      await tester.tap(find.widgetWithText(ListTile, 'Test Town'));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('Nearby hospitals'));
      await tester.tap(find.text('Nearby hospitals'));
      await tester.pumpAndSettle();
      expect(find.text('Test Hospital East'), findsOneWidget);
      expect(find.text('1.1 km'), findsOneWidget);
      expect(find.text('Outside Radius'), findsNothing);
      await tester.ensureVisible(
        find.widgetWithText(ListTile, 'Test Hospital East'),
      );
      await tester.tap(find.widgetWithText(ListTile, 'Test Hospital East'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(FilledButton, 'Set destination'));
      await tester.pumpAndSettle();
      expect(result, const LatLng(10, 78.01));
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'hospital discovery requests real GPS and stays usable if GPS fails',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(320, 640));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      var gpsRequests = 0;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (context) {
                return TextButton(
                  onPressed: () => showDialog<LatLng>(
                    context: context,
                    builder: (_) => DestinationPicker(
                      browseOnly: true,
                      startWithHospitals: true,
                      directoryLoader: () async => fixture,
                      requestCurrentPosition: () async {
                        gpsRequests++;
                        return null;
                      },
                    ),
                  ),
                  child: const Text('Open'),
                );
              },
            ),
          ),
        ),
      );
      await tester.tap(find.text('Open'));
      await tester.pumpAndSettle();
      expect(gpsRequests, 1);
      expect(find.textContaining('GPS unavailable'), findsOneWidget);
      expect(find.text('Test Hospital East'), findsNothing);
      await tester.enterText(
        find.byKey(const ValueKey('place_search')),
        'Test Town',
      );
      await tester.pump(const Duration(milliseconds: 200));
      await tester.pumpAndSettle();
      expect(find.widgetWithText(ListTile, 'Test Town'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );
}
