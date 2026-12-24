import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mila/app/links.dart';
import 'package:mila/core/errors.dart';
import 'package:mila/data/providers.dart';

import '../../support/app.dart';
import '../../support/devices.dart';
import '../../support/json.dart';
import '../../support/surfaces.dart';

/// The date started on the 27th; this is the morning after.
final _after = DateTime.utc(2026, 12, 28, 4);

TestApp _app({DateTime? now, DateCard? card}) {
  final app = TestApp.member()..now = now ?? _after;
  app.dates.card =
      card ??
      DateCard.fromJson(
        dateCardJson(step: 'feedback_due', status: 'completed'),
      );
  return app;
}

Future<void> _open(WidgetTester tester, TestApp app, {Device? on}) async {
  await app.pump(tester, on: on);
  app.router.go('/dates/$dateId/feedback');
  await tester.pumpAndSettle();
}

Future<void> _tap(WidgetTester tester, Finder finder) async {
  await tester.ensureVisible(finder);
  await tester.pumpAndSettle();
  await tester.tap(finder);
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

/// Every question answered. Questions share the words Yes and No, so each is
/// picked by its place on the screen.
Future<void> _answer(WidgetTester tester, {required bool safe}) async {
  await _tap(tester, find.text('Yes'));
  await _tap(tester, find.text("Yes, I'd like to"));
  await _tap(tester, find.text('Mostly'));
  await _tap(tester, find.text(safe ? 'Yes' : 'No').last);
}

void main() {
  testWidgets('all questions are needed before sending', (tester) async {
    final app = _app();
    await _open(tester, app);

    expect(find.text('Did Ravi come?'), findsOneWidget);
    expect(_enabled(tester, 'Send'), isFalse);
    await _tap(tester, find.text('Yes'));
    expect(find.text('Would you meet Ravi again?'), findsOneWidget);
    expect(_enabled(tester, 'Send'), isFalse);
  });

  testWidgets('sends the answers and thanks', (tester) async {
    final app = _app();
    await _open(tester, app);

    await _answer(tester, safe: true);
    await _tap(tester, find.text('Send'));

    expect(app.safety.calls, contains('submitFeedback $dateId'));
    expect(find.text('Thank you.'), findsOneWidget);
    expect(
      find.text('If Ravi says yes too, your chat stays open longer.'),
      findsOneWidget,
    );
    expect(app.safety.calls, isNot(contains('block $otherId')));
  });

  testWidgets('feeling unsafe shows 112 first, then blocks and reports', (
    tester,
  ) async {
    final app = _app();
    await _open(tester, app);
    await _answer(tester, safe: false);

    expect(find.text("If you're in danger now, call 112."), findsOneWidget);
    expect(
      find.textContaining('Ravi is blocked and Mila gets'),
      findsOneWidget,
    );
    await _tap(tester, find.text('Call 112'));
    expect(app.dialler.called, ['112']);

    await _tap(tester, find.text('Send'));
    expect(app.safety.calls, contains('submitFeedback $dateId'));
    expect(app.safety.calls, contains('block $otherId'));
    expect(
      find.text('Ravi is blocked and your safety report is with Mila.'),
      findsOneWidget,
    );
    expect(find.text('Call 112'), findsOneWidget);

    app.safety.added = true;
    await _tap(tester, find.text('Add what happened'));
    // It goes into the report just made, so nothing is offered to block again.
    expect(find.text('Report Ravi'), findsNothing);
    expect(find.text('Block without reporting'), findsNothing);
    expect(find.text('Also block Ravi'), findsNothing);
    await _tap(tester, find.text('Add to report'));
    expect(app.safety.calls, contains('report $otherId safety true'));
    expect(find.text('Added to your report.'), findsOneWidget);
    expect(find.text('Your reference is R-0001.'), findsOneWidget);
  });

  testWidgets('a no-show asks nothing more, and says who will hear it', (
    tester,
  ) async {
    final app = _app();
    await _open(tester, app);

    await _tap(tester, find.text('No'));
    expect(find.text('Would you meet Ravi again?'), findsNothing);
    // Before anything is sent: they are told, so no promise of privacy.
    expect(
      find.textContaining(
        "Ravi will be told you said they didn't come, and asked",
      ),
      findsOneWidget,
    );
    expect(find.textContaining('Your answers are private'), findsNothing);
    expect(find.text('Ravi never sees this.'), findsOneWidget);
    await _tap(tester, find.text('Send'));

    expect(
      find.text(
        'Ravi has been told and can give their side. Your date page shows '
        'how it stands.',
      ),
      findsOneWidget,
    );
  });

  testWidgets('answers are called private only when they are', (tester) async {
    final app = _app();
    await _open(tester, app);

    await _answer(tester, safe: true);
    expect(find.textContaining('Your answers are private'), findsOneWidget);
    // Answering that they felt unsafe blocks the other person.
    await _tap(tester, find.text('No').last);
    expect(find.textContaining('Your answers are private'), findsNothing);
  });

  testWidgets('one said not to have come is asked, then told it was taken', (
    tester,
  ) async {
    final app = _app(
      card: DateCard.fromJson({
        ...dateCardJson(step: 'feedback_due', status: 'completed'),
        'missed': {'by': 'me', 'state': 'asked', 'can_contest': true},
      }),
    );
    await _open(tester, app);
    expect(
      find.text(
        "Ravi told us you didn't make this date. If you were there, say so.",
      ),
      findsOneWidget,
    );

    await _answer(tester, safe: true);
    await _tap(tester, find.text('Send'));

    expect(find.text("We've got your side."), findsOneWidget);
    expect(find.textContaining('Thank you'), findsNothing);
  });

  testWidgets('a refusal keeps the answers', (tester) async {
    final app = _app();
    await _open(tester, app);
    await _answer(tester, safe: true);
    app.safety.failWith = const NetworkError();
    await _tap(tester, find.text('Send'));

    expect(find.textContaining('No connection').hitTestable(), findsOneWidget);
    expect(_enabled(tester, 'Send'), isTrue);
  });

  testWidgets('already answered', (tester) async {
    final app = _app(
      card: DateCard.fromJson(
        dateCardJson(
          step: 'completed',
          status: 'completed',
          feedbackGiven: true,
        ),
      ),
    );
    await _open(tester, app);

    expect(find.text("You've told us about this date."), findsOneWidget);
    expect(find.text('Report or block Ravi'), findsOneWidget);
  });

  testWidgets('not before the date has run a while', (tester) async {
    final app = _app(now: DateTime.utc(2026, 12, 27, 12));
    await _open(tester, app);

    expect(find.text('Tell us after your date.'), findsOneWidget);
    expect(find.text('Send'), findsNothing);
  });

  testWidgets('closed after two weeks, and reporting is still there', (
    tester,
  ) async {
    final app = _app(now: DateTime.utc(2027, 1, 11, 12));
    await _open(tester, app);

    expect(find.text('Feedback has closed.'), findsOneWidget);
    expect(find.text('Report or block Ravi'), findsOneWidget);
    await _tap(tester, find.text('Done'));
    expect(app.location, Paths.date(dateId));
  });

  testWidgets('a failed load can be tried again', (tester) async {
    final app = _app();
    await app.pump(tester);
    app.dates.failWith = const ServerError(retryable: false);
    app.router.go('/dates/$dateId/feedback');
    await tester.pumpAndSettle();
    expect(find.text('Try again'), findsOneWidget);

    app.dates.failWith = null;
    await _tap(tester, find.text('Try again'));
    expect(find.text('Did Ravi come?'), findsOneWidget);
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
          await _answer(tester, safe: false);
          expectNoBareText(tester);
          await expectLater(tester, meetsGuideline(labeledTapTargetGuideline));
          await _tap(tester, find.text('Send'));
          expect(find.text('Call 112'), findsOneWidget);
          expect(tester.takeException(), isNull);
          semantics.dispose();
        });
      }
    }
  });
}
