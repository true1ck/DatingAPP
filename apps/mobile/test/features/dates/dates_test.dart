import 'package:flutter_test/flutter_test.dart';
import 'package:mila/core/errors.dart';
import 'package:mila/domain/config.dart';
import 'package:mila/domain/date.dart';
import 'package:mila/domain/json.dart';
import 'package:mila/domain/payment.dart';

import '../../support/app.dart';
import '../../support/devices.dart';
import '../../support/json.dart';
import 'cards.dart';

/// Everything on screen that names money.
Finder get money =>
    find.textContaining(RegExp('₹|date pass|refund|pay', caseSensitive: false));

TestApp app({Json? date, bool datePass = false}) {
  final app = TestApp.member();
  if (date != null) app.dates.card = card(date);
  if (datePass) {
    app.config.config = PublicConfig.fromJson(configJson(datePass: true));
  }
  return app;
}

Future<void> open(WidgetTester tester, TestApp app, String path) async {
  app.router.go(path);
  await tester.pumpAndSettle();
}

Future<void> tap(WidgetTester tester, String text) async {
  final finder = find.text(text).last;
  await tester.ensureVisible(finder);
  await tester.pumpAndSettle();
  await tester.tap(finder);
  await tester.pumpAndSettle();
}

void main() {
  group('the dates list', () {
    testWidgets('says what to expect when there is nothing', (tester) async {
      final t = app();
      await t.pump(tester);
      await open(tester, t, '/dates');
      expect(find.text('No dates yet'), findsOneWidget);
      expect(
        find.text("When you both say yes, you'll pick a café here."),
        findsOneWidget,
      );
    });

    testWidgets('leads with the next date and lists the rest', (tester) async {
      final t = app();
      t.dates.list = dateList(
        upcoming: [
          heldJson('confirm_slot'),
          {...bookedJson(), 'unread': 2, 'date_id': 'booked-1'},
        ],
        past: [
          {
            ...cardJson('completed', status: 'completed'),
            'date_id': 'old-1',
            'slot': slotJson(startsAt: '2026-12-13T11:30:00+00:00'),
          },
        ],
      );
      await t.pump(tester);
      await open(tester, t, '/dates');
      expect(find.text('Ravi picked a time. Confirm it.'), findsOneWidget);
      expect(find.text('Coffee with Ravi'), findsWidgets);
      expect(find.text('Sun, 27 Dec, 5:00 PM'), findsWidgets);
      expect(find.text('2 new messages'), findsOneWidget);
      expect(find.text('Message (2 new)'), findsOneWidget);
      expect(find.text('Directions'), findsOneWidget);
      expect(find.text('You met on 13 December'), findsOneWidget);
    });

    testWidgets('offers another try after a failure', (tester) async {
      final t = app();
      t.dates.failWith = const RuleError('boom', message: 'Not just now.');
      await t.pump(tester);
      await open(tester, t, '/dates');
      expect(find.text('Not just now.'), findsOneWidget);
      t.dates.failWith = null;
      await tap(tester, 'Try again');
      expect(find.text('No dates yet'), findsOneWidget);
    });

    testWidgets('says when it is offline', (tester) async {
      final t = app();
      await t.pump(tester);
      await open(tester, t, '/dates');
      t.network.add(false);
      await tester.pumpAndSettle();
      expect(find.textContaining('offline'), findsOneWidget);
    });

    testWidgets('reads again when the server says a date changed', (
      tester,
    ) async {
      final t = app();
      await t.pump(tester);
      await open(tester, t, '/dates');
      t.dates.list = dateList(upcoming: [heldJson('confirm_slot')]);
      t.dates.changed.add(null);
      await tester.pumpAndSettle();
      expect(find.text('Ravi picked a time. Confirm it.'), findsOneWidget);
    });
  });

  group('choosing a time', () {
    final choosing = cardJson('choose_slot');

    for (final (left, words, offered) in [
      (1, 'You can ask for other times once more.', true),
      (
        0,
        "You've asked for other times twice. Pick one of these, or cancel.",
        false,
      ),
    ]) {
      testWidgets('with $left changes left says so', (tester) async {
        final t = app(date: choosing);
        t.dates.dateOptions = DateOptions.fromJson({
          'date': choosing,
          'options': [slotJson()],
          'new_times_left': left,
        });
        await t.pump(tester);
        await open(tester, t, '/dates/$dateId');
        expect(find.text(words), findsOneWidget);
        expect(
          find.text('Neither time works'),
          offered ? findsOneWidget : findsNothing,
        );
      });
    }

    testWidgets('offers the times with travel and holds the chosen one', (
      tester,
    ) async {
      final t = app(date: choosing);
      t.dates.dateOptions = options(choosing);
      await t.pump(tester);
      await open(tester, t, '/dates/$dateId');
      expect(find.text("It's mutual."), findsOneWidget);
      expect(find.text('Sun, 27 Dec, 5:00 PM'), findsOneWidget);
      expect(find.textContaining('20 min for you'), findsOneWidget);
      expect(find.textContaining('35 min for you'), findsOneWidget);
      expect(
        find.text('Leaf and Bean: Two coffees and a shared plate'),
        findsOneWidget,
      );
      expect(money, findsNothing);
      await tap(tester, 'Mon, 28 Dec, 6:30 PM');
      t.dates.card = card(heldJson('wait_for_other'));
      await tap(tester, 'Choose this time');
      expect(t.dates.calls, contains('book $dateId slot-2'));
      expect(t.haptics.felt, contains('success'));
      expect(find.text("We've asked Ravi to confirm"), findsOneWidget);
      expect(money, findsNothing);
    });

    testWidgets('says when there is no time to offer', (tester) async {
      final t = app(date: choosing);
      t.dates.dateOptions = options(choosing, []);
      await t.pump(tester);
      await open(tester, t, '/dates/$dateId');
      expect(
        find.textContaining('no café time for the two of you'),
        findsOneWidget,
      );
    });

    testWidgets('ends with "booked" when opened from the mutual yes', (
      tester,
    ) async {
      final t = app(date: bookedJson());
      t.dates.list = dateList(upcoming: [bookedJson()]);
      await t.pump(tester);
      await open(tester, t, '/dates/book/$introId');
      expect(find.text("You're booked."), findsOneWidget);
      expect(find.text('You can message Ravi now.'), findsOneWidget);
      await tap(tester, 'Open chat');
      expect(t.location, '/dates/$dateId/chat');
    });

    testWidgets('says when the other person changed the times', (tester) async {
      final t = app(date: choosing);
      t.dates.dateOptions = DateOptions.fromJson({
        'date': choosing,
        'options': [slotJson()],
        'new_times_left': 2,
        'changed_by_other': true,
      });
      await t.pump(tester);
      await open(tester, t, '/dates/$dateId');
      expect(
        find.text('Ravi asked for other times. These are the new ones.'),
        findsOneWidget,
      );
    });

    testWidgets('asks for other times', (tester) async {
      final t = app(date: choosing);
      t.dates.dateOptions = options(choosing);
      await t.pump(tester);
      await open(tester, t, '/dates/$dateId');
      await tap(tester, 'Neither time works');
      expect(t.dates.calls, contains('requestNewTimes $dateId'));
      expect(find.text('Here are other times.'), findsOneWidget);
    });

    testWidgets('says who pays before the first pick, when passes are on', (
      tester,
    ) async {
      final json = {...choosing, 'payer': 'first_to_pick'};
      final t = app(date: json, datePass: true);
      t.dates.dateOptions = options(json);
      await t.pump(tester);
      await open(tester, t, '/dates/$dateId');
      expect(
        find.text(
          'If you pick first, you pay the ₹399 date pass once Ravi confirms.',
        ),
        findsOneWidget,
      );
    });

    testWidgets('is found by the introduction that made it', (tester) async {
      final t = app(date: choosing);
      t.dates
        ..list = dateList(upcoming: [choosing])
        ..dateOptions = options(choosing);
      await t.pump(tester);
      await open(tester, t, '/dates/book/$introId');
      expect(find.text("It's mutual."), findsOneWidget);
      expect(find.text('Choose this time'), findsOneWidget);
    });

    testWidgets('says so when the introduction has no date', (tester) async {
      final t = app();
      await t.pump(tester);
      await open(tester, t, '/dates/book/other-intro');
      expect(find.text("We couldn't find this date."), findsOneWidget);
    });

    testWidgets('cannot hold anything offline', (tester) async {
      final t = app(date: choosing);
      t.dates.dateOptions = options(choosing);
      await t.pump(tester);
      await open(tester, t, '/dates/$dateId');
      t.network.add(false);
      await tester.pumpAndSettle();
      await tap(tester, 'Choose this time');
      expect(t.dates.calls.where((c) => c.startsWith('book')), isEmpty);
      expect(find.text('You need a connection to do this.'), findsOneWidget);
    });

    testWidgets('shows why a time could not be held', (tester) async {
      final t = app(date: choosing);
      t.dates.dateOptions = options(choosing);
      await t.pump(tester);
      await open(tester, t, '/dates/$dateId');
      t.dates.failWith = const RuleError(
        'slot_taken',
        message: 'That table has just gone.',
      );
      await tap(tester, 'Choose this time');
      expect(find.text('That table has just gone.'), findsOneWidget);
    });
  });

  group('the other steps', () {
    testWidgets('the one who picked can change their mind', (tester) async {
      final t = app(date: heldJson('wait_for_other'));
      await t.pump(tester);
      await open(tester, t, '/dates/$dateId');
      expect(
        find.text('Your time is held until today, 8:00 PM.'),
        findsOneWidget,
      );
      await tap(tester, 'Choose a different time');
      expect(t.dates.calls, contains('releaseSlot $dateId'));
    });

    testWidgets('the other one confirms', (tester) async {
      final t = app(date: heldJson('confirm_slot'));
      await t.pump(tester);
      await open(tester, t, '/dates/$dateId');
      expect(find.text('Ravi picked a time'), findsOneWidget);
      expect(money, findsNothing);
      t.dates.card = card(bookedJson());
      await tap(tester, 'Confirm this time');
      expect(t.dates.calls, contains('book $dateId slot-1'));
      // Booked: the screen is now the date itself.
      expect(find.text('Coffee with Ravi'), findsWidgets);
      expect(money, findsNothing);
    });

    testWidgets('the other one can turn it down', (tester) async {
      final t = app(date: heldJson('confirm_slot'));
      await t.pump(tester);
      await open(tester, t, '/dates/$dateId');
      await tap(tester, "That time doesn't work");
      expect(t.dates.calls, contains('releaseSlot $dateId'));
    });

    testWidgets('letting an agreed time go is asked first, then said', (
      tester,
    ) async {
      final t = app(
        date: heldJson('pay', payer: 'me', status: 'pending_payment'),
        datePass: true,
      );
      t.dates.dateOptions = options(cardJson('choose_slot'));
      await t.pump(tester);
      await open(tester, t, '/dates/$dateId');

      await tap(tester, 'Let this time go');
      expect(find.textContaining('Release Sun, 27 Dec'), findsOneWidget);
      expect(find.textContaining('Ravi agreed to this time'), findsOneWidget);
      await tap(tester, 'Keep this time');
      expect(t.dates.calls, isNot(contains('releaseSlot $dateId')));

      await tap(tester, 'Let this time go');
      t.dates.card = card(cardJson('choose_slot'));
      await tap(tester, 'Let this time go');
      expect(t.dates.calls, contains('releaseSlot $dateId'));
      expect(
        find.text('That time was released. Ravi has been told.'),
        findsOneWidget,
      );
    });

    testWidgets('waiting for a payment has nothing to press', (tester) async {
      final t = app(
        date: heldJson('wait_for_payment', status: 'pending_payment'),
        datePass: true,
      );
      await t.pump(tester);
      await open(tester, t, '/dates/$dateId');
      expect(find.text('Ravi is paying'), findsOneWidget);
      expect(find.textContaining('₹'), findsNothing);
    });

    testWidgets('no times yet', (tester) async {
      final t = app(date: cardJson('no_slots_yet'));
      await t.pump(tester);
      await open(tester, t, '/dates/$dateId');
      expect(find.text("We're arranging times"), findsOneWidget);
    });

    testWidgets('a lapsed date is kind about it', (tester) async {
      final t = app(
        date: cardJson(
          'cancelled',
          status: 'cancelled',
          more: {
            'cancelled_by': 'lapsed',
            'cancel_policy': {
              'can_cancel': false,
              'refund_if_i_cancel_now': 'not_applicable',
              'free_until': null,
            },
          },
        ),
      );
      await t.pump(tester);
      await open(tester, t, '/dates/$dateId');
      expect(find.text("This one wasn't booked in time"), findsOneWidget);
      await tap(tester, 'Back to dates');
      expect(t.location, '/dates');
    });

    testWidgets('a date that cannot be read offers a way back', (tester) async {
      final t = app();
      t.dates.failWith = const RuleError('not_found', message: 'No such date.');
      await t.pump(tester);
      await open(tester, t, '/dates/$dateId');
      expect(find.text("We couldn't find this date."), findsOneWidget);
      await tap(tester, 'See your dates');
      expect(t.location, '/dates');
    });
  });

  group('a booked date', () {
    // What the other one did is not said; reporting them is still possible.
    testWidgets('with someone no longer shown, offers to report them', (
      tester,
    ) async {
      final blank = bookedJson()
        ..['other'] = {
          'id': otherId,
          'first_name': 'A member',
          'age': 29,
          'area': null,
          'verified': false,
          'private_photos': false,
          'photo': null,
        };
      final t = app(date: blank);
      await t.pump(tester);
      await open(tester, t, '/dates/$dateId');
      await tap(tester, 'Report or block this person');
      expect(t.router.state.uri.queryParameters['user'], otherId);
      expect(t.router.state.uri.queryParameters['type'], 'date');
    });

    testWidgets('says where and when, and helps one get there', (tester) async {
      final t = app(date: bookedJson());
      await t.pump(tester);
      await open(tester, t, '/dates/$dateId');
      expect(find.text('Sun, 27 Dec, 5:00 PM'), findsOneWidget);
      expect(find.text('Corner Cafe'), findsWidgets);
      expect(find.text('1 Lane Road, Kothrud'), findsOneWidget);
      expect(money, findsNothing);
      await tap(tester, 'Directions');
      expect(t.maps.opened, hasLength(1));
      await tap(tester, 'Add to calendar');
      expect(t.sharer.shared, ['mila-date.ics']);
    });

    testWidgets('keeps the receipt of a paid pass', (tester) async {
      final t = app(date: bookedJson(paid: true), datePass: true);
      await t.pump(tester);
      await open(tester, t, '/dates/$dateId');
      expect(find.text('Date pass, ₹399'), findsOneWidget);
      expect(find.text('Receipt M-1'), findsOneWidget);
      expect(
        find.textContaining('Cancel free until Sun, 27 Dec, 11:00 AM'),
        findsOneWidget,
      );
      t.payments.written = Receipt.fromJson(const {
        'payment_id': 'payment-1',
        'receipt_number': 'M-1',
        'tax_invoice': false,
        'paid_at': '2026-12-20T10:00:00+00:00',
        'amount_paise': 39900,
        'purpose': 'date_pass',
        'seller': {'name': '', 'address': '', 'gstin': ''},
      });
      await tap(tester, 'Receipt M-1');
      expect(t.payments.calls, contains('receipt payment-1'));
      expect(find.text('Share or save'), findsOneWidget);
      // Nothing to say about a seller who isn't set up.
      expect(find.text('Sold by'), findsNothing);
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(find.text('Date pass, ₹399'), findsOneWidget);
    });

    testWidgets('shows what cancelling does before it does it', (tester) async {
      final t = app(date: bookedJson(paid: true), datePass: true);
      await t.pump(tester);
      await open(tester, t, '/dates/$dateId');
      await tap(tester, 'Cancel this date');
      expect(t.location, '/dates/$dateId/cancel');
      expect(
        find.text(
          "You'll get your ₹399 back. Refunds take 5 to 7 working days.",
        ),
        findsOneWidget,
      );
      expect(t.dates.calls.where((c) => c.startsWith('cancel')), isEmpty);
      t.dates.card = card({
        ...bookedJson(),
        'status': 'cancelled',
        'step': 'cancelled',
        'cancelled_by': 'me',
        'cancel_policy': {
          'can_cancel': false,
          'refund_if_i_cancel_now': 'not_applicable',
          'free_until': null,
        },
      });
      await tap(tester, 'Cancel date');
      expect(t.dates.calls, contains('cancel $dateId full'));
      expect(t.location, '/dates/$dateId');
      expect(find.text('You cancelled this date.'), findsOneWidget);
    });

    testWidgets('says plainly when a late cancel keeps the money', (
      tester,
    ) async {
      final t = app(
        date: {
          ...bookedJson(paid: true),
          'cancel_policy': {
            'can_cancel': true,
            'refund_if_i_cancel_now': 'none',
            'free_until': '2026-12-23T05:30:00+00:00',
          },
        },
        datePass: true,
      );
      await t.pump(tester);
      await open(tester, t, '/dates/$dateId/cancel');
      expect(
        find.text(
          "It's too close to the date for a refund, so the ₹399 isn't "
          'refunded.',
        ),
        findsOneWidget,
      );
    });

    testWidgets('with no payment, cancelling says nothing about money', (
      tester,
    ) async {
      final t = app(date: bookedJson());
      await t.pump(tester);
      await open(tester, t, '/dates/$dateId/cancel');
      expect(find.textContaining('This ends your match'), findsOneWidget);
      expect(money, findsNothing);
      await tap(tester, 'Keep it');
      expect(t.location, '/dates/$dateId');
    });

    testWidgets('asks about it afterwards', (tester) async {
      final t = app(
        date: {
          ...bookedJson(),
          'step': 'feedback_due',
          'cancel_policy': {
            'can_cancel': false,
            'refund_if_i_cancel_now': 'not_applicable',
            'free_until': null,
          },
        },
      );
      await t.pump(tester);
      await open(tester, t, '/dates/$dateId');
      expect(find.text('How did it go with Ravi?'), findsOneWidget);
      expect(find.text('Cancel this date'), findsNothing);
    });
  });

  group('a date that did not go to plan', () {
    const noCancel = {
      'can_cancel': false,
      'refund_if_i_cancel_now': 'not_applicable',
      'free_until': null,
    };
    const blank = {
      'id': otherId,
      'first_name': 'A member',
      'age': 29,
      'area': null,
      'verified': false,
      'private_photos': false,
      'photo': null,
    };

    Json past(Map<String, Object?> more) => {
      ...bookedJson(),
      'slot': slotJson(startsAt: '2026-12-13T11:30:00+00:00'),
      'cancel_policy': noCancel,
      ...more,
    };

    testWidgets('says which time the café took back', (tester) async {
      final date = cardJson(
        'choose_slot',
        more: {
          'withdrawn': {
            'starts_at': '2026-12-27T11:30:00+00:00',
            'venue': 'Corner Cafe',
          },
          'payment': {
            'payment_id': 'payment-1',
            'amount_paise': 39900,
            'currency': 'INR',
            'status': 'captured',
            'receipt_number': 'M-1',
            'refund': {'amount_paise': 39900, 'status': 'pending'},
          },
        },
      );
      final t = app(date: date, datePass: true);
      t.dates.list = dateList(upcoming: [date]);
      await t.pump(tester);
      await open(tester, t, '/dates');
      expect(
        find.text('Sun, 27 Dec, 5:00 PM is off. Pick a new time.'),
        findsOneWidget,
      );
      await open(tester, t, '/dates/$dateId');
      expect(find.text('Pick a new time'), findsOneWidget);
      expect(
        find.text("Corner Cafe can't host Sun, 27 Dec, 5:00 PM."),
        findsOneWidget,
      );
      expect(find.textContaining('A refund of ₹399'), findsOneWidget);
      expect(find.text("It's mutual."), findsNothing);
    });

    for (final (how, words, row) in [
      (
        'declined',
        "Ravi can't make Sun, 27 Dec, 5:00 PM.",
        "Ravi can't make Sun, 27 Dec, 5:00 PM. Pick another.",
      ),
      (
        'took_back',
        'Ravi took back Sun, 27 Dec, 5:00 PM.',
        'Ravi took back Sun, 27 Dec, 5:00 PM. Pick another.',
      ),
    ]) {
      testWidgets('says which time was $how', (tester) async {
        final date = cardJson(
          'choose_slot',
          more: {
            'released': {
              'starts_at': '2026-12-27T11:30:00+00:00',
              'venue': 'Corner Cafe',
              'how': how,
            },
          },
        );
        final t = app(date: date);
        t.dates.list = dateList(upcoming: [date]);
        await t.pump(tester);
        await open(tester, t, '/dates');
        expect(find.text(row), findsOneWidget);
        await open(tester, t, '/dates/$dateId');
        expect(find.text('Pick a new time'), findsOneWidget);
        expect(find.text(words), findsOneWidget);
        expect(find.text("It's mutual."), findsNothing);
      });
    }

    testWidgets('a date on hold offers nothing to pick', (tester) async {
      final date = cardJson('no_slots_yet', more: {'on_hold': true});
      final t = app(date: date);
      t.dates.list = dateList(upcoming: [date]);
      await t.pump(tester);
      await open(tester, t, '/dates');
      expect(find.text('On hold'), findsOneWidget);
      await open(tester, t, '/dates/$dateId');
      expect(find.text('This date is on hold.'), findsOneWidget);
      expect(find.textContaining("We'll tell you when there is"), findsNothing);
      expect(find.text('Choose this time'), findsNothing);
    });

    testWidgets('a time lost to another date of yours says so', (tester) async {
      final date = cardJson('choose_slot');
      final t = app(date: date);
      t.dates.dateOptions = DateOptions.fromJson({
        'date': date,
        'options': [
          {...slotJson(), 'available': false, 'busy': true},
          {...slotJson(), 'slot_id': 'slot-2', 'available': false},
        ],
      });
      await t.pump(tester);
      await open(tester, t, '/dates/$dateId');
      expect(
        find.textContaining('You have another date around then'),
        findsOneWidget,
      );
      expect(find.textContaining('No longer free'), findsOneWidget);
    });

    testWidgets('a no-show they reported is not a date that happened', (
      tester,
    ) async {
      final date = past({
        'status': 'completed',
        'step': 'no_show',
        'feedback_given': true,
        'missed': {'by': 'them', 'state': 'checking', 'can_contest': false},
      });
      final t = app(date: date);
      t.dates.list = dateList(past: [date]);
      await t.pump(tester);
      await open(tester, t, '/dates');
      expect(find.text("We're checking what happened"), findsOneWidget);
      expect(find.textContaining('You met'), findsNothing);
      await open(tester, t, '/dates/$dateId');
      expect(
        find.text("You told us Ravi didn't come. We're checking."),
        findsOneWidget,
      );
      expect(find.text('You met. Thank you for going.'), findsNothing);
      expect(find.text('Tell us what happened'), findsNothing);
    });

    testWidgets('one marked against the member can be answered', (
      tester,
    ) async {
      final date = past({
        'status': 'completed',
        'step': 'no_show',
        'missed': {'by': 'me', 'state': 'confirmed', 'can_contest': true},
      });
      final t = app(date: date);
      await t.pump(tester);
      await open(tester, t, '/dates/$dateId');
      expect(find.text('This date was marked as missed.'), findsOneWidget);
      await tap(tester, 'Tell us what happened');
      expect(t.location, '/dates/$dateId/feedback');
    });

    testWidgets('a member said not to have come is asked for their side', (
      tester,
    ) async {
      final date = past({
        'step': 'feedback_due',
        'missed': {
          'by': 'me',
          'state': 'asked',
          'can_contest': true,
          // Tomorrow at 2:30 PM in India, by the test's clock.
          'answer_by': '2026-12-24T09:00:00+00:00',
        },
      });
      final t = app(date: date);
      t.dates.list = dateList(upcoming: [date]);
      await t.pump(tester);
      await open(tester, t, '/dates');
      expect(find.text('Tell us your side'), findsOneWidget);
      await open(tester, t, '/dates/$dateId');
      expect(
        find.text(
          "Ravi told us you didn't make it. "
          'Tell us your side by tomorrow, 2:30 PM.',
        ),
        findsOneWidget,
      );
      expect(find.text('This date was marked as missed.'), findsNothing);
      // One way to answer, not two.
      expect(find.text('Tell us what happened'), findsNothing);
      await tap(tester, 'Were you there?');
      expect(t.location, '/dates/$dateId/feedback');
    });

    for (final (missed, words) in <(Map<String, Object?>, String)>[
      (
        {'by': 'me', 'state': 'checking', 'answered': true},
        "We've got your side and we're checking.",
      ),
      // A check-in sent it to staff: they have said nothing yet.
      (
        {'by': 'me', 'state': 'checking', 'can_contest': true},
        "We're checking what happened on this date.",
      ),
      (
        {
          'by': 'me',
          'state': 'checking',
          'answered': true,
          'paused_until': '2027-01-07T09:00:00+00:00',
        },
        "We've got your side. New introductions stay paused until Thursday 7 "
            'January unless we lift it.',
      ),
      (
        {
          'by': 'them',
          'state': 'checking',
          'answer_by': '2026-12-24T09:00:00+00:00',
        },
        "You told us Ravi didn't come. We've asked for their side; they have "
            'until tomorrow, 2:30 PM.',
      ),
    ]) {
      testWidgets('a date being checked says: $words', (tester) async {
        final date = past({
          'status': 'completed',
          'step': 'no_show',
          'missed': missed,
        });
        final t = app(date: date);
        await t.pump(tester);
        await open(tester, t, '/dates/$dateId');
        expect(find.text(words), findsOneWidget);
      });
    }

    testWidgets('both wanting to meet again is shown to both', (tester) async {
      final date = past({
        'status': 'completed',
        'step': 'completed',
        'feedback_given': true,
        'meet_again': true,
      });
      final t = app(date: date);
      t.dates.list = dateList(past: [date]);
      await t.pump(tester);
      await open(tester, t, '/dates');
      expect(find.text('You both want to meet again'), findsOneWidget);
      await open(tester, t, '/dates/$dateId');
      expect(
        find.text('You both want to meet again. Your chat stays open longer.'),
        findsOneWidget,
      );
    });

    for (final (by, words) in [
      ('my_account', 'Cancelled when you closed your account.'),
      ('closed', 'This introduction has closed.'),
    ]) {
      testWidgets('cancelled by $by is not put on Mila', (tester) async {
        final date = past({
          'status': 'cancelled',
          'step': 'cancelled',
          'cancelled_by': by,
        });
        final t = app(date: date);
        await t.pump(tester);
        await open(tester, t, '/dates/$dateId');
        expect(find.text(words), findsOneWidget);
        expect(find.text('Mila cancelled this date.'), findsNothing);
      });
    }

    testWidgets('a chat that has closed is not offered as one to write in', (
      tester,
    ) async {
      final date = past({
        'status': 'cancelled',
        'step': 'cancelled',
        'cancelled_by': 'other',
        'conversation_id': 'conversation-1',
        'chat_open': false,
      });
      final t = app(date: date);
      await t.pump(tester);
      await open(tester, t, '/dates/$dateId');
      expect(find.text('Closed chat'), findsOneWidget);
      expect(find.text('Message'), findsNothing);
    });

    testWidgets('someone no longer shown is not called by a name', (
      tester,
    ) async {
      final date = past({
        'status': 'cancelled',
        'step': 'cancelled',
        'cancelled_by': 'closed',
        'slot': null,
        'other': blank,
      });
      final t = app(date: date);
      t.dates.list = dateList(past: [date]);
      await t.pump(tester);
      await open(tester, t, '/dates');
      expect(find.text('Coffee date'), findsOneWidget);
      expect(find.text('Closed'), findsOneWidget);
      expect(find.textContaining('A member'), findsNothing);
      await open(tester, t, '/dates/$dateId');
      expect(find.text('Coffee date'), findsWidgets);
      expect(find.textContaining('A member'), findsNothing);
    });
  });

  group('dates screens fit', () {
    for (final device in Devices.all) {
      testWidgets('$device, at twice the text size', (tester) async {
        tester.platformDispatcher.textScaleFactorTestValue = 2;
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
        final choosing = cardJson('choose_slot');
        final t = app(date: choosing, datePass: true);
        t.dates
          ..list = dateList(
            upcoming: [
              heldJson('confirm_slot'),
              {...bookedJson(paid: true), 'unread': 3, 'date_id': 'booked-1'},
            ],
            past: [cardJson('cancelled', status: 'cancelled')],
          )
          ..dateOptions = options(choosing);
        await t.pump(tester, on: device);
        for (final path in ['/dates', '/dates/$dateId']) {
          await open(tester, t, path);
          expect(tester.takeException(), isNull, reason: path);
        }
        for (final (name, json) in [
          ('confirm', heldJson('confirm_slot', payer: 'me')),
          ('booked', bookedJson(paid: true)),
        ]) {
          t.dates.card = card(json);
          t.dates.changed.add(null);
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull, reason: name);
        }
        await open(tester, t, '/dates/$dateId/cancel');
        expect(tester.takeException(), isNull, reason: 'cancel');
      });
    }
  });

  testWidgets('a wide window keeps the list beside the date', (tester) async {
    final t = app(date: bookedJson());
    t.dates.list = dateList(upcoming: [bookedJson()]);
    await t.pump(tester, on: Devices.tabletLandscape);
    await open(tester, t, '/dates');
    expect(find.text('Choose a date to see it here.'), findsOneWidget);
    await open(tester, t, '/dates/$dateId');
    expect(find.text('1 Lane Road, Kothrud'), findsOneWidget);
    // Both panes: the list still names the next date.
    expect(find.text('Directions'), findsNWidgets(2));
    expect(find.byTooltip('Back'), findsNothing);
  });
}
