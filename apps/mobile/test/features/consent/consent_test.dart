import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mila/app/app.dart';
import 'package:mila/core/errors.dart';
import 'package:mila/core/kept.dart';
import 'package:mila/core/session.dart';
import 'package:mila/domain/consent.dart';
import 'package:mila/features/consent/application/notice.dart';
import 'package:mila/ui/mila_ui.dart';

import '../../support/app.dart';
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

TestApp _newcomer({String notice = 'v1'}) =>
    TestApp()..config.config = configWith(notice: notice);

TestApp _signedIn({String notice = 'v1'}) =>
    appAt('phone_verified', '/consent')
      ..config.config = configWith(notice: notice);

void main() {
  test('only a later notice needs a newer app', () {
    expect(noticeIsNewer('v1'), isFalse);
    expect(noticeIsNewer('v0'), isFalse);
    expect(noticeIsNewer(''), isFalse);
    expect(noticeIsNewer('v2'), isTrue);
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
      expect(pending.noticeVersion, 'v1');
      expect(pending.purposes, {
        ConsentPurpose.coreService,
        ConsentPurpose.research,
      });
    });

    testWidgets('a notice this build does not have asks for an update', (
      tester,
    ) async {
      final app = _newcomer(notice: 'v2');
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

    testWidgets('records the choice and moves on', (tester) async {
      final app = _signedIn();
      await app.pump(tester);
      await tapOn(tester, find.text('Run my account'));
      app.onboarding.current = onboardingAt('phone_verified', '/join');
      await tapOn(tester, find.text('Agree and continue'));
      expect(app.consent.calls, contains('accept v1 core_service'));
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
      expect(app.consent.calls, contains('accept v1 marketing,core_service'));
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
  fitsEverywhere('the update notice', () => _signedIn(notice: 'v2'));
}
