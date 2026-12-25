/// Being asked to agree again never stands between a member and their safety.
library;

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mila/app/app.dart';
import 'package:mila/core/errors.dart';
import 'package:mila/core/rpc.dart';
import 'package:mila/data/providers.dart';
import 'package:mila/features/consent/application/notice.dart';
import 'package:mila/features/intros/application/week.dart';
import 'package:mila/ui/mila_ui.dart';

import '../../support/app.dart';
import '../../support/json.dart';
import '../onboarding_support.dart';

/// The date starts at 5:00 PM India time on 27 December.
final _duringDate = DateTime.utc(2026, 12, 27, 11, 40);

const _open = 'Your dates, report or block';
const _next = 'Your date: check in, share or get help';

/// A member with a date today who has a new notice to answer.
TestApp _asked({String notice = shownNoticeVersion}) {
  final app = appAt('active', '/consent')
    ..now = _duringDate
    ..config.config = configWith(notice: notice);
  app.dates
    ..card = DateCard.fromJson(dateCardJson())
    ..list = DateList.fromJson({
      'upcoming': [dateCardJson()],
      'past': <Object>[],
    });
  app.safety.people = [
    SafetyPerson.fromJson(const {
      'user_id': otherId,
      'first_name': 'Ravi',
      'context_type': 'date',
      'context_id': dateId,
      'at': '2026-12-20T10:00:00+00:00',
    }),
    SafetyPerson.fromJson(const {
      'user_id': 'someone-else',
      'first_name': 'Vikram',
      'context_type': 'event',
      'context_id': eventId,
      'at': '2026-12-13T10:00:00+00:00',
    }),
  ];
  return app;
}

int _count(List<String> calls, String start) =>
    calls.where((call) => call.startsWith(start)).length;

/// The page on top, also when it was opened over another.
String _at(TestApp app) => app.router.state.uri.path;

Future<void> _back(WidgetTester tester) =>
    tapOn(tester, find.byTooltip('Back').hitTestable());

