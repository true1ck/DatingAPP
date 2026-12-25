import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mila/core/errors.dart';
import 'package:mila/core/platform/platform.dart';
import 'package:mila/domain/verification.dart';
import 'package:mila/features/verification/presentation/verify_screen.dart';
import 'package:mila/ui/mila_ui.dart';

import '../../support/app.dart';
import '../../support/json.dart';
import '../onboarding_support.dart';

/// A one pixel PNG, standing in for what the camera took.
final Uint8List _photo = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNkYPhfDwAChwGA'
  '60e6kgAAAABJRU5ErkJggg==',
);

const _verify = '/onboarding/verify';
const _selfie = '/onboarding/verify/selfie';

VerificationState _state(Map<String, Object?> changes) =>
    VerificationState.fromJson({...verificationJson(), ...changes});

VerificationSession _session({
  String provider = 'manual',
  String ref = 'ref-1',
  String? digilocker,
}) => VerificationSession.fromJson({
  'provider': provider,
  'session_token': 'token',
  'sdk_config': {
    'ref': ref,
    'steps': ['selfie', 'call'],
    'digilocker_url': digilocker,
  },
});

TestApp _app([Map<String, Object?> status = const {}]) =>
    appAt('phone_verified', _verify)
      ..config.config = configWith()
      ..selfie.photo = _photo
      ..verification.session = _session()
      ..verification.state = _state({
        'status': 'none',
        'provider': null,
        'step': 'start',
        'attempts_today': 0,
        'attempts_left': 3,
        ...status,
      });

int _count(TestApp app, String call) =>
    app.verification.calls.where((c) => c.startsWith(call)).length;

bool _enabled(WidgetTester tester, String label) =>
    tester
        .widget<MilaButton>(find.widgetWithText(MilaButton, label))
        .onPressed !=
    null;

