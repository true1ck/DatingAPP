/// What the app as a whole counts and reads again while it is open.
library;

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mila/core/analytics.dart';
import 'package:mila/core/platform/platform.dart';
import 'package:mila/core/session.dart';
import 'package:mila/data/providers.dart';
import 'package:mila/ui/mila_ui.dart';

import '../features/onboarding_support.dart';
import '../support/app.dart';
import '../support/json.dart';

final _agreed = ConsentRecord.fromJson(const {
  'purpose': 'analytics',
  'granted': true,
  'notice_version': 'v3',
  'at': '2026-12-20T00:00:00+00:00',
});

(TestApp, List<String>) _counting({String? signedInAs = userId}) {
  final sent = <String>[];
  final app = TestApp(signedInAs: signedInAs)..consent.records = [_agreed];
  app.extra.add(
    analyticsProvider.overrideWithValue(
      Analytics(
        (payload) async =>
            sent.add('${payload['event']} ${payload['properties']}'),
        () => app.now,
      ),
    ),
  );
  return (app, sent);
}

Future<void> _leave(WidgetTester tester) async {
  [
    AppLifecycleState.inactive,
    AppLifecycleState.hidden,
    AppLifecycleState.paused,
  ].forEach(tester.binding.handleAppLifecycleStateChanged);
  await tester.pump();
}

Future<void> _comeBack(WidgetTester tester) async {
  [
    AppLifecycleState.hidden,
    AppLifecycleState.inactive,
    AppLifecycleState.resumed,
  ].forEach(tester.binding.handleAppLifecycleStateChanged);
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('an opening says what brought the app up', (tester) async {
    final (app, sent) = _counting();
    await app.pump(tester);
    expect(sent, ['app_opened {source: organic}']);
    sent.clear();

    // Away for a moment, as for a permission prompt: not another opening.
    await _leave(tester);
    app.now = app.now.add(const Duration(minutes: 5));
    await _comeBack(tester);
    expect(sent, isEmpty);

    await _leave(tester);
    app.push.taps.add(const PushMessage(kind: 'date_booked', route: '/dates'));
    await _comeBack(tester);
    expect(sent, ['app_opened {source: push}']);
    sent.clear();

    await _leave(tester);
    app.links.opened.add(Uri.parse('https://site.test/dates'));
    await _comeBack(tester);
    expect(sent, ['app_opened {source: link}']);
    sent.clear();

    await _leave(tester);
    app.now = app.now.add(const Duration(hours: 2));
    await _comeBack(tester);
    expect(sent, ['app_opened {source: organic}']);
  });

  testWidgets('the waiting list is told where someone came from', (
    tester,
  ) async {
    final (app, sent) = _counting();
    app.onboarding.current = onboardingAt('phone_verified', '/join');
    app.join.joined = WaitlistJoin.fromJson(const {
      'position_band': 'weeks',
      'admitted': false,
    });
    await app.pump(tester);
    app.links.opened.add(
      Uri.parse('https://site.test/p/KETTLE?src=insta-asha'),
    );
    await tester.pumpAndSettle();
    app.router.go('/join');
    await tester.pumpAndSettle();
    sent.clear();
    await tapOn(tester, find.text('Pune'));
    await tapOn(tester, find.text('Woman'));
    await tapOn(tester, find.widgetWithText(MilaButton, 'Join the waitlist'));
    expect(app.join.from, (source: 'insta-asha', code: 'KETTLE'));
    expect(sent, ['waitlist_joined {city: pune, gender: woman}']);
  });

  testWidgets('pausing and leaving say why, if the member likes', (
    tester,
  ) async {
    final (app, sent) = _counting();
    await app.pump(tester);
    sent.clear();
    app.router.go('/you');
    await tester.pumpAndSettle();
    app.onboarding.current = onboardingAt('paused', '/intros');
    await tapOn(tester, find.text('Matching'));
    expect(app.account.calls, isNot(contains('setPause true')));
    await tapOn(tester, find.text('Keep matching on'));
    expect(app.account.calls, isNot(contains('setPause true')));
    await tapOn(tester, find.text('Matching'));
    await tapOn(tester, find.text('Seeing someone'));
    await tapOn(tester, find.text('Pause'));
    expect(app.account.calls, contains('setPause true'));
    expect(sent, ['paused {reason: seeing_someone}']);
    sent.clear();

    app.router.go('/you/privacy/delete');
    await tester.pumpAndSettle();
    await tapOn(tester, find.text('I met someone'));
    await tester.enterText(find.byType(EditableText), 'DELETE');
    await tester.pumpAndSettle();
    await tapOn(tester, find.text('Delete my account').last);
    expect(sent, ['account_deleted {reason: met_someone}']);
  });

  testWidgets('settings are read again every half hour in view', (
    tester,
  ) async {
    final (app, _) = _counting();
    await app.pump(tester);
    int read() =>
        app.config.calls.where((call) => call == 'publicConfig').length;
    final start = read();
    await tester.pump(const Duration(minutes: 29));
    expect(read(), start);
    await tester.pump(const Duration(minutes: 1));
    expect(read(), start + 1);
    await tester.pump(const Duration(minutes: 30));
    expect(read(), start + 2);

    await _leave(tester);
    await tester.pump(const Duration(hours: 2));
    expect(read(), start + 2);
    await _comeBack(tester);
    expect(read(), start + 3);
    await tester.pump(const Duration(minutes: 30));
    expect(read(), start + 4);
  });

  testWidgets('a link is still the source after reading the code', (
    tester,
  ) async {
    final (app, sent) = _counting(signedInAs: null);
    await app.pump(tester);
    app.links.opened.add(Uri.parse('https://site.test/join?src=insta'));
    await tester.pumpAndSettle();
    // Off to the messages, and back, before there is anyone to count.
    await _leave(tester);
    await _comeBack(tester);
    app.running.read(pendingSignupProvider.notifier).agree('v3', {
      ConsentPurpose.coreService,
      ConsentPurpose.analytics,
    });
    app.auth.emit(userId);
    await tester.pumpAndSettle();
    expect(sent, contains('app_opened {source: link}'));
  });

  testWidgets('signing up with a code counts its steps', (tester) async {
    final (app, sent) = _counting(signedInAs: null);
    app.onboarding.current = onboardingAt('phone_verified', '/join');
    await app.pump(tester);
    app.running.read(pendingSignupProvider.notifier)
      ..agree('v3', {ConsentPurpose.coreService, ConsentPurpose.analytics})
      ..code('ABC123');
    app.auth.emit(userId);
    await tester.pumpAndSettle();
    expect(sent, [
      'otp_verified {}',
      'code_redeemed {kind: invite}',
      'app_opened {source: organic}',
    ]);
  });
}
