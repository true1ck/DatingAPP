import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:mila/app/links.dart';
import 'package:mila/data/providers.dart';
import 'package:mila/domain/json.dart';
import 'package:mila/ui/mila_ui.dart';

import '../../support/app.dart';
import '../../support/json.dart';
import '../dates/cards.dart';

const _check = 'c0ffee00-0000-4000-8000-000000000001';

Json _week({List<Object> intros = const [], String? pausedUntil}) => {
  'intros': intros,
  'next_drop_at': '2026-12-31T14:30:00+00:00',
  'matching_open': true,
  'paused': false,
  'suspended': false,
  'last_drop': null,
  'reveal': null,
  'paused_until': ?pausedUntil,
};

Json _selfie({
  String reason = 'photos',
  bool waiting = false,
  bool held = false,
  String? refused,
}) => {
  'new_selfie': {
    'id': _check,
    'reason': reason,
    'due_by': '2026-12-31T06:30:00+00:00',
    'waiting': waiting,
    'held': held,
    'refused': ?refused,
  },
};

TestApp _app({Json? week, Json standing = const {}}) {
  final app = TestApp.member()..now = DateTime.utc(2026, 12, 25, 9);
  app.intros.weekIntros = WeekIntros.fromJson(week ?? _week());
  app.standing.now = Standing.fromJson(standing);
  return app;
}

Future<void> _tap(WidgetTester tester, Finder finder) async {
  await tester.ensureVisible(finder);
  await tester.pumpAndSettle();
  await tester.tap(finder);
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('a selfie asked for says why, by when and what goes on', (
    tester,
  ) async {
    final app = _app(standing: _selfie());
    await app.pump(tester);

    expect(find.text('Take a new selfie'), findsOneWidget);
    expect(
      find.text(
        'Most of your photos are new, so we check they are you. Send it by '
        'Thursday 31 December to keep getting introductions. Chats and dates '
        'carry on.',
      ),
      findsOneWidget,
    );
    // Not held yet: the next introductions are still on the page.
    expect(find.text('THURSDAY'), findsNothing);
    expect(find.textContaining('31 Dec'), findsWidgets);
  });

  testWidgets('once it holds them back there is no next date to promise', (
    tester,
  ) async {
    final app = _app(standing: _selfie(reason: 'check', held: true));
    await app.pump(tester);

    expect(
      find.text(
        'We need to check your photos are you. New introductions are paused '
        'until you do. Chats and dates carry on.',
      ),
      findsOneWidget,
    );
    expect(find.text('Your first introduction'), findsNothing);
    await _tap(tester, find.text('Take selfie'));
    expect(app.location, Paths.newSelfie);
  });

  testWidgets('a refused one says why', (tester) async {
    final app = _app(standing: _selfie(refused: 'Your face is in shadow.'));
    await app.pump(tester);
    expect(
      find.textContaining(
        "We couldn't use your last one: Your face is in shadow.",
      ),
      findsOneWidget,
    );
  });

  testWidgets('a sent one asks for nothing', (tester) async {
    final app = _app(
      standing: _selfie(reason: 'staff', waiting: true, held: true),
    );
    await app.pump(tester);
    expect(find.text("We're checking your selfie"), findsOneWidget);
    expect(
      find.textContaining("paused until we've checked it"),
      findsOneWidget,
    );
    expect(find.text('Take selfie'), findsNothing);
  });

  testWidgets('it is sent under the check, from the camera', (tester) async {
    final app = _app(standing: _selfie(held: true))
      ..selfie.photo = Uint8List.fromList(const [1, 2, 3]);
    await app.pump(tester);
    await _tap(tester, find.text('Take selfie'));
    await _tap(tester, find.text('Open camera'));
    await _tap(tester, find.text('Use this photo'));

    expect(app.verification.calls, contains('submitSelfie $_check'));
    // No identity check is started for it.
    expect(app.verification.calls.where((c) => c.startsWith('start')), isEmpty);
    expect(app.location, Paths.intros);
  });

  testWidgets('the selfie page says so when nothing is asked', (tester) async {
    final app = _app();
    await app.pump(tester);
    app.router.go(Paths.newSelfie);
    await tester.pumpAndSettle();
    expect(find.text('No selfie needed'), findsOneWidget);
  });

  testWidgets('introductions to answer carry it as a line above', (
    tester,
  ) async {
    final app = _app(
      week: _week(intros: [introJson()]),
      standing: _selfie(),
    );
    await app.pump(tester);
    expect(find.textContaining('You both like long walks.'), findsOneWidget);
    await _tap(tester, find.text('Take a new selfie by Thursday 31 December'));
    expect(app.location, Paths.newSelfie);
  });

  testWidgets('a pause for cancelling is called that', (tester) async {
    const until = '2027-01-01T09:00:00+00:00';
    final app = _app(
      week: _week(pausedUntil: until),
      standing: {
        'pause': {'until': until, 'reason': 'cancellations'},
      },
    );
    await app.pump(tester);
    expect(
      find.text('Until Friday 1 January, after two cancellations in 30 days.'),
      findsOneWidget,
    );

    app.router.go(Paths.you);
    await tester.pumpAndSettle();
    expect(
      find.text(
        'Paused until Friday 1 January, after two cancellations in 30 days.',
      ),
      findsOneWidget,
    );
  });

  testWidgets('someone outside the ages matched is told', (tester) async {
    final app = _app(
      standing: {
        'matching_ages': {'min': 24, 'max': 35},
      },
    );
    await app.pump(tester);
    expect(find.text('Not matching your age yet'), findsOneWidget);
    expect(find.textContaining('people aged 24 to 35'), findsOneWidget);
  });

  testWidgets('the You tab leads to it', (tester) async {
    final app = _app(standing: _selfie(held: true));
    await app.pump(tester);
    app.router.go(Paths.you);
    await tester.pumpAndSettle();
    expect(find.text('New introductions wait for it'), findsOneWidget);
    await _tap(tester, find.widgetWithText(MilaRow, 'Take a new selfie'));
    expect(app.location, Paths.newSelfie);
  });

  group('cancelling says what it costs', () {
    for (final (late, pauses, words) in [
      (false, false, 'Two cancellations in 30 days pause new introductions'),
      (true, false, "It's less than 6 hours away, so this counts against"),
      (false, true, 'This is your second cancellation in 30 days'),
      (true, true, 'and your second cancellation in 30 days'),
    ]) {
      testWidgets('late $late, second $pauses', (tester) async {
        final app = TestApp.member()..now = DateTime.utc(2026, 12, 25, 9);
        app.dates.card = DateCard.fromJson(bookedJson());
        app.standing.warning = CancelWarning.fromJson({
          'counts': true,
          'late': late,
          'pauses': pauses,
        });
        await app.pump(tester);
        app.router.go(Paths.cancelDate(dateId));
        await tester.pumpAndSettle();
        expect(find.textContaining(words), findsOneWidget);
      });
    }
  });

  test('a tapped notice opens the selfie page', () {
    expect(locationForNotification('/you/selfie'), Paths.newSelfie);
  });
}
