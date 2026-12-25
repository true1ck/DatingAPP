import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mila/app/app.dart';
import 'package:mila/app/links.dart';
import 'package:mila/core/errors.dart';
import 'package:mila/core/platform/platform.dart';
import 'package:mila/core/rpc.dart';
import 'package:mila/core/session.dart';
import 'package:mila/domain/config.dart';
import 'package:mila/domain/consent.dart';
import 'package:mila/domain/date.dart';
import 'package:mila/domain/onboarding.dart';
import 'package:mila/domain/profile.dart';
import 'package:mila/ui/adaptive/rail.dart';
import 'package:mila/ui/components/tab_bar.dart';

import '../support/app.dart';
import '../support/devices.dart';
import '../support/json.dart';

/// The providers of the running app.
ProviderContainer _reader(WidgetTester tester) =>
    ProviderScope.containerOf(tester.element(find.byType(MilaApp)));

Onboarding _onboarding(String state, String next) =>
    Onboarding.fromJson(onboardingJson(state, next));

void main() {
  testWidgets('signed out opens the welcome screen', (tester) async {
    final app = TestApp();
    await app.pump(tester);
    expect(app.location, '/welcome');
    expect(
      find.text('One or two people a week, worth meeting.'),
      findsOneWidget,
    );
    expect(app.onboarding.calls, isEmpty);
  });

  testWidgets('a member gets the four tabs', (tester) async {
    final app = TestApp.member();
    await app.pump(tester);
    expect(app.location, '/intros');
    expect(find.byType(MilaTabBar), findsOneWidget);

    await tester.tap(find.text('Events'));
    await tester.pumpAndSettle();
    expect(app.location, '/events');

    // Badges, reminders and the push token follow sign-in.
    expect(app.dates.calls, contains('dates'));
    expect(
      app.device.calls,
      contains('register push-token-0123456789 android 1.0.0'),
    );
  });

  for (final (now, answered, shown) in [
    // Due 45 minutes after the start, which is at 5 PM on the 27th in India.
    (DateTime.utc(2026, 12, 27, 12, 20), false, true),
    (DateTime.utc(2026, 12, 27, 12, 20), true, false),
    (DateTime.utc(2026, 12, 27, 12), false, false),
    (DateTime.utc(2026, 12, 28, 1), false, false),
  ]) {
    testWidgets('a check-in due at $now (answered: $answered) leads', (
      tester,
    ) async {
      final app = TestApp.member()..now = now;
      app.dates.list = DateList.fromJson({
        'upcoming': [
          {
            ...dateCardJson(step: 'today'),
            'checkin': {
              'due_at': '2026-12-27T12:15:00+00:00',
              'answered_at': answered ? '2026-12-27T12:16:00+00:00' : null,
              'answer': answered ? 'all_good' : null,
            },
          },
        ],
        'past': <Object>[],
      });
      await app.pump(tester);
      final banner = find.text('Are you okay? Check in now');
      expect(banner, shown ? findsOneWidget : findsNothing);
      if (shown) {
        await tester.tap(banner);
        await tester.pumpAndSettle();
        expect(app.location, '/dates/$dateId/today');
        expect(banner, findsNothing);
      }
    });
  }

  testWidgets('a wide window gets a rail instead', (tester) async {
    final app = TestApp.member();
    await app.pump(tester, on: Devices.tabletLandscape);
    expect(find.byType(MilaRail), findsOneWidget);
    expect(find.byType(MilaTabBar), findsNothing);
  });

  testWidgets('onboarding opens the step the server names', (tester) async {
    final app = TestApp.member()
      ..onboarding.current = _onboarding(
        'phone_verified',
        '/onboarding/verify',
      );
    await app.pump(tester);
    expect(app.location, '/onboarding/verify');
    expect(find.byType(MilaTabBar), findsNothing);
  });

  testWidgets('an empty basics row is filled in first', (tester) async {
    final app = TestApp.member()
      ..onboarding.current = _onboarding(
        'id_verified',
        '/onboarding/interview/1',
      )
      ..profile.profile = OwnProfile.fromJson(
        profileJson(state: 'id_verified', areaId: null),
      );
    await app.pump(tester);
    expect(app.location, '/onboarding/basics/3');
  });

  testWidgets('finishing a step moves on', (tester) async {
    final app = TestApp.member()
      ..onboarding.current = _onboarding('new', '/join');
    await app.pump(tester);
    expect(app.location, '/join');

    app.onboarding.current = _onboarding(
      'phone_verified',
      '/onboarding/verify',
    );
    app.router.go(Paths.root);
    await tester.pumpAndSettle();
    // Not read again until a screen or a push asks.
    expect(app.location, '/join');

    app.push.messages.add(
      const PushMessage(kind: 'waitlist_admitted', route: '/onboarding/verify'),
    );
    await tester.pumpAndSettle();
    expect(app.location, '/onboarding/verify');
  });

  for (final tapped in [false, true]) {
    testWidgets(
      'word that the notice changed ${tapped ? 'tapped' : 'arriving'} shows it',
      (tester) async {
        final app = TestApp.member();
        await app.pump(tester);
        // The server now asks her to agree again.
        app.onboarding.current = _onboarding('active', '/consent');

        const word = PushMessage(
          kind: 'notice_changed',
          route: '/consent',
          title: 'Our privacy notice has changed',
          body: 'Open Mila and agree to it.',
        );
        (tapped ? app.push.taps : app.push.messages).add(word);
        await tester.pumpAndSettle();

        expect(app.location, '/consent');
        // Nothing announces what is already on screen.
        expect(find.byType(SnackBar), findsNothing);
      },
    );
  }

  testWidgets('signing in applies what was agreed before', (tester) async {
    final app = TestApp()..onboarding.current = _onboarding('new', '/join');
    await app.pump(tester);
    app.router.go(Paths.consent);
    await tester.pumpAndSettle();

    _reader(tester).read(pendingSignupProvider.notifier)
      ..agree('v2', {ConsentPurpose.coreService})
      ..code('ABC123');
    app.auth.emit(userId);
    await tester.pumpAndSettle();

    expect(app.consent.calls, contains('accept v2 core_service'));
    expect(app.join.calls, contains('redeemCode ABC123'));
    expect(app.location, '/join');
  });

  testWidgets('sign-out leaves nothing behind', (tester) async {
    final app = TestApp.member();
    await app.pump(tester);
    await app.cache.put('week', weekJson());

    await _reader(tester).read(sessionProvider.notifier).signOut();
    await tester.pumpAndSettle();

    expect(app.location, '/welcome');
    expect(app.device.calls, contains('unregister push-token-0123456789'));
    expect(app.auth.calls, contains('signOut'));
    await app.cache.bindUser(userId);
    expect(await app.cache.get('week'), isNull);
  });

  testWidgets('a session that died says so where it lands', (tester) async {
    final app = TestApp.member();
    await app.pump(tester);

    app.auth.emit(null);
    await tester.pumpAndSettle();

    expect(app.location, '/welcome');
    expect(find.text('You were signed out. Sign in again.'), findsOneWidget);
  });

  testWidgets('a closed account is shown as closed', (tester) async {
    final app = TestApp.member();
    await app.pump(tester);

    app.onboarding.current = _onboarding('banned', '/blocked');
    _reader(tester)
        .read(errorBusProvider)
        .add(const RuleError('account_closed'));
    await tester.pumpAndSettle();

    expect(app.location, '/blocked');
    expect(find.text('This account is closed'), findsOneWidget);
    app.account.details = PrivateDetails.fromJson(const {
      'phone_e164': '+919800000000',
      'email': null,
      'marketing_opt_in': false,
    });
    await tester.tap(find.text('Write to us'));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byType(TextField).first,
      'Please look at it again.',
    );
    // Without an address there is nowhere to answer.
    await tester.enterText(find.byType(TextField).last, '');
    await tester.ensureVisible(find.text('Send'));
    await tester.tap(find.text('Send'));
    await tester.pumpAndSettle();
    expect(find.text('Enter an email address we can answer.'), findsOneWidget);
    expect(app.account.calls, isNot(contains('contactSupport appeal')));
    await tester.enterText(find.byType(TextField).last, 'me@example.in');
    await tester.ensureVisible(find.text('Send'));
    await tester.tap(find.text('Send'));
    await tester.pumpAndSettle();
    expect(app.account.calls, contains('updateEmail me@example.in'));
    expect(app.account.calls, contains('contactSupport appeal'));
    expect(find.textContaining('S-0001'), findsOneWidget);
  });

  testWidgets('a closed account can read what was answered', (tester) async {
    final app = TestApp.member();
    await app.pump(tester);
    app.account.threads = [
      {
        'reference': 'S-0001',
        'topic': 'appeal',
        'status': 'open',
        'created_at': '2026-12-22T09:00:00+00:00',
        'messages': [
          {
            'from': 'you',
            'body': 'Please look at it again.',
            'at': '2026-12-22T09:00:00+00:00',
          },
          {
            'from': 'mila',
            'body': 'We have, and it stays closed.',
            'at': '2026-12-23T09:00:00+00:00',
          },
        ],
      },
    ];
    app.onboarding.current = _onboarding('banned', '/blocked');
    _reader(tester)
        .read(errorBusProvider)
        .add(const RuleError('account_closed'));
    await tester.pumpAndSettle();

    expect(find.textContaining('it stays closed'), findsOneWidget);
    expect(find.text('Check for a reply'), findsOneWidget);
  });

  testWidgets('an account being erased is not offered back', (tester) async {
    final app = TestApp.member()
      ..onboarding.current = Onboarding.fromJson({
        ...onboardingJson('deleted', '/restore'),
        'hard_delete_on': '2027-01-22',
        'erasing': true,
      });
    await app.pump(tester);
    expect(find.textContaining('being erased'), findsOneWidget);
    expect(find.text('Bring it back'), findsNothing);
  });

  testWidgets('a deleted account can be brought back', (tester) async {
    final app = TestApp.member()
      ..onboarding.current = Onboarding.fromJson({
        ...onboardingJson('deleted', '/restore'),
        'hard_delete_on': '2027-01-22',
      });
    await app.pump(tester);
    expect(find.textContaining('22 January'), findsOneWidget);
    expect(
      find.textContaining('Introductions and chats that closed stay closed.'),
      findsOneWidget,
    );

    app.onboarding.current = _onboarding('active', '/intros');
    await tester.tap(find.text('Bring it back'));
    await tester.pumpAndSettle();
    expect(app.location, '/intros');
  });

  testWidgets('maintenance blocks, then lets go', (tester) async {
    final app = TestApp.member()
      ..config.config = PublicConfig.fromJson(configJson(maintenance: true));
    await app.pump(tester);
    expect(app.location, '/maintenance');

    app.config.config = PublicConfig.fromJson(configJson());
    await tester.tap(find.text('Try again'));
    await tester.pumpAndSettle();
    expect(app.location, '/intros');
  });

  testWidgets('an old build is asked to update', (tester) async {
    final app = TestApp.member()
      ..config.config = PublicConfig.fromJson(configJson(minVersion: '2.0.0'));
    await app.pump(tester);
    expect(app.location, '/update');
    await tester.tap(find.text('Get the new version'));
    expect(app.hosted.opened.single.toString(), 'https://site.test/download');
  });

  testWidgets('a first start with no connection says so', (tester) async {
    final app = TestApp.member()..config.failWith = const NetworkError();
    await app.pump(tester);
    // Past the retries.
    await tester.pump(const Duration(seconds: 10));
    await tester.pumpAndSettle();
    expect(app.location, '/offline');
    // The line about showing what was last loaded would contradict the screen.
    app.network.add(false);
    await tester.pump();
    expect(
      find.text("You're offline. Showing what we last loaded."),
      findsNothing,
    );

    app.config.failWith = null;
    await tester.tap(find.text('Try again'));
    await tester.pumpAndSettle();
    expect(app.location, '/intros');
  });

  testWidgets('a failed load can be retried or left', (tester) async {
    final app = TestApp.member()..onboarding.failWith = const ServerError();
    await app.pump(tester);
    expect(app.location, '/loading');
    expect(find.text('Sign out'), findsOneWidget);

    app.onboarding.failWith = null;
    await tester.tap(find.text('Try again'));
    await tester.pumpAndSettle();
    expect(app.location, '/intros');
  });

  testWidgets('the offline banner comes and goes', (tester) async {
    final app = TestApp.member();
    await app.pump(tester);
    const banner = "You're offline. Showing what we last loaded.";
    expect(find.text(banner), findsNothing);

    app.network.add(false);
    await tester.pumpAndSettle();
    expect(find.text(banner), findsOneWidget);
    expect(app.location, '/intros');

    app.network.add(true);
    await tester.pumpAndSettle();
    expect(find.text(banner), findsNothing);
  });

  testWidgets('links and notifications open their screen', (tester) async {
    final app = TestApp.member();
    await app.pump(tester);

    app.links.opened.add(Uri.parse('https://site.test/d/$dateId'));
    await tester.pumpAndSettle();
    expect(app.location, '/dates/$dateId');

    app.push.taps.add(
      const PushMessage(
        kind: 'checkin_due',
        route: '/dates/$dateId/today',
        notificationId: 'n1',
      ),
    );
    await tester.pumpAndSettle();
    expect(app.location, '/dates/$dateId/today');
    expect(app.account.calls, contains('markNotificationsRead n1'));

    app.reminders.onOpen!('/dates/$dateId/feedback');
    await tester.pumpAndSettle();
    expect(app.location, '/dates/$dateId/feedback');
  });

  testWidgets('a link followed signed out opens after sign-in', (tester) async {
    final app = TestApp();
    await app.pump(tester);
    app.links.opened.add(Uri.parse('https://site.test/d/$dateId'));
    await tester.pumpAndSettle();
    expect(app.location, '/welcome');

    app.auth.emit(userId);
    await tester.pumpAndSettle();
    expect(app.location, '/dates/$dateId');
  });

  testWidgets('a message while open is announced', (tester) async {
    final app = TestApp.member();
    await app.pump(tester);
    app.push.messages.add(
      const PushMessage(
        kind: 'date_booked',
        route: '/dates/$dateId',
        title: 'Your date is booked',
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Your date is booked'), findsOneWidget);
    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();
    expect(app.location, '/dates/$dateId');
  });

  testWidgets('a link that started the app is not lost', (tester) async {
    tester.platformDispatcher.defaultRouteNameTestValue = '/intros/$introId';
    addTearDown(tester.platformDispatcher.clearDefaultRouteNameTestValue);
    // The settings and the member's state both arrive before the next frame.
    final app = TestApp.member();
    await app.pump(tester);
    expect(app.location, '/intros/$introId');
  });

  testWidgets('a legal page opened by address can be left', (tester) async {
    final app = TestApp();
    await app.pump(tester);
    app.router.go(Paths.legal('privacy'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Read it on the web'));
    expect(app.hosted.opened.single.toString(), 'https://site.test/privacy');
    // Beside the app, so that what was typed while signing up is still there.
    expect(app.hosted.beside, app.hosted.opened);

    await tester.tap(find.byType(BackButton));
    await tester.pumpAndSettle();
    expect(app.location, '/welcome');
  });

  // A label beside the tooltip is read "Back Back" in a browser.
  testWidgets('a back button is named once', (tester) async {
    final semantics = tester.ensureSemantics();
    final app = TestApp();
    await app.pump(tester);
    (String, String) named() {
      final data = tester
          .getSemantics(find.byType(BackButton))
          .getSemanticsData();
      return (data.label, data.tooltip);
    }

    // Opened by address, and from the screen before.
    app.router.go(Paths.legal('privacy'));
    await tester.pumpAndSettle();
    expect(named(), ('', 'Back'));
    await tester.tap(find.byType(BackButton));
    await tester.pumpAndSettle();
    unawaited(app.router.push(Paths.legal('terms')));
    await tester.pumpAndSettle();
    expect(named(), ('', 'Back'));
    semantics.dispose();
  });

  testWidgets('sheets sit over their parent and close alone', (tester) async {
    final app = TestApp.member();
    await app.pump(tester);
    app.router.go(Paths.introYes(introId));
    await tester.pumpAndSettle();
    expect(find.text('Say yes to Ravi'), findsOneWidget);

    app.router.pop();
    await tester.pumpAndSettle();
    expect(app.location, '/intros/$introId');
  });

  group('the system screens and shell fit', () {
    for (final device in Devices.all) {
      testWidgets('$device, at twice the text size', (tester) async {
        tester.platformDispatcher.textScaleFactorTestValue = 2;
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
        final app = TestApp.member();
        await app.pump(tester, on: device);
        for (final path in [Paths.legal('privacy'), Paths.intros, Paths.you]) {
          app.router.go(path);
          await tester.pumpAndSettle();
        }
        app.onboarding.current = _onboarding('banned', '/blocked');
        await _reader(tester).read(sessionProvider.notifier).refresh();
        await tester.pumpAndSettle();
        expect(app.location, '/blocked');
        expect(tester.takeException(), isNull);
      });
    }
  });
}