void main() {
  group('by hand: a selfie, then a call', () {
    testWidgets('offers help, the policy and deleting the account', (
      tester,
    ) async {
      final app = _app();
      await app.pump(tester);
      expect(find.text('Contact us'), findsOneWidget);
      expect(find.text('Privacy policy'), findsOneWidget);
      await tapOn(tester, find.text('Delete my account'));
      expect(app.router.state.uri.path, '/account/delete');
    });

    testWidgets('says the name on the ID is kept', (tester) async {
      final app = _app(const {'status': 'pending', 'step': 'call'});
      await app.pump(tester);
      expect(
        find.textContaining('we keep the name on it, your date of birth'),
        findsOneWidget,
      );
    });

    testWidgets('a try is only used once there is a photo', (tester) async {
      final app = _app();
      await app.pump(tester);
      expect(app.location, _verify);
      expect(find.text("Verify it's you"), findsOneWidget);
      expect(find.text('Short video call'), findsOneWidget);

      await tapOn(tester, find.text('Take a selfie'));
      expect(app.location, _selfie);
      await tapOn(tester, find.text('Open camera'));
      expect(
        find.text('Is your whole face clear and well lit?'),
        findsOneWidget,
      );
      expect(_count(app, 'start'), 0);

      app.verification.state = _state(const {});
      await tapOn(tester, find.text('Use this photo'));
      expect(_count(app, 'start'), 1);
      expect(_count(app, 'submitSelfie ref-1'), 1);
      expect(app.location, _verify);
      expect(find.text("We'll ring you"), findsWidgets);
      expect(app.haptics.felt, contains('success'));
    });

    testWidgets('asks for notifications while the call is awaited', (
      tester,
    ) async {
      final app = _app(const {'status': 'pending', 'step': 'call'})
        ..push.status = PushPermission.notAsked;
      await app.pump(tester);
      expect(find.text('Allow notifications'), findsOneWidget);

      app.push.status = PushPermission.granted;
      await tapOn(tester, find.text('Allow notifications'));
      expect(find.text('Allow notifications'), findsNothing);
    });

    testWidgets('updates can be read while the call is awaited', (
      tester,
    ) async {
      final app = _app(const {'status': 'pending', 'step': 'call'});
      await app.pump(tester);
      await tapOn(tester, find.text('Updates'));
      expect(find.text('Nothing yet.'), findsOneWidget);
      await tapOn(tester, find.byTooltip('Back'));
      expect(find.text("We'll ring you"), findsWidgets);

      // A push or an older link names the members' address for the same list.
      app.router.go('/you/updates');
      await tester.pumpAndSettle();
      expect(app.location, '/updates');
      await tapOn(tester, find.byTooltip('Back'));
      expect(app.location, _verify);
    });

    testWidgets('says when the call will come, and can check again', (
      tester,
    ) async {
      final app = _app(const {'status': 'pending', 'step': 'call'});
      await app.pump(tester);
      expect(
        find.textContaining('between 10:00 AM and 8:00 PM'),
        findsOneWidget,
      );
      // How long, who is calling, and what to do at a bad moment.
      for (final said in [
        'usually within a day',
        "says they're from Mila",
        "we'll try again",
      ]) {
        expect(find.textContaining(said), findsOneWidget);
      }
      final before = _count(app, 'status');
      await tapOn(tester, find.text('Check again'));
      expect(_count(app, 'status'), greaterThan(before));
    });

    testWidgets('no face in the picture asks for another', (tester) async {
      final app = _app()
        ..verification.selfieErrors.add(const RuleError('no_face'));
      await app.pump(tester);
      await goTo(tester, app, _selfie);
      await tapOn(tester, find.text('Open camera'));
      await tapOn(tester, find.text('Use this photo'));
      expect(
        find.text(
          "We couldn't find your face. Face the light and take it again.",
        ),
        findsOneWidget,
      );
      expect(find.text('Open camera'), findsOneWidget);
      expect(app.location, _selfie);

      // The same attempt takes the next photo.
      await tapOn(tester, find.text('Open camera'));
      await tapOn(tester, find.text('Use this photo'));
      expect(_count(app, 'start'), 1);
      expect(app.location, _verify);
    });

    testWidgets('an attempt the server forgot is made again, once', (
      tester,
    ) async {
      final app = _app()
        ..verification.selfieErrors.add(const RuleError('not_found'));
      await app.pump(tester);
      await goTo(tester, app, _selfie);
      await tapOn(tester, find.text('Open camera'));
      await tapOn(tester, find.text('Use this photo'));
      expect(_count(app, 'start'), 2);
      expect(_count(app, 'submitSelfie'), 2);
      expect(app.location, _verify);
    });

    testWidgets('offline keeps the photo to send again', (tester) async {
      final app = _app()..verification.selfieErrors.add(const NetworkError());
      await app.pump(tester);
      await goTo(tester, app, _selfie);
      await tapOn(tester, find.text('Open camera'));
      await tapOn(tester, find.text('Use this photo'));
      expect(app.location, _selfie);
      expect(find.textContaining('connection'), findsOneWidget);
      await tapOn(tester, find.text('Use this photo'));
      expect(_count(app, 'start'), 1);
      expect(app.location, _verify);
    });

    testWidgets('a blocked camera says what to do', (tester) async {
      final app = _app()..selfie.error = const CameraUnavailable();
      await app.pump(tester);
      await goTo(tester, app, _selfie);
      await tapOn(tester, find.text('Open camera'));
      expect(find.textContaining('Allow camera access'), findsOneWidget);
    });

    testWidgets('backing out of the camera changes nothing', (tester) async {
      final app = _app()..selfie.photo = null;
      await app.pump(tester);
      await goTo(tester, app, _selfie);
      await tapOn(tester, find.text('Open camera'));
      expect(find.text('Open camera'), findsOneWidget);
      expect(find.text('Use this photo'), findsNothing);
    });

    testWidgets('a failed check says why and how many tries are left', (
      tester,
    ) async {
      final app = _app(const {
        'status': 'failed',
        'failure_reason': 'face_mismatch',
        'attempts_left': 2,
      });
      await app.pump(tester);
      expect(
        find.text(
          "The selfie didn't match your ID. You have 2 more tries today.",
        ),
        findsOneWidget,
      );
      expect(_enabled(tester, 'Try again'), isTrue);
    });

    // 'start' is what the server answers; 'done' is what it once did.
    for (final step in ['start', 'done']) {
      testWidgets('a failed check is never called a pass (step $step)', (
        tester,
      ) async {
        final app = _app({
          'status': 'failed',
          'step': step,
          'failure_reason': 'face_mismatch',
          'attempts_left': 2,
        });
        await app.pump(tester);
        expect(find.text("The check didn't pass"), findsOneWidget);
        expect(find.textContaining("You're verified"), findsNothing);
        expect(find.text('Continue'), findsNothing);
        await tapOn(tester, find.text('Try again'));
        expect(app.location, _selfie);
      });
    }

    testWidgets('someone under age is offered no other try', (tester) async {
      final app = _app(const {
        'status': 'failed',
        'step': 'done',
        'failure_reason': 'underage',
      });
      await app.pump(tester);
      expect(find.text("The check didn't pass"), findsOneWidget);
      expect(find.textContaining("You're verified"), findsNothing);
      expect(find.textContaining('more tries'), findsNothing);
      expect(find.text('Try again'), findsNothing);
      expect(find.text('Continue'), findsNothing);
    });

    testWidgets('with no tries left, waits for tomorrow', (tester) async {
      final app = _app(const {'attempts_left': 0});
      await app.pump(tester);
      expect(
        find.text("You've used today's tries. Come back tomorrow."),
        findsOneWidget,
      );
      expect(_enabled(tester, 'Take a selfie'), isFalse);
    });

    testWidgets('a failed read can be retried', (tester) async {
      final app = _app()..verification.failWith = const ServerError();
      await app.pump(tester);
      expect(find.byType(ErrorBlock), findsOneWidget);
      app.verification.failWith = null;
      await tapOn(tester, find.text('Try again'));
      expect(find.text('Take a selfie'), findsOneWidget);
    });

    testWidgets('explains why, and can sign out', (tester) async {
      final app = _app();
      await app.pump(tester);
      expect(find.textContaining('help@site.test'), findsOneWidget);
      await tapOn(tester, find.text('Why we check'));
      expect(find.textContaining('under-21s'), findsOneWidget);
      await tester.tapAt(const Offset(10, 10));
      await tester.pumpAndSettle();
      await tapOn(tester, find.text('Sign out'));
      expect(app.location, '/welcome');
    });
  });

  group('while the call is awaited', () {
    const waiting = {'status': 'pending', 'step': 'call'};

    testWidgets('moves on by itself once staff pass the check', (tester) async {
      final app = _app(waiting);
      await app.pump(tester);
      expect(find.text("We'll ring you"), findsWidgets);
      // A call can take a day: it does not give up after a minute.
      for (var i = 0; i < 6; i++) {
        await tester.pump(callPollEvery);
        await tester.pumpAndSettle();
      }
      app
        ..verification.state = _state(const {
          'status': 'passed',
          'step': 'done',
        })
        ..onboarding.current = onboardingAt(
          'id_verified',
          '/onboarding/basics',
        );
      await tester.pump(callPollEvery);
      await tester.pumpAndSettle();
      expect(app.location, startsWith('/onboarding/basics'));
    });

    testWidgets('does not ask while the screen is out of view', (tester) async {
      final app = _app(waiting);
      await app.pump(tester);
      [
        AppLifecycleState.inactive,
        AppLifecycleState.hidden,
      ].forEach(tester.binding.handleAppLifecycleStateChanged);
      final before = _count(app, 'status');
      await tester.pump(callPollEvery * 3);
      expect(_count(app, 'status'), before);

      // Back in view, and not yet given the keyboard: it asks again.
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      await tester.pump(callPollEvery);
      await tester.pumpAndSettle();
      expect(_count(app, 'status'), greaterThan(before));
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    });
  });

  group('while the result is worked out', () {
    const checking = {'status': 'pending', 'step': 'checking'};

    testWidgets('asks every few seconds and moves on when passed', (
      tester,
    ) async {
      final app = _app(checking);
      await app.pump(tester);
      expect(find.text('Checking your details'), findsOneWidget);
      final before = _count(app, 'status');
      await tester.pump(pollEvery);
      await tester.pumpAndSettle();
      expect(_count(app, 'status'), before + 1);

      app
        ..verification.state = _state(const {'step': 'done'})
        ..onboarding.current = onboardingAt(
          'id_verified',
          '/onboarding/basics',
        );
      await tester.pump(pollEvery);
      await tester.pumpAndSettle();
      expect(app.location, startsWith('/onboarding/basics'));
    });

    testWidgets('gives up after a minute and says so', (tester) async {
      final app = _app(checking);
      await app.pump(tester);
      for (var i = 0; i < 20; i++) {
        await tester.pump(pollEvery);
        await tester.pumpAndSettle();
      }
      expect(find.textContaining('taking longer than usual'), findsOneWidget);
      final settled = _count(app, 'status');
      await tester.pump(const Duration(seconds: 30));
      expect(_count(app, 'status'), settled);
    });

    testWidgets('does not ask while the app is in the background', (
      tester,
    ) async {
      final app = _app(checking);
      await app.pump(tester);
      [
        AppLifecycleState.inactive,
        AppLifecycleState.hidden,
        AppLifecycleState.paused,
      ].forEach(tester.binding.handleAppLifecycleStateChanged);
      final before = _count(app, 'status');
      await tester.pump(const Duration(seconds: 12));
      expect(_count(app, 'status'), before);

      [
        AppLifecycleState.hidden,
        AppLifecycleState.inactive,
        AppLifecycleState.resumed,
      ].forEach(tester.binding.handleAppLifecycleStateChanged);
      await tester.pumpAndSettle();
      expect(_count(app, 'status'), greaterThan(before));
    });

    testWidgets('passed, the button leads to the basics', (tester) async {
      final app = _app(const {'status': 'passed', 'step': 'done'});
      await app.pump(tester);
      app.onboarding.current = onboardingAt(
        'id_verified',
        '/onboarding/basics',
      );
      await tapOn(tester, find.text('Continue'));
      expect(app.location, startsWith('/onboarding/basics'));
    });
  });

  group('the other providers', () {
    testWidgets('DigiLocker opens in the browser', (tester) async {
      final app =
          _app(const {
              'status': 'pending',
              'provider': 'cashfree',
              'step': 'digilocker',
            })
            ..verification.session = _session(
              provider: 'cashfree',
              digilocker: 'https://digilocker.test/go',
            );
      await app.pump(tester);
      expect(find.text('ID with DigiLocker'), findsOneWidget);
      await tapOn(tester, find.text('Open DigiLocker'));
      expect(app.hosted.opened.single.toString(), 'https://digilocker.test/go');
      expect(app.verification.document, IdDocument.aadhaar);
      // Or the licence, on a link of its own.
      await tapOn(tester, find.text('Driving licence'));
      await tapOn(tester, find.text('Open DigiLocker'));
      expect(app.verification.document, IdDocument.drivingLicence);
    });

    testWidgets('someone who cannot use DigiLocker gets the video call', (
      tester,
    ) async {
      final app = _app(const {
        'status': 'pending',
        'provider': 'cashfree',
        'step': 'digilocker',
      })..verification.session = _session(provider: 'cashfree');
      await app.pump(tester);
      await tapOn(tester, find.text("I can't use DigiLocker"));
      expect(app.verification.calls, isNot(contains('withoutDigilocker')));
      await tapOn(tester, find.text('Ring me instead'));
      expect(app.verification.calls, contains('withoutDigilocker'));
      expect(find.text("We'll ring you"), findsWidgets);
      expect(find.text('Short video call'), findsOneWidget);
      expect(find.text('Open DigiLocker'), findsNothing);
      expect(app.hosted.opened, isEmpty);
    });

    testWidgets('the test provider starts without a photo', (tester) async {
      final app = _app(const {'provider': 'sandbox'})
        ..verification.session = _session(provider: 'sandbox');
      await app.pump(tester);
      expect(find.text('Identity check'), findsOneWidget);
      await tapOn(tester, find.text('Start the check'));
      expect(_count(app, 'start'), 1);
      expect(app.hosted.opened, isEmpty);
    });

    testWidgets('says when checking is not available', (tester) async {
      final app = _app(const {'provider': 'sandbox'});
      await app.pump(tester);
      app.verification.failWith = const RuleError('verification_unavailable');
      await tapOn(tester, find.text('Start the check'));
      expect(
        find.textContaining("Verification isn't available right now"),
        findsWidgets,
      );
    });
  });

  fitsEverywhere('the start', _app);
  fitsEverywhere(
    'a failed check',
    () => _app(const {'status': 'failed', 'failure_reason': 'underage'}),
  );
  fitsEverywhere('the selfie', _app, path: _selfie);
}
