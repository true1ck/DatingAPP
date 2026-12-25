import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mila/core/errors.dart';
import 'package:mila/core/platform/platform.dart';
import 'package:mila/data/providers.dart';

import '../../support/app.dart';
import '../../support/devices.dart';
import '../../support/json.dart';
import '../../support/surfaces.dart';

/// The date starts at 5:00 PM India time on 27 December.
final _duringDate = DateTime.utc(2026, 12, 27, 11, 40);

TestApp _app({DateTime? now, DateCard? card}) {
  final app = TestApp.member()..now = now ?? _duringDate;
  final date = card ?? DateCard.fromJson(dateCardJson());
  app.dates
    ..card = date
    ..list = DateList.fromJson({
      'upcoming': [dateCardJson()],
      'past': <Object>[],
    });
  return app;
}

Future<void> _open(WidgetTester tester, TestApp app, {Device? on}) async {
  await app.pump(tester, on: on);
  app.router.go('/dates/$dateId/today');
  await tester.pumpAndSettle();
}

/// Lets the outbox try again.
Future<void> _wait(WidgetTester tester, int seconds) async {
  await tester.pump(Duration(seconds: seconds));
  await tester.pumpAndSettle();
}

bool _enabled(WidgetTester tester, String label) => tester
    .widget<ButtonStyleButton>(
      find.ancestor(
        of: find.text(label),
        matching: find.byWidgetPredicate((w) => w is ButtonStyleButton),
      ),
    )
    .enabled;

