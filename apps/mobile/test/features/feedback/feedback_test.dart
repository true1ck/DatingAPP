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

  group('said not to have come', () {
    DateCard said(Map<String, Object?> missed, {String step = 'no_show'}) =>
        DateCard.fromJson({
          ...dateCardJson(step: step, status: 'completed'),
          'missed': {'by': 'me', ...missed},
        });

    const asked = {
      'state': 'asked',
      'can_contest': true,
      // Tomorrow at 9:30 AM in India, by the test's clock.
      'answer_by': '2026-12-29T04:00:00+00:00',
    };

    testWidgets('they are asked whether they were there, and nothing else', (
      tester,
    ) async {
      final app = _app(card: said(asked, step: 'feedback_due'));
      app.safety.answered = said({
        'state': 'checking',
        'can_contest': false,
        'answered': true,
        'was_there': true,
      });
      await _open(tester, app);
      expect(
        find.text("Ravi told us you didn't make this date."),
        findsOneWidget,
      );
      expect(find.text('Were you there?'), findsOneWidget);
      expect(
        find.text(
          "If you couldn't make it, or we don't hear from you by Tue, 29 Dec, "
          '9:30 AM, new introductions pause for two weeks.',
        ),
        findsOneWidget,
      );
      expect(find.text('Did Ravi come?'), findsNothing);
      expect(find.text('Would you meet Ravi again?'), findsNothing);
      expect(_enabled(tester, 'Send'), isFalse);

      await _tap(tester, find.text('Yes, I was there'));
      // Said before it is sent.
      expect(
        find.text(
          'Someone on our team will check. Ravi is only told what we decide.',
        ),
        findsOneWidget,
      );
      await tester.enterText(find.byType(TextField), 'By the window.');
      await tester.pumpAndSettle();
      await _tap(tester, find.text('Send'));

      expect(
        app.safety.calls,
        contains('answerNoShow $dateId true By the window.'),
      );
      expect(find.text("We've got your side."), findsOneWidget);
      expect(
        find.text("We're checking what happened. Nothing changes while we do."),
        findsOneWidget,
      );
    });

    testWidgets('they can say they could not make it', (tester) async {
      final app = _app(card: said(asked, step: 'feedback_due'));
      app.safety.answered = said({
        'state': 'confirmed',
        'can_contest': false,
        'answered': true,
        'was_there': false,
        'paused_until': '2027-01-07T09:00:00+00:00',
      });
      await _open(tester, app);

      await _tap(tester, find.text("No, I couldn't make it"));
      expect(
        find.text(
          "Ravi will be told you didn't make it, and new introductions pause "
          'for two weeks.',
        ),
        findsOneWidget,
      );
      await _tap(tester, find.text('Send'));

      expect(app.safety.calls, contains('answerNoShow $dateId false '));
      expect(find.text('Thank you for saying so.'), findsOneWidget);
      expect(
        find.text('New introductions are paused until Thursday 7 January.'),
        findsOneWidget,
      );
    });

    testWidgets('a check-in is acknowledged', (tester) async {
      final app = _app(
        card: said({...asked, 'checked_in': true}, step: 'feedback_due'),
      );
      await _open(tester, app);
      expect(
        find.textContaining('Your check-in says you were'),
        findsOneWidget,
      );
      expect(find.textContaining('pause for two weeks'), findsNothing);
    });

    testWidgets('a pause already on is not denied', (tester) async {
      const marked = {
        'state': 'confirmed',
        'can_contest': true,
        'paused_until': '2027-01-07T09:00:00+00:00',
      };
      final app = _app(card: said(marked));
      app.safety.answered = said({
        'state': 'checking',
        'can_contest': false,
        'answered': true,
        'was_there': true,
        'paused_until': '2027-01-07T09:00:00+00:00',
      });
      await _open(tester, app);
      expect(
        find.textContaining(
          'New introductions are paused until Thursday 7 January. If you were',
        ),
        findsOneWidget,
      );
      await _tap(tester, find.text('Yes, I was there'));
      await _tap(tester, find.text('Send'));
      expect(
        find.text(
          "We're checking what happened. New introductions stay paused until "
          'Thursday 7 January unless we lift it.',
        ),
        findsOneWidget,
      );
      expect(find.textContaining('Nothing changes'), findsNothing);
    });

    testWidgets('with staff past the time to answer, nothing reads as marked', (
      tester,
    ) async {
      final app = _app(
        card: said({'state': 'checking', 'can_contest': false}),
      );
      await _open(tester, app);
      expect(
        find.text("We're checking what happened on this date."),
        findsOneWidget,
      );
      expect(find.textContaining('marked as missed'), findsNothing);
      expect(find.textContaining("We've got your side"), findsNothing);
      expect(find.text('Send'), findsNothing);
    });

    testWidgets('once answered it says how it stands', (tester) async {
      final app = _app(
        card: said({
          'state': 'checking',
          'can_contest': false,
          'answered': true,
        }),
      );
      await _open(tester, app);
      expect(find.text("We've got your side."), findsOneWidget);
      expect(find.text('Send'), findsNothing);
    });

    for (final scale in [1.0, 2.0]) {
      testWidgets('fits a small window at $scale', (tester) async {
        tester.platformDispatcher.textScaleFactorTestValue = scale;
        addTearDown(tester.platformDispatcher.clearAllTestValues);
        final app = _app(card: said(asked, step: 'feedback_due'));
        await _open(tester, app, on: Devices.small);
        await _tap(tester, find.text("No, I couldn't make it"));
        expectNoBareText(tester);
        expect(tester.takeException(), isNull);
      });
    }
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
