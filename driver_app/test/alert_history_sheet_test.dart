import 'package:driver_app/models/driver_models.dart';
import 'package:driver_app/services/driver_controller.dart';
import 'package:driver_app/theme/driver_hud_theme.dart';
import 'package:driver_app/widgets/alert_history_sheet.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

const confirmed = DriverAlertEntry(
  alertId: 'ALT-ABCDEF123456',
  emergencyId: 'AMB001',
  action: 'MOVE_LEFT_WHEN_SAFE',
  distanceM: 135,
  etaSeconds: 9,
  obstructionScore: 72,
  safetyStatus: 'OBSTRUCTING',
  reason: '',
  timestamp: '2026-12-28T11:30:00Z',
  acknowledged: true,
);
const local = DriverAlertEntry(
  alertId: 'WS-1234',
  emergencyId: 'AMB002',
  action: 'GENERAL_WARNING',
  distanceM: 0,
  etaSeconds: 0,
  obstructionScore: 0,
  safetyStatus: 'WARNING',
  reason: '',
  timestamp: 'invalid',
);

class _HistoryController extends ChangeNotifier implements DriverController {
  @override
  DriverGuidanceState state = DriverGuidanceState.initial();

  @override
  List<DriverAlertEntry> get history => [confirmed, local];

  void setMotion(double speed) {
    state = state.copyWith(speedKmh: speed);
    notifyListeners();
  }

  void alert() {
    state = state.copyWith(
      guidanceStatus: 'ACTIVE',
      assignedAction: 'GENERAL_WARNING',
    );
    notifyListeners();
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

Widget _harness(_HistoryController controller) => MaterialApp(
  theme: buildDriverHudTheme(),
  home: Builder(
    builder: (context) => Scaffold(
      body: Center(
        child: TextButton(
          onPressed: () => AlertHistorySheet.show(context, controller),
          child: const Text('Open archive'),
        ),
      ),
    ),
  ),
);

Future<void> _openArchive(
  WidgetTester tester,
  _HistoryController controller,
) async {
  await tester.pumpWidget(_harness(controller));
  await tester.tap(find.text('Open archive'));
  await tester.pumpAndSettle();
}

void main() {
  testWidgets(
    'archive requires explicit parking, filters and searches real events',
    (tester) async {
      final controller = _HistoryController();
      await tester.binding.setSurfaceSize(const Size(320, 640));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await _openArchive(tester, controller);
      expect(find.text('Review only when parked'), findsOneWidget);
      expect(find.text('AMB001'), findsNothing);
      await tester.tap(find.text('I am safely parked'));
      await tester.pumpAndSettle();
      expect(find.text('2 of 2 saved events'), findsOneWidget);
      expect(find.text('Safe yielding advisory'), findsOneWidget);
      await tester.tap(find.text('Not confirmed'));
      await tester.pumpAndSettle();
      expect(find.text('1 of 2 saved events'), findsOneWidget);
      expect(find.text('General warning'), findsOneWidget);
      expect(find.text('Time unavailable'), findsOneWidget);
      expect(find.text('Local event · no server reference'), findsOneWidget);
      expect(find.byTooltip('Copy alert reference'), findsNothing);
      await tester.tap(find.text('All'));
      await tester.tap(find.byTooltip('Search archive'));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const ValueKey('archive-search')),
        'abcDEF',
      );
      await tester.pumpAndSettle();
      expect(find.text('1 of 2 saved events'), findsOneWidget);
      await tester.scrollUntilVisible(
        find.text('Safe yielding advisory'),
        100,
        scrollable: find
            .descendant(
              of: find.byType(ListView),
              matching: find.byType(Scrollable),
            )
            .first,
      );
      expect(find.text('Safe yielding advisory'), findsOneWidget);
      await tester.drag(find.byType(ListView), const Offset(0, 500));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const ValueKey('archive-search')),
        'not found',
      );
      await tester.pumpAndSettle();
      await tester.scrollUntilVisible(
        find.text('No matching alerts.'),
        100,
        scrollable: find
            .descendant(
              of: find.byType(ListView),
              matching: find.byType(Scrollable),
            )
            .first,
      );
      expect(find.text('No matching alerts.'), findsOneWidget);
      await tester.drag(find.byType(ListView), const Offset(0, 500));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Close search'));
      await tester.pumpAndSettle();
      expect(find.text('2 of 2 saved events'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
      controller.dispose();
    },
  );

  testWidgets(
    'copy confirms only an actual server reference after clipboard success',
    (tester) async {
      final controller = _HistoryController();
      String? clipboard;
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
        if (call.method == 'Clipboard.setData')
          clipboard = call.arguments['text'] as String?;
        return null;
      });
      addTearDown(
        () => messenger.setMockMethodCallHandler(SystemChannels.platform, null),
      );
      await _openArchive(tester, controller);
      await tester.tap(find.text('I am safely parked'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Acknowledged'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Copy alert reference'));
      await tester.pumpAndSettle();
      expect(clipboard, confirmed.alertId);
      expect(find.byTooltip('Alert reference copied'), findsOneWidget);
      expect(find.text('Copied · ${confirmed.alertId}'), findsOneWidget);
      await tester.pumpWidget(const SizedBox.shrink());
      controller.dispose();
    },
  );

  testWidgets('new advisory closes archive and movement prevents reopening', (
    tester,
  ) async {
    final controller = _HistoryController();
    await _openArchive(tester, controller);
    await tester.tap(find.text('I am safely parked'));
    await tester.pumpAndSettle();
    controller.alert();
    await tester.pumpAndSettle();
    expect(find.text('Alert archive'), findsNothing);
    await tester.tap(find.text('Open archive'));
    await tester.pumpAndSettle();
    expect(find.text('Alert archive'), findsNothing);
    controller.state = DriverGuidanceState.initial();
    controller.setMotion(30);
    await tester.tap(find.text('Open archive'));
    await tester.pumpAndSettle();
    expect(find.text('Alert archive'), findsNothing);
    controller.setMotion(0);
    await tester.tap(find.text('Open archive'));
    await tester.pumpAndSettle();
    expect(find.text('Alert archive'), findsOneWidget);
    controller.setMotion(8);
    await tester.pumpAndSettle();
    expect(find.text('Alert archive'), findsNothing);
    await tester.pumpWidget(const SizedBox.shrink());
    controller.dispose();
  });
}
