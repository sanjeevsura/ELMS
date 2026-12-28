import 'package:driver_app/models/driver_models.dart';
import 'package:driver_app/services/driver_controller.dart';
import 'package:driver_app/services/place_directory.dart';
import 'package:driver_app/widgets/driver_place_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:latlong2/latlong.dart';

class _Controller extends ChangeNotifier implements DriverController {
  @override
  DriverGuidanceState state = DriverGuidanceState.initial();
  void moving() {
    state = state.copyWith(speedKmh: 30);
    notifyListeners();
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

const places = PlaceDirectory(
  snapshot: '2026-12-27T21:21:36Z',
  coverage: 'synthetic widget fixture only',
  places: [
    MappedPlace(
      id: 'fixture-1',
      kind: 'town',
      name: 'Test Town',
      aliases: '',
      point: LatLng(10, 78),
    ),
  ],
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test('actual bundle searches real places offline', () async {
    final directory = await PlaceDirectory.load();
    expect(directory.places.length, 127149);
    expect(directory.places.where((p) => p.kind == "fire_station").length, 287);
    expect(directory.places.where((p) => p.kind == "police").length, 1963);
    expect(
      directory.places.where((p) => p.kind == "emergency_department").length,
      696,
    );
    expect(
      directory
          .search('Madurai')
          .any((p) => p.name.toLowerCase().contains('madurai')),
      isTrue,
    );
  });

  testWidgets('parked search selects a place without joining backend', (
    tester,
  ) async {
    final ctrl = _Controller();
    LatLng? selected;
    await tester.binding.setSurfaceSize(const Size(320, 640));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) {
              return TextButton(
                onPressed: () async {
                  selected = await showDialog<LatLng>(
                    context: context,
                    builder: (_) => DriverPlacePicker(
                      controller: ctrl,
                      directoryLoader: () async => places,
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
    expect(find.byKey(const ValueKey('driver_place_search')), findsNothing);
    await tester.tap(find.text('I am safely parked'));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey('driver_place_search')),
      'Test Town',
    );
    await tester.pump(const Duration(milliseconds: 200));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.widgetWithText(ListTile, 'Test Town'));
    await tester.tap(find.widgetWithText(ListTile, 'Test Town'));
    await tester.pumpAndSettle();
    expect(selected, const LatLng(10, 78));
    expect(ctrl.state.isActionable, isFalse);
    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();
    ctrl.moving();
    await tester.pumpAndSettle();
    expect(find.text('Search places'), findsNothing);
    expect(DriverPlacePicker.permitted(ctrl), isFalse);
    await tester.pumpWidget(const SizedBox.shrink());
    ctrl.dispose();
  });
}
