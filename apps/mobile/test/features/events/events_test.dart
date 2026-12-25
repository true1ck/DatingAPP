import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mila/core/errors.dart';
import 'package:mila/core/platform/platform.dart';
import 'package:mila/domain/event.dart';
import 'package:mila/domain/join.dart';
import 'package:mila/domain/json.dart';
import 'package:mila/features/events/application/events_providers.dart';
import 'package:qr_flutter/qr_flutter.dart';

import '../../support/app.dart';
import '../../support/devices.dart';
import '../../support/json.dart';
import '../../support/surfaces.dart';

const _detail = '/events/$eventId';
const _ticket = '/events/$eventId/ticket';
const _picks = '/events/$eventId/picks';

/// Ten days after the clock the tests run on.
Json _event({
  String? rsvp,
  bool checkedIn = false,
  bool open = false,
  int submitted = 0,
  Json? more,
}) => {
  ...eventJson(),
  'my_rsvp': rsvp == null
      ? null
      : {
          'status': rsvp,
          'ticket_code': rsvp == 'going' ? 'ABCD1234' : null,
          'checked_in': checkedIn,
        },
  'picks': {
    'open': open,
    'closes_at': '2027-01-04T15:30:00+00:00',
    'submitted': submitted,
  },
  ...?more,
};

/// The member was there and the picks are open.
Json _attended({int submitted = 0}) =>
    _event(rsvp: 'going', checkedIn: true, open: true, submitted: submitted);

final _duringPicks = DateTime.utc(2027, 1, 3, 9);

TestApp _app({Json? one, List<Json>? upcoming, List<Json> past = const []}) {
  final app = TestApp.member();
  final event = one ?? _event();
  app.events
    ..one = Event.fromJson(event)
    ..list = EventList.fromJson({
      'upcoming': upcoming ?? [event],
      'past': past,
    });
  return app;
}

EventPerson _person(
  String id,
  String name, {
  bool picked = false,
  bool pickable = true,
  Json? more,
}) => EventPerson.fromJson({
  'person': {...personJson(id: id, name: name), ...?more},
  'picked': picked,
  'pickable': pickable,
});

