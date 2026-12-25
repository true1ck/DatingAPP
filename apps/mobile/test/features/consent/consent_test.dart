import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mila/app/app.dart';
import 'package:mila/core/config.dart';
import 'package:mila/core/env.dart';
import 'package:mila/core/errors.dart';
import 'package:mila/core/kept.dart';
import 'package:mila/core/session.dart';
import 'package:mila/domain/consent.dart';
import 'package:mila/features/consent/application/notice.dart';
import 'package:mila/ui/mila_ui.dart';

import '../../support/app.dart';
import '../../support/json.dart';
import '../onboarding_support.dart';

ProviderContainer _providers(WidgetTester tester) =>
    ProviderScope.containerOf(tester.element(find.byType(MilaApp)));

bool _canAgree(WidgetTester tester) =>
    tester
        .widget<MilaButton>(
          find.widgetWithText(MilaButton, 'Agree and continue'),
        )
        .onPressed !=
    null;

TestApp _newcomer({String notice = shownNoticeVersion}) =>
    TestApp()..config.config = configWith(notice: notice);

TestApp _signedIn({String notice = shownNoticeVersion}) =>
    appAt('phone_verified', '/consent')
      ..config.config = configWith(notice: notice);

void main() {
  test('only later words need a newer app', () {
    expect(noticeIsNewer(shownNoticeVersion), isFalse);
    expect(noticeIsNewer('v1'), isFalse);
    expect(noticeIsNewer(''), isFalse);
    expect(noticeIsNewer(newerNotice), isTrue);
  });

  group('who helps, and where the data is', () {
    Future<TestApp> notice(
      WidgetTester tester, {
      Map<String, Object?> handling = const {},
      Env? env,
    }) async {
      final app = _newcomer()..config.config = configWith(handling: handling);
      if (env != null) app.env = env;
      await app.pump(tester);
      await goTo(tester, app, '/consent');
      return app;
    }

    testWidgets('is what the host and the server say, not the build', (
      tester,
    ) async {
      await notice(tester);
      expect(
        find.text('Hosting: our own server in Bengaluru, India.'),
        findsOneWidget,
      );
      expect(find.text('Identity checks: our own staff.'), findsOneWidget);
      expect(find.text('SMS codes and messages: MSG91.'), findsOneWidget);
      for (final word in ['Mumbai', 'Supabase', 'OpenAI', 'Sentry']) {
        expect(find.textContaining(word), findsNothing, reason: word);
      }
    });

    testWidgets('says what is kept from the ID, and what the café is told', (
      tester,
    ) async {
      await notice(tester);
      expect(
        find.textContaining('We keep the name on your ID, your date of birth'),
        findsOneWidget,
      );
      expect(
        find.textContaining('café you book is told both first names'),
        findsOneWidget,
      );
    });

    testWidgets('says so where nothing has been named', (tester) async {
      await notice(
        tester,
        handling: const {'hosting': '', 'identity': '', 'photo': ' '},
      );
      expect(
        find.text('Hosting: where your data is kept has not been named yet.'),
        findsOneWidget,
      );
      expect(
        find.text('Identity checks: who does them has not been named yet.'),
        findsOneWidget,
      );
      expect(
        find.text('Photo checks: who does them has not been named yet.'),
        findsOneWidget,
      );
    });

    testWidgets('adds what only this build sends elsewhere', (tester) async {
      await notice(
        tester,
        env: const Env(
          name: 'dev',
          supabaseUrl: 'http://localhost',
          supabaseKey: 'publishable',
          sentryDsn: 'https://key@errors.test/1',
          posthogKey: 'phc',
          posthogHost: 'https://events.test',
          firebaseProjectId: 'mila',
          firebaseSenderId: '1',
        ),
      );
      expect(find.textContaining('Error reports: Sentry'), findsOneWidget);
      expect(find.textContaining('PostHog'), findsOneWidget);
      expect(find.textContaining('Google (Firebase)'), findsOneWidget);
    });

    testWidgets('names a company once', (tester) async {
      await notice(
        tester,
        handling: const {
          'others': ['Error reports: Sentry, outside India.'],
        },
        env: const Env(
          name: 'dev',
          supabaseUrl: 'http://localhost',
          supabaseKey: 'publishable',
          sentryDsn: 'https://key@errors.test/1',
        ),
      );
      expect(find.textContaining('Sentry'), findsOneWidget);
    });

    testWidgets('keeps data for as long as the settings say', (tester) async {
      await notice(
        tester,
        handling: const {'delete_days': 14, 'inactive_months': 6},
      );
      expect(find.textContaining('erased after 14 days'), findsOneWidget);
      expect(find.textContaining('After 6 months'), findsOneWidget);
    });
  });

  group('before signing in', () {
    testWidgets('nothing is on, and the account one is required', (
      tester,
    ) async {
      final app = _newcomer();
      await app.pump(tester);
      await goTo(tester, app, '/consent');
      for (final row in tester.widgetList<SwitchRow>(find.byType(SwitchRow))) {
        expect(row.value, isFalse, reason: row.title);
      }
      expect(_canAgree(tester), isFalse);
      await tapOn(tester, find.text('Analytics'));
      expect(_canAgree(tester), isFalse);
      await tapOn(tester, find.text('Run my account'));
      expect(_canAgree(tester), isTrue);
    });

    testWidgets('the choice is kept for after the code, not sent', (
      tester,
    ) async {
      final app = _newcomer();
      await app.pump(tester);
      await goTo(tester, app, '/consent');
      await tapOn(tester, find.text('Run my account'));
      await tapOn(tester, find.text('Research'));
      await tapOn(tester, find.text('Agree and continue'));
      expect(app.location, '/auth/phone');
      expect(app.consent.calls, isEmpty);
      final pending = _providers(tester).read(pendingSignupProvider);
      expect(pending.noticeVersion, shownNoticeVersion);
      expect(pending.purposes, {
        ConsentPurpose.coreService,
        ConsentPurpose.research,
      });
    });

    testWidgets('a notice this build does not have asks for an update', (
      tester,
    ) async {
      final app = _newcomer(notice: newerNotice);
      await app.pump(tester);
      await goTo(tester, app, '/consent');
      expect(find.text('Update Mila to continue'), findsOneWidget);
      expect(find.text('Agree and continue'), findsNothing);

      app.config.config = configWith();
      await tapOn(tester, find.text('Check again'));
      expect(find.text('Agree and continue'), findsOneWidget);
    });
  });

  testWidgets('says what the greyed button is waiting for, and leads there', (
    tester,
  ) async {
    final app = _newcomer();
    await app.pump(tester);
    await goTo(tester, app, '/consent');
    final hint = find.text('To continue, turn on \u201cRun my account\u201d.');
    final core = find.text('Run my account');
    final below = tester.getTopLeft(core).dy;

    await tester.tap(hint);
    await tester.pumpAndSettle();
    // Brought up into the middle of the window.
    expect(tester.getTopLeft(core).dy, lessThan(below));
    await tester.tap(core);
    await tester.pumpAndSettle();
    expect(hint, findsNothing);
    expect(_canAgree(tester), isTrue);
  });

  group('signed in', () {
    testWidgets('an invite given before the account is used once agreed', (
      tester,
    ) async {
      final app = _signedIn();
      app.secure.values[pendingSignupKey] = jsonEncode({
        'notice': null,
        'purposes': <String>[],
        'code': 'QAMA2345',
        'at': app.now.toIso8601String(),
      });
      // Not yet: nothing can be redeemed before consent.
      app.join.failWith = const RuleError('consent_required');
      await app.pump(tester);
      expect(app.location, '/consent');
      app.join.failWith = null;
      await tapOn(tester, find.text('Run my account'));
      app.onboarding.current = onboardingAt('phone_verified', '/join');
      await tapOn(tester, find.text('Agree and continue'));
      expect(
        app.join.calls.where((call) => call == 'redeemCode QAMA2345'),
        hasLength(2),
      );
      expect(app.secure.values, isNot(contains(pendingSignupKey)));
    });

    testWidgets('asked again about the same words, agrees to the new round', (
      tester,
    ) async {
      final app = _signedIn()
        ..config.config = PublicConfig.fromJson({
          ...configJson(),
          'consent_notice_version': 'v7',
        });
      await app.pump(tester);
      expect(find.text('Update Mila to continue'), findsNothing);
      await tapOn(tester, find.text('Run my account'));
      await tapOn(tester, find.text('Agree and continue'));
      expect(app.consent.calls, contains('accept v7 core_service'));
    });

    testWidgets('records the choice and moves on', (tester) async {
      final app = _signedIn();
      await app.pump(tester);
      await tapOn(tester, find.text('Run my account'));
      app.onboarding.current = onboardingAt('phone_verified', '/join');
      await tapOn(tester, find.text('Agree and continue'));
      expect(
        app.consent.calls,
        contains('accept $shownNoticeVersion core_service'),
      );
      expect(app.location, '/join');
    });

    testWidgets('keeps what was switched on before', (tester) async {
      final app = _signedIn()
        ..consent.records = [
          ConsentRecord.fromJson(const {
            'purpose': 'marketing',
            'notice_version': 'v0',
            'granted': true,
            'at': '2026-01-01T00:00:00+00:00',
          }),
        ];
      await app.pump(tester);
      await tapOn(tester, find.text('Run my account'));
      await tapOn(tester, find.text('Agree and continue'));
      expect(
        app.consent.calls,
        contains('accept $shownNoticeVersion marketing,core_service'),
      );
    });

    testWidgets('a failure stays on the screen', (tester) async {
      final app = _signedIn();
      await app.pump(tester);
      await tapOn(tester, find.text('Run my account'));
      app.consent.failWith = const NetworkError();
      await tapOn(tester, find.text('Agree and continue'));
      expect(app.location, '/consent');
      expect(find.textContaining('connection'), findsOneWidget);
    });

    testWidgets('can sign out instead', (tester) async {
      final app = _signedIn();
      await app.pump(tester);
      await tapOn(tester, find.text('Sign out'));
      expect(app.location, '/welcome');
    });

    testWidgets('the full notice opens over it', (tester) async {
      final app = _signedIn();
      await app.pump(tester);
      await tapOn(tester, find.text('Read the full notice'));
      expect(app.router.state.uri.path, '/legal/privacy');
    });
  });

  fitsEverywhere('the notice', _signedIn);
  fitsEverywhere('the update notice', () => _signedIn(notice: newerNotice));
}