void main() {
  testWidgets('the notice offers it all before anything is agreed', (
    tester,
  ) async {
    final app = _asked();
    await app.pump(tester);
    expect(_at(app), '/consent');
    expect(find.text("Your safety doesn't wait"), findsOneWidget);
    await tapOn(tester, find.text('Call 112'));
    expect(app.dialler.called, ['112']);
  });

  testWidgets(
    'check-in, help and sharing work from the date, without agreeing',
    (tester) async {
      final app = _asked();
      await app.pump(tester);
      await tapOn(tester, find.text(_next));
      expect(_at(app), '/safety/date/$dateId');
      expect(find.text('5:00 PM at Corner Cafe.'), findsOneWidget);

      await tapOn(tester, find.text('Share'));
      expect(_count(app.safety.calls, 'createShareLink $dateId'), 1);
      expect(app.sharer.shared.single, contains('https://site.test/s/token'));

      await tapOn(tester, find.text("I'm okay"));
      expect(app.safety.calls, contains('checkin $dateId all_good'));

      await tapOn(tester, find.text('Get help now'));
      expect(app.dialler.called, ['112']);
      expect(app.safety.calls, contains('checkin $dateId need_help'));
      // Nothing agreed on the way, and nothing lost on the way back.
      expect(_count(app.consent.calls, 'accept'), 0);
      await _back(tester);
      expect(_at(app), '/consent');
    },
  );

  testWidgets('a tapped check-in reminder opens the day, not the notice', (
    tester,
  ) async {
    final app = _asked();
    await app.pump(tester);
    app.router.go('/dates/$dateId/today');
    await tester.pumpAndSettle();
    expect(_at(app), '/safety/date/$dateId');
    expect(find.text('Get help now'), findsOneWidget);
    // No tabs behind it: back leads to the other safety screens.
    await _back(tester);
    expect(_at(app), '/safety');
    await _back(tester);
    expect(_at(app), '/consent');
  });

  testWidgets('the rest of the app still waits for the answer', (tester) async {
    final app = _asked();
    await app.pump(tester);
    for (final path in ['/intros', '/dates', '/dates/$dateId/chat', '/you']) {
      app.router.go(path);
      await tester.pumpAndSettle();
      expect(_at(app), '/consent', reason: path);
    }
  });

  testWidgets('saying how a date went waits for the answer, and leads to it', (
    tester,
  ) async {
    final app = _asked()..now = DateTime.utc(2026, 12, 27, 18);
    app.dates.card = DateCard.fromJson({
      ...dateCardJson(),
      'step': 'feedback_due',
    });
    await app.pump(tester);
    app.router.go('/dates/$dateId/today');
    await tester.pumpAndSettle();
    await tapOn(tester, find.text('Tell us how it went'));
    expect(_at(app), '/consent');
    expect(find.text('Agree and continue'), findsOneWidget);
  });

  testWidgets('dates and everyone met can be reported or blocked', (
    tester,
  ) async {
    final app = _asked();
    await app.pump(tester);
    await tapOn(tester, find.text(_open));
    expect(_at(app), '/safety');
    expect(find.text('In danger now? Call first.'), findsOneWidget);
    expect(find.text('Your dates'), findsOneWidget);
    expect(find.text('From an event'), findsOneWidget);

    await tapOn(tester, find.text('Report or block Ravi'));
    await tapOn(tester, find.text('Made me feel unsafe'));
    await tapOn(tester, find.text('Send report'));
    expect(_count(app.safety.calls, 'report $otherId safety'), 1);
    await tapOn(tester, find.text('Done'));
    // Not sent back to tabs that are closed to them.
    expect(_at(app), '/safety');

    await tapOn(tester, find.text('Report or block Vikram'));
    await tapOn(tester, find.text('Block without reporting'));
    await tapOn(tester, find.text('Block'));
    expect(app.safety.calls, contains('block someone-else'));
  });

  testWidgets('a date opens from the list, with its report and safety tips', (
    tester,
  ) async {
    final app = _asked();
    await app.pump(tester);
    await tapOn(tester, find.text(_open));
    await tapOn(tester, find.textContaining('Corner Cafe'));
    expect(_at(app), '/safety/date/$dateId');

    await tapOn(tester, find.text('Report or block Ravi'));
    expect(find.text('Send report'), findsOneWidget);
    await tester.tap(find.byTooltip('Close'));
    await tester.pumpAndSettle();

    await tapOn(tester, find.text('Safety tips'));
    expect(find.text('Before you meet'), findsOneWidget);
    await _back(tester);
    expect(find.text('Get help now'), findsOneWidget);
  });

  testWidgets('the safety team can be written to', (tester) async {
    final app = _asked();
    await app.pump(tester);
    await tapOn(tester, find.text(_open));
    await tapOn(tester, find.text('Contact us'));
    expect(app.router.state.uri.path, '/account/contact');
    await _back(tester);
    expect(_at(app), '/safety');
  });

  testWidgets('an app too old for the notice leaves it all open too', (
    tester,
  ) async {
    final app = _asked(notice: newerNotice);
    await app.pump(tester);
    expect(find.text('Update Mila to continue'), findsOneWidget);
    await tapOn(tester, find.text('Call 112'));
    expect(app.dialler.called, ['112']);
    await tapOn(tester, find.text(_next));
    await tapOn(tester, find.text('Get help now'));
    expect(app.safety.calls, contains('checkin $dateId need_help'));
    await _back(tester);
    await tapOn(tester, find.text(_open));
    await tapOn(tester, find.text('Report or block Ravi'));
    expect(find.text('Send report'), findsOneWidget);
  });

  testWidgets('a call that does need agreement does not throw them out', (
    tester,
  ) async {
    final app = _asked();
    await app.pump(tester);
    await tapOn(tester, find.text(_next));
    ProviderScope.containerOf(tester.element(find.byType(MilaApp)))
        .read(errorBusProvider)
        .add(const RuleError('consent_required'));
    await tester.pumpAndSettle();
    expect(_at(app), '/safety/date/$dateId');
  });

  testWidgets('once agreed, the same places are the member’s own again', (
    tester,
  ) async {
    final app = _asked();
    await app.pump(tester);
    app.onboarding.current = onboardingAt('active', '/intros');
    await tapOn(tester, find.text('Run my account'));
    await tapOn(tester, find.text('Agree and continue'));
    expect(_at(app), '/intros');
    app.router.go('/safety/date/$dateId');
    await tester.pumpAndSettle();
    expect(_at(app), '/dates/$dateId/today');
    app.router.go('/safety');
    await tester.pumpAndSettle();
    expect(_at(app), '/you/help');
  });

  testWidgets('introductions refused while asked are read once agreed', (
    tester,
  ) async {
    final app = _asked();
    await app.pump(tester);
    app.intros.failWith = const RuleError('consent_required');
    final container = ProviderScope.containerOf(
      tester.element(find.byType(MilaApp)),
    );
    final held = container.listen(weekProvider, (_, _) {});
    addTearDown(held.close);
    await tester.pumpAndSettle();
    expect(container.read(weekProvider).hasError, isTrue);

    app.intros.failWith = null;
    app.onboarding.current = onboardingAt('active', '/intros');
    await tapOn(tester, find.text('Run my account'));
    await tapOn(tester, find.text('Agree and continue'));
    expect(_at(app), '/intros');
    expect(container.read(weekProvider).hasError, isFalse);
  });

  testWidgets('someone who has not joined has nothing of the kind', (
    tester,
  ) async {
    final app = appAt('phone_verified', '/consent')
      ..config.config = configWith();
    await app.pump(tester);
    expect(find.text("Your safety doesn't wait"), findsNothing);
    app.router.go('/safety');
    await tester.pumpAndSettle();
    expect(_at(app), '/consent');
  });

  group('why they are asked, and ways out', () {
    TestApp changed() => _asked()
      ..consent.changes = [
        'We now say that we keep the name on your ID.',
        'Where your data is kept: now a server in Pune.',
      ];

    testWidgets('says what changed and what waits for the answer', (
      tester,
    ) async {
      await changed().pump(tester);
      expect(find.text('Our privacy notice has changed'), findsOneWidget);
      expect(find.text('What changed'), findsOneWidget);
      expect(
        find.text('Where your data is kept: now a server in Pune.'),
        findsOneWidget,
      );
      expect(
        find.text(
          'Until you agree, your introductions, chats and events wait.',
        ),
        findsOneWidget,
      );
      expect(find.text('Your data, in plain words'), findsNothing);
    });

    testWidgets('still says it changed when the list cannot be read', (
      tester,
    ) async {
      final app = _asked()..consent.failWith = const NetworkError();
      await app.pump(tester);
      expect(
        find.text('It has changed since you last agreed.'),
        findsOneWidget,
      );
    });

    testWidgets('the account can be deleted without agreeing', (tester) async {
      final app = changed();
      await app.pump(tester);
      await tapOn(tester, find.text('Delete my account'));
      expect(_at(app), '/account/delete');
      await tester.enterText(find.byType(EditableText), 'DELETE');
      await tester.pumpAndSettle();
      await tapOn(tester, find.widgetWithText(MilaButton, 'Delete my account'));
      expect(_count(app.account.calls, 'deleteAccount'), 1);
      expect(_count(app.consent.calls, 'accept'), 0);
    });

    testWidgets('a copy of the data can be taken without agreeing', (
      tester,
    ) async {
      final app = changed();
      await app.pump(tester);
      await tapOn(tester, find.text('Download my data'));
      expect(_at(app), '/account/data');
      await tapOn(tester, find.text('Request my data'));
      expect(app.account.calls, contains('requestExport'));
      await _back(tester);
      expect(_at(app), '/consent');
    });

    testWidgets('the screen for an app too old offers the same', (
      tester,
    ) async {
      final app = _asked(notice: newerNotice)
        ..consent.changes = ['New: something.'];
      await app.pump(tester);
      expect(find.text('New: something.'), findsOneWidget);
      await tapOn(tester, find.text('Download my data'));
      expect(_at(app), '/account/data');
    });

    testWidgets('someone new is told nothing changed, and may still leave', (
      tester,
    ) async {
      final app = appAt('phone_verified', '/consent')
        ..config.config = configWith();
      await app.pump(tester);
      expect(find.text('Your data, in plain words'), findsOneWidget);
      expect(find.text('What changed'), findsNothing);
      await tapOn(tester, find.text('Delete my account'));
      expect(_at(app), '/account/delete');
    });
  });

  fitsEverywhere(
    'the notice with what changed',
    () => _asked()
      ..consent.changes = [
        'Where your data is kept: now our own server in Bengaluru, India.',
        'New: Internet connection: Cloudflare. It can read what you send us.',
      ],
  );
  fitsEverywhere('the data page', _asked, path: '/account/data');
  fitsEverywhere('the notice with its safety card', _asked);
  fitsEverywhere('the safety screen', _asked, path: '/safety');
}