Future<void> _open(
  WidgetTester tester,
  TestApp app,
  String path, {
  Device? on,
}) async {
  await app.pump(tester, on: on);
  app.router.go(path);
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

void main() {
  group("an event's link", () {
    Uri link() => Uri.parse('https://site.test/e/MEET1');

    testWidgets('opens the event its code is for', (tester) async {
      final app = _app();
      app.join.codeInfo = CodeInfo.fromJson(const {
        'kind': 'event',
        'city_code': 'blr',
        'event_id': eventId,
      });
      await app.pump(tester);
      app.links.opened.add(link());
      await tester.pumpAndSettle();
      expect(app.join.calls, contains('checkCode MEET1'));
      expect(app.location, _detail);
    });

    testWidgets('leaves the list when the code no longer works', (
      tester,
    ) async {
      final app = _app();
      app.join.failWith = const RuleError('code_expired');
      await app.pump(tester);
      app.links.opened.add(link());
      await tester.pumpAndSettle();
      expect(app.location, '/events');
    });
  });

  testWidgets('a push about an open event reads it again', (tester) async {
    final t = _app();
    await _open(tester, t, _detail);
    final asked = t.events.calls.length;

    t.push.messages.add(
      const PushMessage(
        kind: 'event_changed',
        route: _detail,
        title: 'An event has moved',
      ),
    );
    await tester.pumpAndSettle();

    expect(t.events.calls.length, greaterThan(asked));
    // Already looking at it, so nothing pops up over it.
    expect(find.byType(SnackBar), findsNothing);
  });

  group('the list', () {
    testWidgets('puts tickets first and opens them', (tester) async {
      final t = _app(
        upcoming: [
          _event(rsvp: 'going'),
          _event(more: {'event_id': 'e-2', 'title': 'Sunday walk'}),
        ],
      );
      await _open(tester, t, '/events');

      expect(find.text('Your tickets'), findsOneWidget);
      expect(find.text('Coming up'), findsOneWidget);
      expect(find.text('Sunday walk'), findsOneWidget);
      expect(find.text('18 places left'), findsOneWidget);
      expect(find.text('Hosted by Corner Cafe'), findsOneWidget);
      expect(find.text('Ages 23 to 35'), findsOneWidget);
      expect(find.textContaining('6:00 PM at Corner Cafe'), findsOneWidget);
      expectNoBareText(tester);

      await _tap(tester, find.text('Board games'));
      expect(t.location, _ticket);
    });

    testWidgets('opens an event from its card', (tester) async {
      final t = _app();
      await _open(tester, t, '/events');
      await _tap(tester, find.text('Board games'));
      expect(t.location, _detail);
    });

    testWidgets('narrows to this week and to going, and back', (tester) async {
      final t = _app(upcoming: [_event()]);
      await _open(tester, t, '/events');

      await _tap(tester, find.text('This week'));
      expect(find.text('Nothing in the next seven days.'), findsOneWidget);
      expect(find.text('Board games'), findsNothing);

      await _tap(tester, find.text('Going'));
      expect(find.text("You haven't reserved a place yet."), findsOneWidget);
      await _tap(tester, find.text('Show all events'));
      expect(find.text('Board games'), findsOneWidget);
    });

    testWidgets('leads from a past event to its picks', (tester) async {
      final t = _app(upcoming: [], past: [_attended()])..now = _duringPicks;
      await _open(tester, t, '/events');

      expect(find.text('You went to'), findsOneWidget);
      expect(
        find.textContaining("Pick who you'd like to see again"),
        findsOneWidget,
      );
      await _tap(tester, find.text('Board games'));
      expect(t.location, _picks);
    });

    testWidgets('says when there is nothing', (tester) async {
      final t = _app(upcoming: []);
      await _open(tester, t, '/events');
      expect(find.text('No events yet'), findsOneWidget);
    });

    testWidgets('shows its shape while it reads', (tester) async {
      final t = _app()
        ..extra.add(
          eventsProvider.overrideWith((ref) => Completer<EventList>().future),
        );
      await t.pump(tester);
      t.router.go('/events');
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      expect(find.bySemanticsLabel('Loading events'), findsOneWidget);
    });

    testWidgets('offers another try after a failure', (tester) async {
      final t = _app();
      t.events.failWith = const RuleError('boom', message: 'Not just now.');
      await _open(tester, t, '/events');
      expect(find.text('Not just now.'), findsOneWidget);

      t.events.failWith = null;
      await _tap(tester, find.text('Try again'));
      expect(find.text('Board games'), findsOneWidget);
    });

    testWidgets('keeps what it had when offline', (tester) async {
      final t = _app();
      await _open(tester, t, '/events');
      t.network.add(false);
      await tester.pumpAndSettle();
      expect(find.textContaining('offline'), findsOneWidget);
      expect(find.text('Board games'), findsOneWidget);
    });
  });

  group('one event', () {
    testWidgets('says where, when, for whom and what it costs', (tester) async {
      final t = _app();
      await _open(tester, t, _detail);

      for (final text in [
        'Hosted by Corner Cafe',
        'Sat, 2 Jan',
        '6:00 PM to 9:00 PM',
        'Ages 23 to 35',
        '₹300, pay at the venue',
        'You pay at the venue. Nothing is charged in the app.',
        '12 going',
        '18 places left',
        'Bring yourself.',
        'After the event',
      ]) {
        expect(find.text(text), findsOneWidget, reason: text);
      }
      expect(find.textContaining('1 Lane Road'), findsOneWidget);
      expectNoBareText(tester);

      await _tap(tester, find.textContaining('Directions'));
      expect(t.maps.opened.single, 'Corner Cafe, 1 Lane Road');
    });

    testWidgets('a browser ticket is not promised without a connection', (
      tester,
    ) async {
      final t = _app(one: _event(rsvp: 'going'))
        ..extra.add(inBrowserProvider.overrideWithValue(true));
      await _open(tester, t, _ticket);

      expect(find.textContaining('works without a connection'), findsNothing);
      expect(find.textContaining('Take a screenshot'), findsOneWidget);
    });

    testWidgets('reserves a place and shows the ticket', (tester) async {
      final t = _app();
      await _open(tester, t, _detail);

      t.events.one = Event.fromJson(_event(rsvp: 'going'));
      await _tap(tester, find.text('Reserve a place'));

      expect(t.events.calls, contains('rsvp $eventId true'));
      expect(find.text("You're going. Your ticket is ready."), findsOneWidget);
      expect(t.haptics.felt, contains('success'));
      await _tap(tester, find.text('Show ticket'));
      expect(t.location, _ticket);
    });

    testWidgets('joins the waitlist when full, and leaves it', (tester) async {
      final full = _event(more: {'spots_left': 0});
      final t = _app(one: full);
      await _open(tester, t, _detail);
      expect(find.text('Reserve a place'), findsNothing);

      t.events.one = Event.fromJson(
        _event(rsvp: 'waitlisted', more: {'spots_left': 0}),
      );
      await _tap(tester, find.text('Join the waitlist'));
      expect(find.textContaining("You're on the waitlist."), findsOneWidget);
      expect(find.text('Show ticket'), findsNothing);
      expect(t.haptics.felt, isEmpty);

      t.events.one = Event.fromJson(full);
      await _tap(tester, find.text('Leave the waitlist'));
      expect(t.events.calls, contains('rsvp $eventId false'));
      expect(find.text("You've left the waitlist."), findsOneWidget);
    });

    testWidgets('says when the places left are held for balance', (
      tester,
    ) async {
      final t = _app(one: _event(more: {'spots_left': 2, 'room': false}));
      await _open(tester, t, '/events');
      expect(find.text('Waitlist only for now'), findsOneWidget);
      expect(find.text('2 places left'), findsNothing);

      t.router.go(_detail);
      await tester.pumpAndSettle();
      expect(
        find.text('The places left are being held to keep the room balanced.'),
        findsOneWidget,
      );
      expect(find.text('Reserve a place'), findsNothing);
      expect(find.text('Join the waitlist'), findsOneWidget);
    });

    testWidgets('offers no place on an event that takes no new names', (
      tester,
    ) async {
      // Free places, but the cafe closed that day: reserving always failed.
      final t = _app(one: _event(more: {'taking_names': false}));
      await _open(tester, t, '/events');
      expect(find.text('Not taking new names'), findsOneWidget);
      expect(find.textContaining('places left'), findsNothing);

      t.router.go(_detail);
      await tester.pumpAndSettle();
      expect(
        find.text("This event isn't taking new names for now."),
        findsOneWidget,
      );
      expect(find.text('Reserve a place'), findsNothing);
      expect(find.text('Join the waitlist'), findsNothing);
    });

    testWidgets('lets them leave the waitlist of one that takes no names', (
      tester,
    ) async {
      final t = _app(
        one: _event(rsvp: 'waitlisted', more: {'taking_names': false}),
      );
      await _open(tester, t, _detail);
      expect(find.text('Leave the waitlist'), findsOneWidget);
    });

    testWidgets('stops saying waitlist once a place opens', (tester) async {
      final t = _app(one: _event(more: {'spots_left': 0}));
      await _open(tester, t, _detail);
      t.events.one = Event.fromJson(_event(rsvp: 'waitlisted'));
      await _tap(tester, find.text('Join the waitlist'));

      t.events.one = Event.fromJson(_event(rsvp: 'going'));
      // Pulling down reads it again.
      await tester.fling(
        find.text('Board games').first,
        const Offset(0, 500),
        1200,
      );
      await tester.pumpAndSettle();
      expect(find.textContaining("You're on the waitlist"), findsNothing);
      expect(find.text("You're going"), findsOneWidget);
    });

    testWidgets('once checked in, says so and offers nothing to give up', (
      tester,
    ) async {
      final t = _app(one: _event(rsvp: 'going', checkedIn: true));
      await _open(tester, t, _detail);
      expect(find.text("You're checked in."), findsOneWidget);
      expect(find.text("You're going"), findsNothing);
      expect(find.text('Give up my place'), findsNothing);
    });

    testWidgets('an event that is over does not say you are going', (
      tester,
    ) async {
      final t = _app(one: _event(rsvp: 'going'))..now = DateTime.utc(2027, 2);
      await _open(tester, t, _detail);
      expect(find.text('This event is over.'), findsOneWidget);
      expect(find.text("You're going"), findsNothing);
    });

    testWidgets('asks before giving up a place', (tester) async {
      final t = _app(one: _event(rsvp: 'going'));
      await _open(tester, t, _detail);

      await _tap(tester, find.text('Give up my place'));
      expect(find.text('Give up your place?'), findsOneWidget);
      await _tap(tester, find.text('Keep my place'));
      expect(t.events.calls, isNot(contains('rsvp $eventId false')));

      await _tap(tester, find.text('Give up my place'));
      t.events.one = Event.fromJson(_event(rsvp: 'cancelled'));
      await _tap(tester, find.text('Give up my place').last);
      expect(t.events.calls, contains('rsvp $eventId false'));
      expect(find.text("You've given up your place."), findsOneWidget);
      expect(find.text('Reserve a place'), findsOneWidget);
    });

    testWidgets('a double tap on the question does not answer it', (
      tester,
    ) async {
      final t = _app(one: _event(rsvp: 'going'));
      await _open(tester, t, _detail);
      await tester.ensureVisible(find.text('Give up my place'));
      await tester.pumpAndSettle();

      final ask = tester.getCenter(find.text('Give up my place'));
      await tester.tapAt(ask);
      await tester.pump(const Duration(milliseconds: 400));
      await tester.tapAt(ask);
      await tester.pumpAndSettle();
      expect(find.text('Give up your place?'), findsOneWidget);
      expect(t.events.calls.where((c) => c.startsWith('rsvp')), isEmpty);
    });

    testWidgets('a double tap on the answer presses nothing under it', (
      tester,
    ) async {
      final t = _app(one: _event(rsvp: 'going'));
      await _open(tester, t, _detail);
      await _tap(tester, find.text('Give up my place'));
      t.events.one = Event.fromJson(_event(rsvp: 'cancelled'));

      final answer = tester.getCenter(find.text('Give up my place').last);
      await tester.tapAt(answer);
      await tester.pump(const Duration(milliseconds: 400));
      // The page's own button is here now.
      await tester.tapAt(answer);
      await tester.pumpAndSettle();
      expect(t.location, _detail);
      expect(t.events.calls.where((c) => c.startsWith('rsvp')), [
        'rsvp $eventId false',
      ]);
    });

    testWidgets('shows why the server refused', (tester) async {
      final t = _app();
      await _open(tester, t, _detail);
      t.events.failWith = const RuleError(
        'too_late',
        message: 'This event has already started.',
      );
      await _tap(tester, find.text('Reserve a place'));
      expect(find.text('This event has already started.'), findsOneWidget);
    });

    testWidgets('does not offer a place outside the ages', (tester) async {
      final t = _app(one: _event(more: {'age_min': 40, 'age_max': 55}));
      await _open(tester, t, _detail);
      expect(
        find.text('This event is for a different age group.'),
        findsOneWidget,
      );
      expect(find.text('Reserve a place'), findsNothing);
    });

    testWidgets('keeps the ticket once it has started', (tester) async {
      final t = _app(one: _event(rsvp: 'going'))
        ..now = DateTime.utc(2027, 1, 2, 13);
      await _open(tester, t, _detail);
      expect(find.text('This event has started.'), findsOneWidget);
      expect(find.text('Show ticket'), findsOneWidget);
      expect(find.text('Give up my place'), findsNothing);
    });

    testWidgets('leads to the picks afterwards', (tester) async {
      final t = _app(one: _attended())..now = _duringPicks;
      await _open(tester, t, _detail);
      expect(find.text('Open until Mon, 4 Jan, 9:00 PM.'), findsOneWidget);
      await _tap(tester, find.text('Choose who to see again'));
      expect(t.location, _picks);
    });

    testWidgets('points to introductions once picks close', (tester) async {
      final t = _app(one: _event(rsvp: 'going', checkedIn: true))
        ..now = DateTime.utc(2027, 1, 6);
      await _open(tester, t, _detail);
      await _tap(tester, find.text('See introductions'));
      expect(t.location, '/intros');
    });

    testWidgets('offers help to someone who is going', (tester) async {
      final t = _app(one: _event(rsvp: 'going'));
      await _open(tester, t, _detail);
      expect(
        find.text("Tell us. If you're in danger now, call 112."),
        findsOneWidget,
      );
      await _tap(tester, find.text('Something wrong at this event?'));
      expect(find.text('Something wrong at this event?'), findsNothing);
    });

    testWidgets('says when the event is no longer listed', (tester) async {
      final t = _app(upcoming: []);
      t.events.failWith = const RuleError('not_found', message: 'No event.');
      await _open(tester, t, _detail);
      expect(find.text("This event isn't listed"), findsOneWidget);
      t.events.failWith = null;
      await _tap(tester, find.text('See events'));
      expect(t.location, '/events');
    });

    testWidgets('cannot reserve without a connection', (tester) async {
      final t = _app();
      await _open(tester, t, _detail);
      t.network.add(false);
      await tester.pumpAndSettle();
      expect(find.text('You need a connection to do this.'), findsOneWidget);
      expect(_enabled(tester, 'Reserve a place'), isFalse);
    });

    testWidgets('sits beside the list on an unfolded screen', (tester) async {
      final t = _app();
      await _open(tester, t, _detail, on: Devices.foldFlat);
      expect(find.text('Events'), findsWidgets);
      expect(find.text('This week'), findsOneWidget);
      expect(find.text('Reserve a place'), findsOneWidget);
    });
  });

  group('a cancelled event', () {
    Json cancelled() =>
        _event(rsvp: 'going', more: {'cancelled': true, 'spots_left': 0});

    testWidgets('says so and offers nothing', (tester) async {
      final t = _app(one: cancelled(), upcoming: []);
      await _open(tester, t, _detail);
      expect(find.text('This event was cancelled.'), findsOneWidget);
      for (final text in [
        'Show ticket',
        'Give up my place',
        'Reserve a place',
        'Join the waitlist',
        'After the event',
      ]) {
        expect(find.text(text), findsNothing, reason: text);
      }
      expect(find.textContaining('waitlist'), findsNothing);
    });

    testWidgets('has no ticket and no picks', (tester) async {
      final t = _app(one: cancelled(), upcoming: []);
      await _open(tester, t, _ticket);
      expect(find.text('This event was cancelled'), findsOneWidget);
      expect(find.byType(QrImageView), findsNothing);

      t.router.go(_picks);
      await tester.pumpAndSettle();
      expect(find.text('This event was cancelled'), findsOneWidget);
    });

    testWidgets('shows why a place is refused', (tester) async {
      final t = _app();
      // The event itself still reads; only the reservation is turned down.
      t.extra.add(
        eventProvider(eventId)
            .overrideWith((ref) async => Event.fromJson(_event())),
      );
      await _open(tester, t, _detail);
      t.events.failWith = const RuleError(
        'not_found',
        message: "That event isn't taking new names.",
      );
      await _tap(tester, find.text('Reserve a place'));
      expect(find.text("That event isn't taking new names."), findsOneWidget);
    });
  });

  group('the ticket', () {
    testWidgets('shows the code as a square and in type', (tester) async {
      final t = _app(one: _event(rsvp: 'going'));
      await _open(tester, t, _ticket);
      expect(find.byType(QrImageView), findsOneWidget);
      expect(find.text('ABCD1234'), findsOneWidget);
      expect(find.text('Show this at the door'), findsOneWidget);
      expect(find.bySemanticsLabel(RegExp('square code')), findsOneWidget);
      expectNoBareText(tester);

      t.network.add(false);
      await tester.pumpAndSettle();
      expect(find.text('ABCD1234'), findsOneWidget);
    });

    testWidgets('notices the check-in while it is open', (tester) async {
      final t = _app(one: _event(rsvp: 'going'))
        ..now = DateTime.utc(2027, 1, 2, 12);
      await _open(tester, t, _ticket);
      expect(find.text("You're checked in."), findsNothing);

      t.events.one = Event.fromJson(_event(rsvp: 'going', checkedIn: true));
      await tester.pump(const Duration(seconds: 9));
      await tester.pumpAndSettle();
      expect(find.text("You're checked in."), findsOneWidget);
      expect(t.haptics.felt, contains('success'));

      // Nothing more to ask once it has happened.
      final asked = t.events.calls.length;
      await tester.pump(const Duration(seconds: 30));
      expect(t.events.calls.length, asked);
    });

    testWidgets('does not keep asking days before', (tester) async {
      final t = _app(one: _event(rsvp: 'going'));
      await _open(tester, t, _ticket);
      final asked = t.events.calls.length;
      await tester.pump(const Duration(seconds: 30));
      expect(t.events.calls.length, asked);
    });

    testWidgets('says when there is no place', (tester) async {
      final t = _app();
      await _open(tester, t, _ticket);
      expect(find.text('No ticket'), findsOneWidget);
      await _tap(tester, find.text('About this event'));
      expect(t.location, _detail);
    });
  });

  group('picks', () {
    TestApp picks({Json? one, List<EventPerson>? people}) {
      final t = _app(one: one ?? _attended())..now = _duringPicks;
      t.events.attendees =
          people ?? [_person('p-1', 'Ravi'), _person('p-2', 'Dev')];
      return t;
    }

    testWidgets('sends who was ticked', (tester) async {
      final t = picks();
      await _open(tester, t, _picks);

      expect(find.text('Who would you like to see again?'), findsOneWidget);
      expect(
        find.text('They only find out if they picked you too.'),
        findsOneWidget,
      );
      expect(find.text('Ravi, 29'), findsOneWidget);
      expect(_enabled(tester, 'Send picks'), isFalse);
      expectNoBareText(tester);

      await _tap(tester, find.bySemanticsLabel(RegExp('^Pick Ravi, 29')));
      await _tap(tester, find.text('Send 1 pick'));

      expect(t.events.calls, contains('submitPicks $eventId'));
      expect(
        find.text('1 pick sent. You can still change them.'),
        findsOneWidget,
      );
      expect(_enabled(tester, 'Sent'), isFalse);
      expect(t.haptics.felt, contains('success'));
    });

    testWidgets('starts from the picks already sent', (tester) async {
      final t = picks(
        one: _attended(submitted: 1),
        people: [_person('p-1', 'Ravi', picked: true)],
      );
      await _open(tester, t, _picks);
      expect(find.text('Sent'), findsOneWidget);

      await _tap(tester, find.bySemanticsLabel(RegExp('^Pick Ravi, 29')));
      await _tap(tester, find.text('Clear my picks'));
      expect(find.text('Your picks are cleared.'), findsOneWidget);
    });

    testWidgets('reads the people again after a refusal', (tester) async {
      final t = picks();
      await _open(tester, t, _picks);
      await _tap(tester, find.bySemanticsLabel(RegExp('^Pick Ravi, 29')));

      t.events.failWith = const RuleError(
        'invalid_pick',
        message: 'You can only pick people who were there.',
      );
      final reads = t.events.calls.where((c) => c.startsWith('people')).length;
      await tester.tap(find.text('Send 1 pick'));
      await tester.pump();
      t.events.failWith = null;
      await tester.pumpAndSettle();
      expect(
        find.text('You can only pick people who were there.'),
        findsOneWidget,
      );
      expect(
        t.events.calls.where((c) => c.startsWith('people')).length,
        greaterThan(reads),
      );
    });

    testWidgets('offers no pick of someone who cannot be picked', (
      tester,
    ) async {
      final t = picks(
        people: [
          _person('p-1', 'Ravi'),
          _person('p-2', 'Dev', pickable: false),
        ],
      );
      await _open(tester, t, _picks);

      expect(find.text('Also there'), findsOneWidget);
      expect(find.text('Dev, 29'), findsOneWidget);
      expect(find.bySemanticsLabel(RegExp('^Pick Ravi')), findsOneWidget);
      expect(find.bySemanticsLabel(RegExp('^Pick Dev')), findsNothing);
      expect(find.byTooltip('Report or block Dev'), findsOneWidget);
    });

    testWidgets('has nothing to send when nobody can be picked', (
      tester,
    ) async {
      final t = picks(people: [_person('p-2', 'Dev', pickable: false)]);
      await _open(tester, t, _picks);

      expect(
        find.text("There's nobody for you to pick this time."),
        findsOneWidget,
      );
      expect(find.textContaining('Send'), findsNothing);
      expect(find.byTooltip('Report or block Dev'), findsOneWidget);
    });

    testWidgets('each person can be reported or blocked', (tester) async {
      final t = picks();
      await _open(tester, t, _picks);

      await _tap(tester, find.byTooltip('Report or block Ravi'));
      expect(find.text('Report Ravi'), findsOneWidget);

      // Ending contact keeps the member on the grid, which reads again.
      t.events.attendees = [_person('p-2', 'Dev')];
      await _tap(tester, find.text('Block without reporting'));
      await _tap(tester, find.text('Block'));
      await _tap(tester, find.text('Done'));
      expect(t.safety.calls, ['block p-1']);
      expect(t.location, _picks);
      expect(find.text('Ravi, 29'), findsNothing);
      expect(find.text('Dev, 29'), findsOneWidget);
    });

    testWidgets('covers a private photo', (tester) async {
      final t = picks(
        people: [
          _person(
            'p-1',
            'Ravi',
            more: {
              'private_photos': true,
              'photo': {
                'id': 'photo-1',
                'path': 'p-1/photo-1.jpg',
                'locked': true,
                'width': 1080,
                'height': 1350,
              },
            },
          ),
        ],
      );
      await _open(tester, t, _picks);
      expect(find.text('Private photo'), findsOneWidget);
    });

    testWidgets('are not for someone who was not there', (tester) async {
      final t = picks(one: _event(rsvp: 'going'));
      await _open(tester, t, _picks);
      expect(find.text('Picks are for people who were there'), findsOneWidget);
      expect(t.events.calls.where((c) => c.startsWith('people')), isEmpty);
    });

    testWidgets('say when they are not open yet', (tester) async {
      final t = picks(one: _event(rsvp: 'going', checkedIn: true))
        ..now = DateTime.utc(2027, 1, 2, 13);
      await _open(tester, t, _picks);
      expect(find.text('Not open yet'), findsOneWidget);
    });

    testWidgets('say when they have closed', (tester) async {
      final t = picks(one: _event(rsvp: 'going', checkedIn: true))
        ..now = DateTime.utc(2027, 1, 6);
      await _open(tester, t, _picks);
      expect(find.text('Picks have closed'), findsOneWidget);
      await _tap(tester, find.text('See introductions'));
      expect(t.location, '/intros');
    });

    testWidgets('say when there is nobody', (tester) async {
      final t = picks(people: []);
      await _open(tester, t, _picks);
      expect(find.text('Nobody to show'), findsOneWidget);
    });

    testWidgets('cannot be sent without a connection', (tester) async {
      final t = picks();
      await _open(tester, t, _picks);
      await _tap(tester, find.bySemanticsLabel(RegExp('^Pick Ravi, 29')));
      t.network.add(false);
      await tester.pumpAndSettle();
      expect(find.text('You need a connection to do this.'), findsOneWidget);
      expect(_enabled(tester, 'Send 1 pick'), isFalse);
    });
  });

  group('every screen fits', () {
    final devices = [
      Devices.small,
      Devices.phone,
      Devices.foldFlat,
      Devices.foldHalfOpen,
      Devices.landscape,
    ];
    final screens = {
      'list': '/events',
      'detail': _detail,
      'ticket': _ticket,
      'picks': _picks,
    };
    for (final device in devices) {
      for (final MapEntry(key: name, value: path) in screens.entries) {
        for (final scale in [1.0, 2.0]) {
          testWidgets('$name at ${device.name}, text $scale', (tester) async {
            tester.platformDispatcher.textScaleFactorTestValue = scale;
            addTearDown(
              tester.platformDispatcher.clearTextScaleFactorTestValue,
            );
            final long = {
              'title': 'A long evening of board games and conversation',
              'host': 'The Corner Cafe and Reading Room',
            };
            final event = path == _picks || path == _detail
                ? {..._attended(), ...long}
                : {..._event(rsvp: 'going'), ...long};
            final t = _app(
              one: event,
              upcoming: [
                event,
                _event(more: {...long, 'event_id': 'e-2', 'spots_left': 0}),
              ],
              past: [_attended()],
            );
            if (path == _picks || path == _detail) t.now = _duringPicks;
            t.events.attendees = [
              _person('p-1', 'Ravishankar', picked: true),
              _person('p-2', 'Dev'),
              _person(
                'p-3',
                'Kabir',
                more: {
                  'photo': {
                    'id': 'photo-3',
                    'path': null,
                    'locked': true,
                    'width': null,
                    'height': null,
                  },
                },
              ),
            ];
            await _open(tester, t, path, on: device);
            expect(tester.takeException(), isNull);
            expectNoBareText(tester);
            await expectLater(
              tester,
              meetsGuideline(labeledTapTargetGuideline),
            );
            await expectLater(
              tester,
              meetsGuideline(androidTapTargetGuideline),
            );
          });
        }
      }
    }
  });
}
