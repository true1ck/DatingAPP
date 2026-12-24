// What the browser's history is told, which is what its Back walks through.
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mila/core/platform/platform.dart';

import '../features/dates/cards.dart';
import '../support/app.dart';
import '../support/json.dart';

typedef _Report = ({String path, bool replace, Object? state});

List<_Report> _history(WidgetTester tester) {
  final reports = <_Report>[];
  Future<Object?> heard(MethodCall call) async {
    if (call.method == 'routeInformationUpdated') {
      final sent = call.arguments as Map<Object?, Object?>;
      reports.add((
        path: Uri.parse(sent['uri']! as String).path,
        replace: sent['replace']! as bool,
        state: sent['state'],
      ));
    }
    return null;
  }

  final messenger = tester.binding.defaultBinaryMessenger
    ..setMockMethodCallHandler(SystemChannels.navigation, heard);
  addTearDown(
    () => messenger.setMockMethodCallHandler(SystemChannels.navigation, null),
  );
  return reports;
}

/// The browser going back or forward to an entry it was given earlier.
Future<void> _goTo(WidgetTester tester, _Report entry) async {
  await tester.binding.defaultBinaryMessenger.handlePlatformMessage(
    SystemChannels.navigation.name,
    SystemChannels.navigation.codec.encodeMethodCall(
      MethodCall('pushRouteInformation', {
        'location': entry.path,
        'state': entry.state,
      }),
    ),
    (_) {},
  );
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('the start-up page leaves no entry behind it', (tester) async {
    final reports = _history(tester);
    final app = TestApp.member();
    await app.pump(tester);

    expect(app.location, '/intros');
    expect(reports.map((r) => r.path), contains('/loading'));
    expect([
      for (final r in reports)
        if (!r.replace) r.path,
    ], isEmpty);
  });

  testWidgets('going somewhere still adds an entry', (tester) async {
    final reports = _history(tester);
    final app = TestApp.member();
    await app.pump(tester);
    reports.clear();

    await tester.tap(find.text('Events'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('You'));
    await tester.pumpAndSettle();

    expect(reports.map((r) => (r.path, r.replace)), [
      ('/events', false),
      ('/you', false),
    ]);

    // Back to the one before, which is allowed: nothing is added or replaced.
    final events = reports.first;
    reports.clear();
    await _goTo(tester, events);
    expect(app.location, '/events');
    expect([
      for (final r in reports)
        if (!r.replace) r.path,
    ], isEmpty);
  });

  testWidgets('after paying, Back returns to neither the sheet nor booking', (
    tester,
  ) async {
    final reports = _history(tester);
    final app = TestApp.member();
    app.dates.card = card(heldJson('pay', payer: 'me'));
    await app.pump(tester);
    app.router.go('/dates');
    await tester.pumpAndSettle();
    reports.clear();

    app.router.go('/dates/book/$introId');
    await tester.pumpAndSettle();
    app.router.go('/dates/$dateId/pay');
    await tester.pumpAndSettle();
    app.router.pop();
    await tester.pumpAndSettle();

    // The sheet takes the booking screen's place, and the date takes the
    // sheet's: Back from the date goes to the Dates list.
    expect(reports.map((r) => (r.path, r.replace)), [
      ('/dates/book/$introId', false),
      ('/dates/$dateId/pay', true),
      ('/dates/$dateId', true),
    ]);
  });

  testWidgets('a closed sheet leaves the history, not a way back into it', (
    tester,
  ) async {
    final reports = _history(tester);
    var stepsBack = 0;
    final app = TestApp.member()
      ..extra.add(browserBackProvider.overrideWithValue(() => stepsBack++));
    await app.pump(tester);
    app.router.go('/intros/$introId');
    await tester.pumpAndSettle();
    reports.clear();

    app.router.go('/intros/$introId/yes');
    await tester.pumpAndSettle();
    expect(reports.map((r) => (r.path, r.replace)), [
      ('/intros/$introId/yes', false),
    ]);
    reports.clear();

    await tester.tap(find.text('Not yet'));
    await tester.pumpAndSettle();

    // The browser is asked to step back to the profile's own entry; nothing
    // is added that would have the sheet behind it.
    expect(stepsBack, 1);
    expect(reports, isEmpty);
    expect(app.location, '/intros/$introId');
  });

  testWidgets('Back to a page since closed to them does not add one', (
    tester,
  ) async {
    final reports = _history(tester);
    final app = TestApp();
    await app.pump(tester);
    final welcome = reports.lastWhere((r) => r.path == '/welcome');

    app.auth.emit(userId);
    await tester.pumpAndSettle();
    expect(app.location, '/intros');
    reports.clear();

    // The browser shows the welcome entry; the app sends them on. Adding the
    // page again would put it in front of where they came from, so that Back
    // brought them here again and again.
    await _goTo(tester, welcome);
    expect(app.location, '/intros');
    expect(reports.map((r) => (r.path, r.replace)), [('/intros', true)]);
  });
}
