import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mila/core/errors.dart';
import 'package:mila/core/platform/platform.dart';
import 'package:mila/data/providers.dart';
import 'package:mila/domain/json.dart';
import 'package:mila/ui/mila_ui.dart';

import '../../support/app.dart';
import '../../support/devices.dart';
import '../../support/json.dart';
import '../../support/surfaces.dart';
import '../dates/cards.dart';

Json _week({
  List<Object>? intros,
  bool reveal = false,
  bool open = true,
  bool paused = false,
  bool suspended = false,
  bool? onHold,
  String? outcome = 'introduced',
  bool next = true,
}) => {
  'intros': intros ?? <Object>[],
  'next_drop_at': next ? '2026-12-31T14:30:00+00:00' : null,
  'matching_open': open,
  'paused': paused,
  'suspended': suspended,
  'on_hold': ?onHold,
  'last_drop': outcome == null
      ? null
      : {'at': '2026-12-17T14:30:00+00:00', 'outcome': outcome},
  'reveal': reveal
      ? {
          'run_id': 'run-1',
          'intro_ids': [introId],
        }
      : null,
};

/// Introductions are sent on the 24th, so the test's clock is set after it.
TestApp _app({Json? week}) {
  final app = TestApp.member()..now = DateTime.utc(2026, 12, 25, 9);
  app.intros.weekIntros = WeekIntros.fromJson(week ?? weekJson());
  return app;
}

WeekIntros _weekOf(Json json) => WeekIntros.fromJson(json);

