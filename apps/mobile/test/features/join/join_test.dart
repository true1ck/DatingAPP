import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mila/app/app.dart';
import 'package:mila/core/errors.dart';
import 'package:mila/core/session.dart';
import 'package:mila/domain/config.dart';
import 'package:mila/domain/join.dart';
import 'package:mila/domain/profile.dart';
import 'package:mila/features/join/presentation/waitlist_view.dart';
import 'package:mila/ui/mila_ui.dart';

import '../../support/app.dart';
import '../../support/json.dart';
import '../onboarding_support.dart';

ProviderContainer _providers(WidgetTester tester) =>
    ProviderScope.containerOf(tester.element(find.byType(MilaApp)));

Finder _button(String label) => find.widgetWithText(MilaButton, label);

WaitlistEntry _entry(
  String band, {
  String gender = 'woman',
  bool admitted = false,
}) => WaitlistEntry.fromJson({
  'city_code': 'pune',
  'gender': gender,
  'position_band': band,
  'joined_at': '2026-12-01T10:00:00+00:00',
  'admitted': admitted,
});

TestApp _waiting() => appAt('phone_verified', '/join');

void main() {
  group('signed out, with a code', () {
    Future<TestApp> open(WidgetTester tester, {String path = '/join'}) async {
      final app = TestApp();
      app.config.config = configWith();
      app.join.codeInfo = CodeInfo.fromJson(const {
        'kind': 'invite',
        'city_code': 'pune',
      });
      await app.pump(tester);
      await goTo(tester, app, path);
      return app;
    }

    testWidgets('a good code is carried into consent', (tester) async {
      final app = await open(tester);
      await tester.enterText(find.byType(TextField), 'ab cd 12');
      await tapOn(tester, _button('Check code'));
      expect(app.join.calls, ['checkCode ABCD12']);
      expect(find.text("You're in with an invite to Pune."), findsOneWidget);

      await tapOn(tester, _button('Continue'));
      expect(app.location, '/consent');
      expect(_providers(tester).read(pendingSignupProvider).code, 'ABCD12');
    });

    testWidgets('a link checks its code by itself', (tester) async {
      final app = await open(tester, path: '/join?code=LINK1');
      expect(app.join.calls, ['checkCode LINK1']);
      expect(find.text("You're in with an invite to Pune."), findsOneWidget);
    });

    testWidgets('typing again takes the old answer away', (tester) async {
      await open(tester, path: '/join?code=LINK1');
      await tester.enterText(find.byType(TextField), 'LINK2');
      await tester.pumpAndSettle();
      expect(find.text("You're in with an invite to Pune."), findsNothing);
      expect(_button('Check code'), findsOneWidget);
    });

    testWidgets('says what is wrong with a code', (tester) async {
      final app = await open(tester);
      await tapOn(tester, _button('Check code'));
      expect(find.text('Enter your code.'), findsOneWidget);
      expect(app.join.calls, isEmpty);

      app.join.failWith = const RuleError('code_used');
      await tester.enterText(find.byType(TextField), 'OLD');
      await tapOn(tester, _button('Check code'));
      expect(find.text('That code has already been used.'), findsOneWidget);
    });

    testWidgets('a closed city points to the waitlist', (tester) async {
      final app = await open(tester);
      app.join.failWith = const RuleError('city_closed');
      await tester.enterText(find.byType(TextField), 'SOON');
      await tapOn(tester, _button('Check code'));
      expect(find.text("Mila isn't open in that city yet."), findsOneWidget);

      await tapOn(tester, _button('Join the waitlist'));
      expect(app.location, '/consent');
      expect(_providers(tester).read(pendingSignupProvider).code, isNull);
    });

    testWidgets('offline says so and can be tried again', (tester) async {
      final app = await open(tester);
      app.join.failWith = const NetworkError();
      await tester.enterText(find.byType(TextField), 'ABCD12');
      await tapOn(tester, _button('Check code'));
      expect(find.textContaining('connection'), findsWidgets);
      app.join.failWith = null;
      await tapOn(tester, _button('Check code'));
      expect(find.text("You're in with an invite to Pune."), findsOneWidget);
    });
  });

  group('signed in and not let in yet', () {
    testWidgets('joins the list and learns roughly how long', (tester) async {
      final app = _waiting();
      app.join.joined = WaitlistJoin.fromJson(const {
        'position_band': 'weeks',
        'admitted': false,
      });
      await app.pump(tester);
      expect(app.location, '/join');
      expect(
        tester.widget<MilaButton>(_button('Join the waitlist')).onPressed,
        isNull,
      );

      await tapOn(tester, find.text('Pune'));
      await tapOn(tester, find.text('Woman'));
      app.join.entry = _entry('weeks');
      await tapOn(tester, _button('Join the waitlist'));
      expect(app.join.calls, contains('joinWaitlist pune woman'));
      expect(find.text('A few weeks'), findsOneWidget);
      expect(find.text("You're on the list for Pune"), findsOneWidget);
    });

    testWidgets('being let in at once leads on to verification', (
      tester,
    ) async {
      final app = _waiting();
      app.join.joined = WaitlistJoin.fromJson(const {
        'position_band': 'soon',
        'admitted': true,
      });
      await app.pump(tester);
      await tapOn(tester, find.text('Pune'));
      await tapOn(tester, find.text('Man'));
      await tapOn(tester, _button('Join the waitlist'));
      expect(find.text("You're in."), findsOneWidget);
      expect(app.haptics.felt, contains('success'));

      app.onboarding.current = onboardingAt(
        'phone_verified',
        '/onboarding/verify',
      );
      await tapOn(tester, _button('Continue'));
      expect(app.location, '/onboarding/verify');
    });

    testWidgets('an invite skips the line', (tester) async {
      final app = _waiting()..join.entry = _entry('later');
      await app.pump(tester);
      expect(find.text('Later'), findsOneWidget);
      await tester.enterText(find.byType(TextField), 'friend1');
      await tester.pumpAndSettle();
      app.onboarding.current = onboardingAt(
        'phone_verified',
        '/onboarding/verify',
      );
      await tapOn(tester, _button('Use code'));
      expect(app.join.calls, contains('redeemCode FRIEND1'));
      expect(app.location, '/onboarding/verify');
    });

    testWidgets('being let in shows without a reload', (tester) async {
      final app = _waiting()..join.entry = _entry('weeks');
      await app.pump(tester);
      expect(find.text('A few weeks'), findsOneWidget);

      app.join.entry = WaitlistEntry.fromJson(const {
        'city_code': 'pune',
        'gender': 'woman',
        'position_band': 'soon',
        'joined_at': '2026-12-01T10:00:00+00:00',
        'admitted': true,
      });
      await tester.pump(waitlistPollEvery);
      await tester.pumpAndSettle();
      expect(find.text("You're in."), findsOneWidget);
    });

    testWidgets('does not ask for its place while out of sight', (
      tester,
    ) async {
      final app = _waiting()..join.entry = _entry('weeks');
      await app.pump(tester);
      int asked() => app.join.calls.where((c) => c == 'waitlist').length;
      [
        AppLifecycleState.inactive,
        AppLifecycleState.hidden,
      ].forEach(tester.binding.handleAppLifecycleStateChanged);
      final before = asked();
      await tester.pump(waitlistPollEvery * 3);
      expect(asked(), before);

      [
        AppLifecycleState.inactive,
        AppLifecycleState.resumed,
      ].forEach(tester.binding.handleAppLifecycleStateChanged);
      await tester.pumpAndSettle();
      final back = asked();
      await tester.pump(waitlistPollEvery);
      await tester.pumpAndSettle();
      expect(asked(), greaterThan(back));
    });

    testWidgets('a bad invite stays with its reason', (tester) async {
      final app = _waiting()..join.entry = _entry('soon');
      await app.pump(tester);
      app.join.failWith = const RuleError('code_expired');
      await tester.enterText(find.byType(TextField), 'OLD');
      await tester.pumpAndSettle();
      await tapOn(tester, _button('Use code'));
      expect(find.text('That code has expired.'), findsOneWidget);
      expect(app.location, '/join');
    });

    testWidgets('says why the code from before sign-in was not used', (
      tester,
    ) async {
      final app = _waiting();
      await app.pump(tester);
      _providers(tester)
          .read(signupErrorProvider.notifier)
          .report(const RuleError('code_used'));
      await tester.pumpAndSettle();
      expect(
        find.text(
          "Your invite code wasn't used. That code has already been used.",
        ),
        findsOneWidget,
      );
    });

    testWidgets('offers help, the policy and deleting the account', (
      tester,
    ) async {
      final app = _waiting()..join.entry = _entry('soon');
      await app.pump(tester);
      expect(find.text('Privacy policy'), findsOneWidget);
      expect(find.text('Delete my account'), findsOneWidget);
      await tapOn(tester, find.text('Contact us'));
      expect(app.router.state.uri.path, '/account/contact');
    });

    testWidgets('a city that has not opened is not shown as a queue', (
      tester,
    ) async {
      final app = _waiting();
      app.config.cityList = [
        City.fromJson(const {'code': 'pune', 'name': 'Pune', 'is_open': false}),
      ];
      await app.pump(tester);
      await tapOn(tester, find.text('Pune'));
      expect(
        find.textContaining("Mila hasn't opened in Pune yet."),
        findsOneWidget,
      );

      app.join.entry = _entry('later');
      app.join.joined = WaitlistJoin.fromJson(const {
        'position_band': 'later',
        'admitted': false,
      });
      await tapOn(tester, find.text('Woman'));
      await tapOn(tester, _button('Join the waitlist'));
      expect(find.text('Not open yet'), findsOneWidget);
      expect(find.text('Later'), findsNothing);
      expect(find.textContaining('a few at a time'), findsNothing);
      expect(find.textContaining('skips the line'), findsNothing);
    });

    testWidgets('a code for another city is used only if they live there', (
      tester,
    ) async {
      final app = _waiting()..join.entry = _entry('later');
      app.join.otherCity = const RuleError(
        'other_city',
        message: "Mila isn't open in Pune yet. This code is for Bengaluru.",
      );
      await app.pump(tester);
      await tester.enterText(find.byType(TextField), 'friend1');
      await tester.pumpAndSettle();
      await tapOn(tester, _button('Use code'));
      expect(
        find.textContaining('This code is for Bengaluru.'),
        findsOneWidget,
      );
      await tapOn(tester, find.text('Not now'));
      expect(app.join.calls.where((c) => c.startsWith('redeemCode')), [
        'redeemCode FRIEND1',
      ]);
      expect(app.location, '/join');

      app.onboarding.current = onboardingAt(
        'phone_verified',
        '/onboarding/verify',
      );
      await tapOn(tester, _button('Use code'));
      await tapOn(tester, find.text('I live there'));
      expect(app.join.calls, contains('redeemCode FRIEND1 move'));
      expect(app.location, '/onboarding/verify');
    });

    testWidgets('news about events is a choice of its own', (tester) async {
      final app = _waiting()..join.entry = _entry('soon');
      await app.pump(tester);
      await tapOn(tester, find.text('News and offers'));
      expect(app.consent.calls, contains('setConsent marketing true'));
      expect(tester.widget<SwitchRow>(find.byType(SwitchRow)).value, isTrue);

      // A change the server didn't take is undone.
      app.consent.failWith = const NetworkError();
      await tapOn(tester, find.text('News and offers'));
      expect(tester.widget<SwitchRow>(find.byType(SwitchRow)).value, isTrue);
    });

    testWidgets('a man put back in line after his check is told so', (
      tester,
    ) async {
      // Let straight in as a woman, checked, then corrected: the basics done,
      // the server sends him to wait his turn.
      final app = appAt('id_verified', '/onboarding/basics')
        ..join.entry = _entry('soon', gender: 'man');
      OwnProfile his({String? intent}) => OwnProfile.fromJson(
        profileJson(state: 'id_verified', gender: 'man', intent: intent),
      );
      app.profile.profile = his();
      app.onboarding.onUpdate = (_) {
        app.profile.profile = his(intent: 'serious');
        app.onboarding.current = onboardingAt('id_verified', '/join');
      };
      await app.pump(tester);
      expect(app.location, '/onboarding/basics/4');
      await tapOn(tester, find.text('Something serious'));
      await tapOn(tester, find.text('Next'));
      expect(app.location, '/join');
      final told = find.textContaining("You've passed your identity check");
      expect(told, findsOneWidget);
      expect(find.text('Soon'), findsOneWidget);
      expect(find.textContaining('selfie'), findsNothing);

      // The steps after the basics wait with him.
      await goTo(tester, app, '/onboarding/interview/1');
      expect(app.location, '/join');
    });

    testWidgets('and is not asked to verify again when his turn comes', (
      tester,
    ) async {
      final app = appAt('interview_done', '/join')
        ..join.entry = _entry('soon', gender: 'man', admitted: true);
      await app.pump(tester);
      expect(find.text("You're in."), findsOneWidget);
      expect(
        find.textContaining('carry on where you left off'),
        findsOneWidget,
      );
      expect(find.textContaining('selfie'), findsNothing);

      app.onboarding.current = onboardingAt(
        'interview_done',
        '/onboarding/profile',
      );
      await tapOn(tester, _button('Continue'));
      expect(app.location, '/onboarding/profile');
    });

    testWidgets('a failed load can be retried', (tester) async {
      final app = _waiting()..join.failWith = const ServerError();
      await app.pump(tester);
      expect(find.byType(ErrorBlock), findsOneWidget);
      app.join
        ..failWith = null
        ..entry = _entry('soon');
      await tapOn(tester, find.text('Try again'));
      expect(find.text('Soon'), findsOneWidget);
    });

    testWidgets('signing out goes back to the start', (tester) async {
      final app = _waiting()..join.entry = _entry('soon');
      await app.pump(tester);
      await tapOn(tester, _button('Sign out'));
      expect(app.location, '/welcome');
      expect(app.auth.calls, contains('signOut'));
    });
  });

  fitsEverywhere(
    'the code check',
    () => TestApp()
      ..join.codeInfo = CodeInfo.fromJson(const {
        'kind': 'invite',
        'city_code': 'pune',
      }),
    path: '/join?code=ABCD12',
  );
  fitsEverywhere('the waitlist form', _waiting);
  fitsEverywhere(
    'a place in line',
    () => _waiting()..join.entry = _entry('soon'),
  );
}