void main() {
  testWidgets('shows where and when, and reminds this phone', (tester) async {
    final app = _app(now: DateTime.utc(2026, 12, 27, 6));
    await _open(tester, app);

    expect(find.text('5:00 PM at Corner Cafe.'), findsOneWidget);
    expect(find.textContaining('With Ravi'), findsOneWidget);
    expect(find.text('Check-in at 5:45 PM'), findsOneWidget);
    expect(find.textContaining('Opens at 5:00 PM.'), findsOneWidget);
    expect(
      find.textContaining('This phone reminds you around 5:45 PM.'),
      findsOneWidget,
    );
    expect(_enabled(tester, "I'm okay"), isFalse);
    expect(find.text('Get help now'), findsOneWidget);

    final reminder = app.reminders.scheduled.singleWhere(
      (r) => r.key == 'checkin:$dateId',
    );
    expect(reminder.at, DateTime.utc(2026, 12, 27, 12, 15));
    expect(reminder.route, '/dates/$dateId/today');
  });

  testWidgets('the reminder is set from the saved list with no network', (
    tester,
  ) async {
    final app = _app(now: DateTime.utc(2026, 12, 27, 6));
    // The single date cannot be fetched; the cached list still answers.
    await app.pump(tester);
    app.reminders.scheduled = [];
    app.router.go('/dates/$dateId/today');
    await tester.pumpAndSettle();

    expect(
      app.reminders.scheduled.map((r) => r.key),
      contains('checkin:$dateId'),
    );
  });

  testWidgets('an all good before the date starts is not yet taken', (
    tester,
  ) async {
    // 4:50 PM, ten minutes early.
    final app = _app(now: DateTime.utc(2026, 12, 27, 11, 20));
    await _open(tester, app);
    expect(_enabled(tester, "I'm okay"), isFalse);
    expect(_enabled(tester, "I've left"), isFalse);
  });

  testWidgets('help asked for by mistake can be taken back at any time', (
    tester,
  ) async {
    // Hours before the check-in window opens.
    final app = _app(now: DateTime.utc(2026, 12, 27, 6));
    await _open(tester, app);
    expect(_enabled(tester, "I'm okay"), isFalse);

    await tester.tap(find.text('Get help now'));
    await tester.pumpAndSettle();
    expect(_enabled(tester, "I'm okay"), isTrue);

    await tester.tap(find.text("I'm okay"));
    await tester.pumpAndSettle();
    expect(app.safety.calls.where((c) => c.startsWith('checkin')), [
      'checkin $dateId need_help',
      'checkin $dateId all_good',
    ]);
  });

  testWidgets('a button that does nothing yet does not look ready', (
    tester,
  ) async {
    final app = _app(now: DateTime.utc(2026, 12, 27, 6));
    await _open(tester, app);
    final button = tester.widget<ButtonStyleButton>(
      find.ancestor(
        of: find.text("I've left"),
        matching: find.byWidgetPredicate((w) => w is ButtonStyleButton),
      ),
    );
    expect(button.enabled, isFalse);
    // No outline to read as a live button: a flat fill, like the others.
    expect(button.style!.side!.resolve({}), BorderSide.none);
    expect(button.style!.backgroundColor!.resolve({})!.a, greaterThan(0));
  });

  testWidgets('help calls 112 at once and tells Mila', (tester) async {
    final app = _app();
    await _open(tester, app);

    await tester.tap(find.text('Get help now'));
    await tester.pumpAndSettle();

    expect(app.dialler.called, ['112']);
    expect(app.safety.calls, contains('checkin $dateId need_help'));
    expect(find.text('Call 112'), findsOneWidget);
    expect(find.textContaining('Mila has your alert.'), findsOneWidget);
    expect(app.haptics.felt, isNotEmpty);
    // Nothing says that somebody will call, or how soon.
    expect(find.textContaining('call you'), findsNothing);
    expect(find.textContaining('minute'), findsNothing);
    expect(find.textContaining('team'), findsNothing);
  });

  testWidgets('help with no network still calls, and sends when it can', (
    tester,
  ) async {
    final app = _app();
    await _open(tester, app);
    app.safety.failWith = const NetworkError();

    await tester.tap(find.text('Get help now'));
    await tester.pumpAndSettle();

    expect(app.dialler.called, ['112']);
    expect(
      find.textContaining("Mila doesn't have your alert yet."),
      findsOneWidget,
    );
    expect(await app.cache.get('checkin:$dateId'), ['need_help']);

    // "Okay" afterwards never takes the request for help out of the queue.
    await tester.tap(find.text("I'm okay"));
    await tester.pumpAndSettle();
    expect(await app.cache.get('checkin:$dateId'), ['need_help', 'all_good']);

    app.safety
      ..failWith = null
      ..calls.clear();
    await _wait(tester, 30);

    expect(app.safety.calls.where((c) => c.startsWith('checkin')).toList(), [
      'checkin $dateId need_help',
      'checkin $dateId all_good',
    ]);
    expect(await app.cache.get('checkin:$dateId'), isNull);
  });

  testWidgets('an answer waiting from before is sent when the screen opens', (
    tester,
  ) async {
    final app = _app();
    await app.cache.bindUser(userId);
    await app.cache.put('checkin:$dateId', ['need_help']);
    await _open(tester, app);

    expect(app.safety.calls, contains('checkin $dateId need_help'));
    expect(find.textContaining('Mila has your alert.'), findsOneWidget);
    expect(app.dialler.called, isEmpty);
  });

  testWidgets('help is there when the date cannot be read at all', (
    tester,
  ) async {
    final app = TestApp.member()..now = _duringDate;
    await app.pump(tester);
    app.dates.failWith = const NetworkError();
    app.router.go('/dates/$dateId/today');
    await tester.pumpAndSettle();
    await _wait(tester, 10);

    expect(find.textContaining('No connection'), findsOneWidget);
    await tester.tap(find.text('Get help now'));
    await tester.pumpAndSettle();
    expect(app.dialler.called, ['112']);
  });

  testWidgets('a refusal is shown, and 112 stays', (tester) async {
    final app = _app();
    await _open(tester, app);
    app.safety.failWith = const RuleError(
      'not_today',
      message:
          "Check-in opens an hour before your date. If you're in danger, "
          'call 112.',
    );
    await tester.tap(find.text('Get help now'));
    await tester.pumpAndSettle();

    expect(find.textContaining('call 112.'), findsWidgets);
    expect(find.text('Call 112'), findsOneWidget);
  });

  testWidgets('checking in shows the time it was taken', (tester) async {
    final app = _app();
    await _open(tester, app);

    await tester.tap(find.text("I'm okay"));
    await tester.pumpAndSettle();

    expect(app.safety.calls, contains('checkin $dateId all_good'));
    expect(find.text('You checked in at 5:50 PM'), findsOneWidget);
  });

  testWidgets('leaving offers to report or block', (tester) async {
    final app = _app();
    await _open(tester, app);

    await tester.tap(find.text("I've left"));
    await tester.pumpAndSettle();

    expect(app.safety.calls, contains('checkin $dateId left'));
    expect(find.text("Glad you're out."), findsOneWidget);
    await tester.ensureVisible(find.text('Report or block Ravi').first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Report or block Ravi').first);
    await tester.pumpAndSettle();
    expect(find.text('Report Ravi'), findsOneWidget);
  });

  testWidgets('sharing sends the link and can be stopped', (tester) async {
    final app = _app();
    await _open(tester, app);

    await tester.tap(find.text('Share'));
    await tester.pumpAndSettle();

    expect(app.sharer.shared.single, contains('https://site.test/s/token'));
    expect(find.text('Sharing is on'), findsOneWidget);
    // The day too: a link can outlast the night it was made.
    expect(
      find.textContaining(RegExp('works until .* on [A-Z][a-z]{2}, ')),
      findsOneWidget,
    );

    await tester.tap(find.text('Stop sharing'));
    await tester.pumpAndSettle();

    expect(app.safety.calls, contains('revokeShareLink $dateId'));
    expect(find.text('Share my date'), findsOneWidget);
  });

  testWidgets('a link that cannot be shared or copied is shown', (
    tester,
  ) async {
    final app = _app()..sharer.outcome = ShareOutcome.failed;
    await _open(tester, app);

    await tester.tap(find.text('Share'));
    await tester.pumpAndSettle();

    expect(find.textContaining('https://site.test/s/token'), findsOneWidget);
    expect(find.text('Send the link again'), findsOneWidget);
  });

  testWidgets('a link that cannot be made says why', (tester) async {
    final app = _app();
    await _open(tester, app);
    app.safety.failWith = const RuleError(
      'not_open',
      message: "Sharing isn't set up yet.",
    );
    await tester.tap(find.text('Share'));
    await tester.pumpAndSettle();

    expect(find.text("Sharing isn't set up yet."), findsOneWidget);
    expect(app.sharer.shared, isEmpty);
  });

  testWidgets('asks for notifications when they have not been asked', (
    tester,
  ) async {
    final app = _app(now: DateTime.utc(2026, 12, 27, 6))
      ..push.status = PushPermission.notAsked;
    await _open(tester, app);

    expect(find.textContaining('Turn on notifications'), findsOneWidget);
    app.push.status = PushPermission.granted;
    await tester.ensureVisible(find.text('Turn on'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Turn on'));
    await tester.pumpAndSettle();
    expect(find.textContaining('This phone reminds you'), findsOneWidget);
  });

  testWidgets('says a text comes where nothing else can remind', (
    tester,
  ) async {
    final app = _app(now: DateTime.utc(2026, 12, 27, 6))
      ..push.status = PushPermission.unavailable;
    await _open(tester, app);

    expect(
      find.textContaining("We'll text you around 5:45 PM to check in."),
      findsOneWidget,
    );
  });

  testWidgets('help the day before reaches Mila too', (tester) async {
    final app = _app(now: DateTime.utc(2026, 12, 26, 9));
    await _open(tester, app);
    expect(find.textContaining('and tells Mila'), findsOneWidget);
    await tester.tap(find.text('Get help now'));
    await tester.pumpAndSettle();
    expect(app.safety.calls, contains('checkin $dateId need_help'));
    expect(find.textContaining('Mila has your alert.'), findsOneWidget);
  });

  testWidgets('long after a cancelled date, help is a call and a report', (
    tester,
  ) async {
    final app = _app(
      now: DateTime.utc(2026, 12, 29),
      card: DateCard.fromJson(
        dateCardJson(step: 'cancelled', status: 'cancelled'),
      ),
    );
    await _open(tester, app);
    expect(find.textContaining('and tells Mila'), findsNothing);
    expect(find.textContaining('To tell us what happened'), findsOneWidget);
    await tester.tap(find.text('Get help now'));
    await tester.pumpAndSettle();
    expect(app.safety.calls, isNot(contains('checkin $dateId need_help')));
    expect(find.textContaining('Mila has not been told.'), findsOneWidget);
    expect(find.text('Report or block Ravi'), findsOneWidget);
  });

  testWidgets('a cancelled date keeps only help', (tester) async {
    final app = _app(
      card: DateCard.fromJson(
        dateCardJson(step: 'cancelled', status: 'cancelled'),
      ),
    );
    await _open(tester, app);

    expect(find.text('This date was cancelled.'), findsOneWidget);
    expect(find.text('Share my date'), findsNothing);
    expect(_enabled(tester, "I'm okay"), isFalse);
    expect(find.text('Get help now'), findsOneWidget);
  });

  group('fits every window', () {
    for (final device in [
      Devices.small,
      Devices.phone,
      Devices.foldFlat,
      Devices.landscape,
    ]) {
      for (final scale in [1.0, 2.0]) {
        testWidgets('$device at $scale', (tester) async {
          tester.platformDispatcher.textScaleFactorTestValue = scale;
          addTearDown(tester.platformDispatcher.clearAllTestValues);
          final semantics = tester.ensureSemantics();
          final app = _app();
          await _open(tester, app, on: device);
          expectNoBareText(tester);
          await expectLater(tester, meetsGuideline(labeledTapTargetGuideline));

          await tester.tap(find.text('Get help now'));
          await tester.pumpAndSettle();
          expectNoBareText(tester);
          expect(tester.takeException(), isNull);
          // The button that calls is in view without scrolling.
          expect(find.text('Call 112').hitTestable(), findsOneWidget);
          semantics.dispose();
        });
      }
    }
  });
}