void main() {
  testWidgets('the reveal comes first, once', (tester) async {
    final app = _app();
    await app.pump(tester);

    expect(find.text('Someone, chosen for you.'), findsOneWidget);
    expect(find.text('THURSDAY'), findsNothing);
    expect(find.textContaining('Answer by Sat, 8:00 PM'), findsOneWidget);

    await tester.tap(find.text('Meet Ravi'));
    await tester.pumpAndSettle();

    expect(app.intros.calls, contains('markDropSeen run-1'));
    expect(find.text('Someone, chosen for you.'), findsNothing);
    expect(find.textContaining('You both like long walks.'), findsOneWidget);
    expect(find.text("See Ravi's profile"), findsOneWidget);
  });

  testWidgets('a later send is revealed with its own time', (tester) async {
    final app = _app(
      week: {
        ...weekJson(),
        'reveal': {
          'run_id': 'run-2',
          'at': '2026-12-24T16:05:00+00:00',
          'intro_ids': [introId],
        },
      },
    );
    await app.pump(tester);

    expect(find.textContaining('9:35 PM'), findsOneWidget);
    expect(find.textContaining('8:00 PM · '), findsNothing);
    expect(find.textContaining('· 8:00 PM'), findsNothing);
  });

  testWidgets('a reveal the server has not heard of yet stays opened', (
    tester,
  ) async {
    final app = _app();
    await app.pump(tester);
    app.intros.failWith = const NetworkError();

    await tester.tap(find.text('Meet Ravi'));
    await tester.pumpAndSettle();

    expect(find.text('Meet Ravi'), findsNothing);
    expect(find.text("See Ravi's profile"), findsOneWidget);
  });

  testWidgets('the profile shows the person and who said yes to what', (
    tester,
  ) async {
    final app = _app(week: _week(intros: [introJson()]));
    await app.pump(tester);
    await tester.tap(find.text("See Ravi's profile"));
    await tester.pumpAndSettle();

    expect(app.location, '/intros/$introId');
    expect(
      find.textContaining('Ravi said yes to your answer about “A small joy”.'),
      findsOneWidget,
    );
    expect(find.text('Shows when Ravi says yes'), findsOneWidget);
    expect(find.text('Morning chai.'), findsOneWidget);
    expect(find.text('Yes to Ravi'), findsOneWidget);
  });

  testWidgets('a yes to an answer quotes it and ends in waiting', (
    tester,
  ) async {
    final app = _app(week: _week(intros: [introJson()]));
    await app.pump(tester);
    app.router.go('/intros/$introId');
    await tester.pumpAndSettle();

    await tester.ensureVisible(find.text('Yes to this'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Yes to this'));
    await tester.pumpAndSettle();
    expect(find.text('Say yes to Ravi'), findsOneWidget);
    expect(find.text('Add a note (optional)'), findsOneWidget);

    await tester.enterText(find.byType(EditableText), 'Chai on me.');
    app.intros.weekIntros = _weekOf(
      _week(intros: [introJson(status: 'waiting')]),
    );
    await tester.tap(find.text('Send yes'));
    await tester.pumpAndSettle();

    expect(app.intros.calls, contains('sayYes $introId prompt'));
    expect(find.text('Say yes to Ravi'), findsNothing);
    expect(
      find.text("You said yes. We'll tell you if it's mutual."),
      findsOneWidget,
    );
    expect(find.text('Yes to Ravi'), findsNothing);
    expect(app.haptics.felt, isEmpty);
  });

  testWidgets('a mutual yes is felt and goes to booking', (tester) async {
    final app = _app(week: _week(intros: [introJson()]));
    app.intros.reply = IntroAnswer.fromJson(const {
      'status': 'mutual',
      'date_id': dateId,
    });
    await app.pump(tester);
    app.router.go('/intros/$introId/yes');
    await tester.pumpAndSettle();

    await tester.tap(find.text('Send yes'));
    await tester.pumpAndSettle();

    expect(app.intros.calls, contains('sayYes $introId profile'));
    expect(app.haptics.felt, ['warning']);
    expect(app.location, '/dates/book/$introId');
  });

  testWidgets('a refused note is said and can be changed', (tester) async {
    final app = _app(week: _week(intros: [introJson()]));
    await app.pump(tester);
    app.router.go('/intros/$introId/yes');
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(EditableText), 'Call 98450 12345');
    app.intros.failWith = const RuleError(
      'contains_contact_details',
      message: 'Leave out phone numbers and handles.',
    );

    await tester.tap(find.text('Send yes'));
    await tester.pumpAndSettle();

    expect(find.text('Leave out phone numbers and handles.'), findsOneWidget);
    expect(find.text('Say yes to Ravi'), findsOneWidget);

    // It was about the old words.
    await tester.enterText(find.byType(EditableText), 'Chai on me.');
    await tester.pumpAndSettle();
    expect(find.text('Leave out phone numbers and handles.'), findsNothing);
  });

  testWidgets('a note is still there after the sheet was closed', (
    tester,
  ) async {
    final app = _app(week: _week(intros: [introJson()]));
    await app.pump(tester);
    app.router.go('/intros/$introId/yes');
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(EditableText), 'Chai on me.');

    // A tap beside the sheet.
    await tester.tapAt(const Offset(10, 10));
    await tester.pumpAndSettle();
    expect(find.text('Say yes to Ravi'), findsNothing);

    app.router.go('/intros/$introId/yes');
    await tester.pumpAndSettle();
    expect(find.text('Chai on me.'), findsOneWidget);
  });

  testWidgets('a note that is too long cannot be sent', (tester) async {
    final app = _app(week: _week(intros: [introJson()]));
    await app.pump(tester);
    app.router.go('/intros/$introId/yes');
    await tester.pumpAndSettle();

    await tester.enterText(find.byType(EditableText), 'a' * 141);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Send yes'), warnIfMissed: false);
    await tester.pumpAndSettle();

    expect(app.intros.calls, isNot(contains('sayYes $introId profile')));
  });

  testWidgets('a pass needs a reason, from the story', (tester) async {
    final app = _app(week: _week(intros: [introJson()]));
    await app.pump(tester);
    await tester.tap(find.text('Pass'));
    await tester.pumpAndSettle();
    expect(find.text('Pass on Ravi?'), findsOneWidget);
    expect(app.location, '/intros');

    final confirm = find.text('Pass').last;
    await tester.tap(confirm, warnIfMissed: false);
    await tester.pumpAndSettle();
    expect(app.intros.calls.where((c) => c.startsWith('pass')), isEmpty);

    await tester.tap(find.text('Too far'));
    await tester.pumpAndSettle();
    app.intros.weekIntros = _weekOf(
      _week(
        intros: [
          {
            ...introJson(status: 'closed'),
            'my_response': {
              'kind': 'pass',
              'pass_reason': 'distance',
              'responded_at': '2026-12-25T09:00:00+00:00',
            },
          },
        ],
      ),
    );
    await tester.tap(confirm);
    await tester.pumpAndSettle();

    expect(app.intros.calls, contains('pass $introId distance'));
    expect(find.text('Ravi · you passed'), findsOneWidget);
    expect(find.text('Too far'), findsOneWidget);
  });

  testWidgets('something felt off opens a report and passes nobody', (
    tester,
  ) async {
    final app = _app(week: _week(intros: [introJson()]));
    await app.pump(tester);
    app.router.go('/intros/$introId/pass');
    await tester.pumpAndSettle();

    await tester.tap(find.text('Something felt off'));
    await tester.pumpAndSettle();

    expect(app.router.state.uri.path, '/report');
    expect(app.router.state.uri.queryParameters['user'], otherId);
    expect(app.router.state.uri.queryParameters['type'], 'intro');
    expect(app.intros.calls.where((c) => c.startsWith('pass')), isEmpty);
  });

  testWidgets('someone who can no longer be seen is not shown', (tester) async {
    final app = _app(week: _week(intros: [introJson()]));
    await app.pump(tester);
    app.intros.failWith = const RuleError('not_visible');
    app.router.go('/intros/nothing-like-it');
    await tester.pumpAndSettle();

    expect(find.text("This introduction isn't here any more."), findsOneWidget);
    await tester.tap(find.text('Back to introductions'));
    await tester.pumpAndSettle();
    expect(app.location, '/intros');
  });

  testWidgets('a tapped push opens the introduction', (tester) async {
    final app = _app(week: _week(intros: [introJson()]));
    await app.pump(tester);
    app.push.taps.add(
      const PushMessage(kind: 'intro_reminder', route: '/intros/$introId'),
    );
    await tester.pumpAndSettle();

    expect(app.location, '/intros/$introId');
    expect(find.text('Yes to Ravi'), findsOneWidget);
  });

  testWidgets('a change on the server is shown without asking', (tester) async {
    final app = _app(
      week: _week(intros: [introJson(status: 'waiting')]),
    );
    app.dates.list = dateList(upcoming: [cardJson('choose_slot')]);
    await app.pump(tester);
    expect(find.text('Pick a time'), findsNothing);

    app.intros.weekIntros = _weekOf(
      _week(intros: [introJson(status: 'mutual')]),
    );
    app.intros.changed.add(null);
    await tester.pumpAndSettle();

    expect(find.text("It's mutual."), findsOneWidget);
    await tester.tap(find.text('Pick a time'));
    await tester.pumpAndSettle();
    expect(app.location, '/dates/book/$introId');
  });

  testWidgets('a mutual yes that arrives on the open profile is read once', (
    tester,
  ) async {
    final app = _app(
      week: _week(intros: [introJson(status: 'waiting')]),
    );
    await app.pump(tester);
    app.router.go('/intros/$introId');
    await tester.pumpAndSettle();

    app.dates.list = dateList(upcoming: [cardJson('choose_slot')]);
    app.intros.weekIntros = _weekOf(
      _week(intros: [introJson(status: 'mutual')]),
    );
    app.intros.changed.add(null);
    await tester.pumpAndSettle();

    expect(find.text('Pick a time'), findsOneWidget);
    // The live channel speaks as it opens: that must not reopen it for ever.
    expect(app.dates.calls.where((c) => c == 'dates').length, lessThan(4));
    app.dates.list = dateList(upcoming: [bookedJson()]);
    app.dates.changed.add(null);
    await tester.pumpAndSettle();
    expect(find.text('See your date'), findsOneWidget);
  });

  testWidgets('a booked date is shown, not offered for booking again', (
    tester,
  ) async {
    final app = _app(
      week: _week(intros: [introJson(status: 'mutual')]),
    );
    app.dates.list = dateList(upcoming: [bookedJson()]);
    await app.pump(tester);

    expect(find.text('Pick a time'), findsNothing);
    expect(find.text("It's mutual. Your date is booked."), findsOneWidget);
    await tester.tap(find.text('See your date'));
    await tester.pumpAndSettle();
    expect(app.location, '/dates/$dateId');
  });

  for (final (step, words, button, path) in [
    (
      'pay',
      "It's mutual. Pay the date pass to book your time.",
      'Finish booking',
      '/dates/book/$introId',
    ),
    (
      'confirm_slot',
      "It's mutual. A time is waiting for you to confirm.",
      'Confirm the time',
      '/dates/book/$introId',
    ),
    (
      'wait_for_other',
      "It's mutual. Waiting for them to confirm your time.",
      'See your date',
      '/dates/book/$introId',
    ),
  ]) {
    testWidgets('a mutual yes at $step says what comes next', (tester) async {
      final app = _app(
        week: _week(intros: [introJson(status: 'mutual')]),
      );
      app.dates.list = dateList(upcoming: [heldJson(step)]);
      await app.pump(tester);

      expect(find.text(words), findsOneWidget);
      expect(find.text('Pick a time'), findsNothing);
      await tester.tap(find.text(button));
      await tester.pumpAndSettle();
      expect(app.location, path);
    });
  }

  testWidgets('the day after, the card asks how it went', (tester) async {
    final app = _app(
      week: _week(intros: [introJson(status: 'mutual')]),
    );
    final date = cardJson('feedback_due', status: 'booked');
    app.dates
      ..list = dateList(upcoming: [date])
      ..card = card(date);
    await app.pump(tester);

    expect(find.text('How did your date go?'), findsOneWidget);
    expect(find.textContaining('Your date is booked'), findsNothing);
    await tester.tap(find.text('Tell us how it went'));
    await tester.pumpAndSettle();
    expect(app.location, '/dates/$dateId/feedback');
  });

  for (final (question, words) in [
    ('open', 'If you were there, tell us from Dates.'),
    ('checking', "We're checking what you told us about your date."),
    (null, 'after a date was marked as missed.'),
  ]) {
    testWidgets('after a missed date the pause is said, question $question', (
      tester,
    ) async {
      final app = _app(
        week: {
          ..._week(),
          'paused_until': '2027-01-07T09:00:00+00:00',
          'pause_question': question,
        },
      );
      await app.pump(tester);

      expect(find.text('New introductions are paused'), findsOneWidget);
      expect(find.textContaining('Until Thursday 7 January'), findsOneWidget);
      expect(find.textContaining(words), findsOneWidget);
      expect(find.text('Next introductions'), findsNothing);
    });
  }

  for (final (step, row) in [
    ('cancelled', 'Ravi · date cancelled'),
    ('completed', 'Ravi · date over'),
    ('no_show', 'Ravi · date over'),
  ]) {
    testWidgets('a date that is $step leaves the introductions', (
      tester,
    ) async {
      final app = _app(
        week: _week(intros: [introJson(status: 'mutual')]),
      );
      final date = cardJson(step, status: step);
      app.dates
        ..list = dateList(past: [date])
        ..card = card(date);
      await app.pump(tester);

      expect(find.text('Pick a time'), findsNothing);
      expect(find.text(row), findsOneWidget);

      // Where the old button led, and old notifications still do.
      app.router.go('/dates/book/$introId');
      await tester.pumpAndSettle();
      expect(find.textContaining('Update Mila'), findsNothing);
      expect(find.text('Coffee with Ravi'), findsWidgets);

      app.router.go('/intros/$introId');
      await tester.pumpAndSettle();
      expect(find.text('Pick a time'), findsNothing);
      await tester.tap(find.text('See your date'));
      await tester.pumpAndSettle();
      expect(app.location, '/dates/$dateId');
    });
  }

  for (final (name, see, yes) in [
    ('Siddharth Chandrashekhar', "See Siddharth's profile", 'Yes to Siddharth'),
    ('Lakshminarayanan', 'See their profile', 'Say yes'),
  ]) {
    testWidgets('a long name is never broken inside a word: $name', (
      tester,
    ) async {
      // On the narrowest phone.
      final intro = introJson();
      intro['other'] = {...personJson(), 'first_name': name};
      final app = _app(week: _week(intros: [intro]));
      app.intros.publicProfile = PublicProfile.fromJson({
        ...publicProfileJson(),
        'person': {...personJson(), 'first_name': name},
      });
      await app.pump(tester, on: Devices.small);

      /// The longest word of the headline fits the width it was given.
      void headlineFits() {
        final headlines = tester.renderObjectList<RenderParagraph>(
          find.byWidgetPredicate(
            (widget) =>
                widget is RichText &&
                // Not the collapsed bar's one line, which is cut short.
                widget.maxLines == null &&
                widget.text.toPlainText().startsWith(name),
          ),
        );
        expect(headlines, isNotEmpty);
        for (final headline in headlines) {
          expect(
            headline.getMinIntrinsicWidth(double.infinity),
            lessThanOrEqualTo(headline.size.width + 0.5),
            reason: '${headline.text.toPlainText()} at ${headline.size}',
          );
        }
      }

      headlineFits();
      expect(find.text(see), findsOneWidget);

      app.router.go('/intros/$introId');
      await tester.pumpAndSettle();
      headlineFits();
      expect(find.text(yes), findsOneWidget);
    });
  }

  testWidgets('a paused member with a booked date is told of the pause', (
    tester,
  ) async {
    final app = _app(
      week: _week(intros: [introJson(status: 'mutual')], paused: true),
    );
    app.dates.list = dateList(upcoming: [bookedJson()]);
    await app.pump(tester);

    expect(find.text("You're paused."), findsOneWidget);
    expect(find.text('Resume introductions'), findsOneWidget);
    expect(find.text('Still on'), findsOneWidget);
    expect(find.text("It's mutual. Your date is booked."), findsOneWidget);
  });

  testWidgets('one that ran out is named beside the date that is on', (
    tester,
  ) async {
    final app = _app(
      week: _week(
        intros: [
          introJson(status: 'mutual'),
          {...introJson(status: 'expired'), 'intro_id': 'lapsed-1'},
        ],
      ),
    );
    app.dates.list = dateList(upcoming: [bookedJson()]);
    await app.pump(tester);

    expect(find.text('Time ran out on Ravi.'), findsOneWidget);
  });

  testWidgets('a saved week says it could not be refreshed', (tester) async {
    final app = _app();
    app.intros.weekIntros = WeekIntros.fromJson(
      _week(intros: [introJson(status: 'expired')]),
      saved: true,
    );
    await app.pump(tester);

    expect(find.text('Next introductions'), findsOneWidget);
    expect(find.text("Couldn't refresh"), findsOneWidget);
  });

  testWidgets('between drops it gives the date and last week', (tester) async {
    final app = _app(
      week: _week(intros: [introJson(status: 'expired')]),
    );
    await app.pump(tester);

    expect(find.text('Next introductions'), findsOneWidget);
    expect(find.text('Thursday, 8 PM.'), findsOneWidget);
    expect(find.text("In 6 days. We'll send a notification."), findsOneWidget);
    expect(find.text('Ravi · time ran out'), findsOneWidget);
    // There is nothing left to open behind it.
    await tester.ensureVisible(find.text('Ravi · time ran out'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Ravi · time ran out'));
    await tester.pumpAndSettle();
    expect(app.location, '/intros');
    // Not "last week": this one may have lapsed minutes ago.
    expect(find.text('Recent introductions'), findsOneWidget);
    expect(find.text('Last week'), findsNothing);
    await tester.ensureVisible(find.text('Your profile'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Your profile'));
    await tester.pumpAndSettle();
    expect(app.location, '/you/edit');
  });

  testWidgets('before the first drop', (tester) async {
    final app = _app(week: _week(outcome: null));
    await app.pump(tester);
    expect(find.text('Your first introductions'), findsOneWidget);
    expect(find.text('Thursday, 8 PM.'), findsOneWidget);
  });

  testWidgets('introductions made by hand are not forgotten', (tester) async {
    final app = _app(week: {..._week(outcome: null), 'had_intros': true});
    await app.pump(tester);
    expect(find.text('Your first introductions'), findsNothing);
    expect(find.text('Next introductions'), findsOneWidget);
    expect(find.text('Thursday, 8 PM.'), findsOneWidget);
  });

  testWidgets('a week with nobody good enough says so', (tester) async {
    final app = _app(week: _week(outcome: 'no_strong_match'));
    await app.pump(tester);
    expect(find.text('No strong match this week.'), findsOneWidget);
    await tester.tap(find.text('Look at your musts'));
    await tester.pumpAndSettle();
    expect(app.location, '/you/preferences');
  });

  testWidgets('a city that is not open yet gets no date', (tester) async {
    final app = _app(week: _week(open: false, outcome: null, next: false));
    await app.pump(tester);
    expect(find.text("We're still gathering people in Pune."), findsOneWidget);
    expect(find.textContaining('Thursday'), findsNothing);
  });

  testWidgets('a paused member can resume', (tester) async {
    final app = _app(week: _week(paused: true));
    await app.pump(tester);
    expect(find.text("You're paused."), findsOneWidget);

    app.intros.weekIntros = _weekOf(_week());
    await tester.tap(find.text('Resume introductions'));
    await tester.pumpAndSettle();

    expect(app.account.calls, contains('setPause false'));
    expect(find.text("You're paused."), findsNothing);
  });

  testWidgets('a hold is said plainly, with a way to ask', (tester) async {
    final app = _app(week: _week(intros: [introJson()], suspended: true));
    await app.pump(tester);
    expect(find.text('Your introductions are on hold'), findsOneWidget);
    await tester.tap(find.text('Contact support'));
    await tester.pumpAndSettle();
    expect(app.location, '/you/help/contact');
  });

  testWidgets('a hold that is not a suspension is shown as a hold', (
    tester,
  ) async {
    final app = _app(week: _week(intros: [introJson()], onHold: true));
    await app.pump(tester);
    expect(find.text('Your introductions are on hold'), findsOneWidget);
    expect(find.text('Your account is suspended.'), findsNothing);
  });

  testWidgets('a suspension says what stops and how to appeal', (tester) async {
    final app = _app(
      week: _week(intros: [introJson()], suspended: true, onHold: true),
    );
    await app.pump(tester);
    expect(find.text('Your account is suspended.'), findsOneWidget);
    expect(
      find.textContaining('Introductions, chat and booking are off'),
      findsOneWidget,
    );
    expect(find.textContaining('you get all of it back'), findsOneWidget);
    expect(find.text('Your dates'), findsOneWidget);
    expect(find.text('Your messages to us'), findsOneWidget);
    await tester.tap(find.text('Write to us to appeal'));
    await tester.pumpAndSettle();
    expect(app.location, '/you/help/contact');
    // It opens on the appeal, and says when an answer is due.
    final appeal = tester.widget<RadioRow>(
      find.widgetWithText(RadioRow, 'Appeal a decision'),
    );
    expect(appeal.selected, isTrue);
    expect(find.text('We reply within 3 days.'), findsOneWidget);
  });

  testWidgets('a failure can be tried again', (tester) async {
    final app = _app();
    app.intros.failWith = const ServerError(retryable: false, code: 'oops');
    await app.pump(tester);
    expect(find.text('Try again'), findsOneWidget);

    app.intros.failWith = null;
    await tester.tap(find.text('Try again'));
    await tester.pumpAndSettle();
    expect(find.text('Meet Ravi'), findsOneWidget);
  });

  testWidgets('with no connection the last week stays up', (tester) async {
    final app = _app(week: _week(intros: [introJson()]));
    await app.pump(tester);
    app.intros.failWith = const NetworkError();
    app.intros.changed.add(null);
    await tester.pumpAndSettle();

    expect(find.text("See Ravi's profile"), findsOneWidget);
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
          await app.pump(tester, on: device);
          expect(find.text('Meet Ravi'), findsOneWidget);
          await expectLater(tester, meetsGuideline(androidTapTargetGuideline));

          await tester.tap(find.text('Meet Ravi'));
          await tester.pumpAndSettle();
          expectNoBareText(tester);
          await expectLater(tester, meetsGuideline(labeledTapTargetGuideline));

          app.router.go('/intros/$introId');
          await tester.pumpAndSettle();
          expectNoBareText(tester);
          expect(find.text('Yes to Ravi'), findsOneWidget);
          await expectLater(tester, meetsGuideline(labeledTapTargetGuideline));

          app.router.go('/intros/$introId/yes');
          await tester.pumpAndSettle();
          expectNoBareText(tester);
          expect(tester.takeException(), isNull);

          app.router.go('/intros/$introId/pass');
          await tester.pumpAndSettle();
          expectNoBareText(tester);
          expect(tester.takeException(), isNull);

          for (final week in [
            _week(intros: [introJson(status: 'expired')]),
            _week(outcome: 'no_strong_match'),
            _week(paused: true),
            _week(open: false, outcome: null, next: false),
          ]) {
            app.intros.weekIntros = _weekOf(week);
            app.router.go('/intros');
            app.intros.changed.add(null);
            await tester.pumpAndSettle();
            expectNoBareText(tester);
          }
          semantics.dispose();
        });
      }
    }
  });
}
