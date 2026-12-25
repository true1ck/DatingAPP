import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mila/core/errors.dart';
import 'package:mila/core/rpc.dart';
import 'package:mila/core/session.dart';
import 'package:mila/domain/consent.dart';
import 'package:mila/domain/onboarding.dart';
import 'package:mila/domain/profile.dart';

import '../support/app.dart';
import '../support/json.dart';

/// Lets the loads that run in the background finish.
Future<void> _settle() async =>
    await Future<void>.delayed(const Duration(milliseconds: 20));

Future<Session> _start(ProviderContainer container) async {
  container.listen(sessionProvider, (_, _) {});
  await _settle();
  final session = container.read(sessionProvider);
  return session;
}

Onboarding _onboarding(String state, String next) =>
    Onboarding.fromJson(onboardingJson(state, next));

void main() {
  test('nobody signed in', () async {
    final app = TestApp();
    expect(await _start(app.container()), isA<SignedOut>());
    expect(app.onboarding.calls, isEmpty);
  });

  test('a member is read from the server and remembered', () async {
    final app = TestApp.member();
    final session = await _start(app.container());
    expect(session, isA<SignedIn>().having((s) => s.stale, 'stale', false));
    expect(await app.cache.get('onboarding'), isNotNull);

    // The next start has no network.
    app.onboarding.failWith = const NetworkError();
    final offline = await _start(app.container());
    expect(
      offline,
      isA<SignedIn>()
          .having((s) => s.stale, 'stale', true)
          .having((s) => s.onboarding.nextRoute, 'route', '/intros'),
    );
  });

  test('with nothing remembered the failure shows, then retry works', () async {
    final app = TestApp.member()..onboarding.failWith = const NetworkError();
    final container = app.container();
    expect(
      await _start(container),
      isA<SessionLoading>().having(
        (s) => s.error,
        'error',
        isA<NetworkError>(),
      ),
    );
    app.onboarding.failWith = null;
    await container.read(sessionProvider.notifier).retry();
    expect(container.read(sessionProvider), isA<SignedIn>());
  });

  test('the first empty basics screen is worked out', () async {
    final app = TestApp.member()
      ..onboarding.current = _onboarding('id_verified', '/onboarding/basics')
      ..profile.profile = OwnProfile.fromJson(
        profileJson(state: 'id_verified', interestedIn: const []),
      );
    final session = await _start(app.container());
    expect((session as SignedIn).basicsStep, 2);
  });

  test('a deleted account past its days is signed out', () async {
    final app = TestApp.member()
      ..onboarding.current = _onboarding('deleted', '/welcome');
    expect(await _start(app.container()), isA<SignedOut>());
    expect(app.auth.calls, contains('signOut'));
  });

  test('consent and code from before sign-in are applied', () async {
    final app = TestApp();
    final container = app.container();
    await _start(container);
    container.read(pendingSignupProvider.notifier)
      ..agree('v2', {ConsentPurpose.coreService, ConsentPurpose.analytics})
      ..code('ABC');
    app.auth.emit(userId);
    await _settle();

    expect(app.consent.calls.single, 'accept v2 core_service,analytics');
    expect(app.join.calls, ['redeemCode ABC']);
    expect(container.read(pendingSignupProvider).code, isNull);
    expect(container.read(signupErrorProvider), isNull);
  });

  test('a refused code is reported; an unsent one is kept', () async {
    for (final (error, kept) in [
      (const RuleError('code_used'), null),
      (const NetworkError(), 'ABC'),
    ]) {
      final app = TestApp()..join.failWith = error;
      final container = app.container();
      await _start(container);
      container.read(pendingSignupProvider.notifier).code('ABC');
      app.auth.emit(userId);
      await _settle();
      expect(container.read(signupErrorProvider), error);
      expect(container.read(pendingSignupProvider).code, kept);
    }
  });

  test('a lost session signs out and forgets', () async {
    final app = TestApp.member();
    final container = app.container();
    await _start(container);
    await app.cache.put('week', weekJson());

    container.read(errorBusProvider).add(const SignedOutError());
    await _settle();

    expect((container.read(sessionProvider) as SignedOut).ended, isTrue);
    expect(app.device.calls, contains('unregister ${app.push.current}'));
    expect(app.reminders.scheduled, isEmpty);
    await app.cache.bindUser(userId);
    expect(await app.cache.get('week'), isNull);
  });

  test('signing out oneself is not called a lost session', () async {
    final app = TestApp.member();
    final container = app.container();
    await _start(container);
    await container.read(sessionProvider.notifier).signOut();
    await _settle();
    expect((container.read(sessionProvider) as SignedOut).ended, isFalse);
  });

  test('a session revoked elsewhere forgets too', () async {
    final app = TestApp.member();
    final container = app.container();
    await _start(container);
    await app.cache.put('week', weekJson());
    app.auth.emit(null);
    await _settle();
    expect((container.read(sessionProvider) as SignedOut).ended, isTrue);
    await app.cache.bindUser(userId);
    expect(await app.cache.get('week'), isNull);
  });

  test("another member never sees the last one's records", () async {
    final app = TestApp.member();
    final container = app.container();
    await _start(container);
    await app.cache.put('week', weekJson());
    app.auth.emit(otherId);
    await _settle();
    expect(container.read(sessionProvider).userId, otherId);
    expect(await app.cache.get('week'), isNull);
  });

  test('an account refused as under age is told why', () async {
    // Erased: onboarding knows nothing of it, and the server still does.
    final app = TestApp.member()
      ..onboarding.current = _onboarding('new', '/auth/phone')
      ..onboarding.refusedAge = 21;
    final session = await _start(app.container());
    expect(
      session,
      isA<SignedOut>()
          .having((s) => s.ended, 'ended', true)
          .having((s) => s.underAge, 'age', 21),
    );
    expect(app.auth.calls, contains('signOut'));
  });

  test('a sign-in the server ends asks why once', () async {
    final app = TestApp.member();
    final container = app.container();
    await _start(container);
    app.onboarding.refusedAge = 21;
    container.read(errorBusProvider)
      ..add(const SignedOutError())
      ..add(const SignedOutError());
    await _settle();
    expect((container.read(sessionProvider) as SignedOut).underAge, 21);
    expect(
      app.onboarding.calls.where((call) => call == 'underAgeRefusal'),
      hasLength(1),
    );
  });

  test(
    'a new account with no profile is not taken for a refused one',
    () async {
      final app = TestApp.member()
        ..onboarding.current = _onboarding('new', '/auth/phone');
      expect(await _start(app.container()), isA<SignedIn>());
    },
  );

  test('signing out oneself asks nothing', () async {
    final app = TestApp.member();
    final container = app.container();
    await _start(container);
    await container.read(sessionProvider.notifier).signOut();
    expect(app.onboarding.calls, isNot(contains('underAgeRefusal')));
  });

  test('nothing of a closed account stays on the device', () async {
    final app = TestApp.member();
    final container = app.container();
    await _start(container);
    await app.cache.put('week', weekJson());

    app.onboarding.current = _onboarding('banned', '/blocked');
    await container.read(sessionProvider.notifier).refresh();

    expect(await app.cache.get('week'), isNull);
    // Still knows where it is at the next start without a connection.
    expect(await app.cache.get('onboarding'), isNotNull);
  });

  test('a refusal that means things moved reads onboarding again', () async {
    final app = TestApp.member();
    final container = app.container();
    await _start(container);
    app.onboarding.current = _onboarding('banned', '/blocked');
    container.read(errorBusProvider).add(const RuleError('account_closed'));
    await _settle();
    expect(
      (container.read(sessionProvider) as SignedIn).onboarding.state,
      OnboardingState.banned,
    );

    app.onboarding.calls.clear();
    container.read(errorBusProvider).add(const RuleError('slot_taken'));
    await _settle();
    expect(app.onboarding.calls, isEmpty);
  });
}
