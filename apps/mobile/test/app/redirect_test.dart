import 'package:flutter_test/flutter_test.dart';
import 'package:mila/app/redirect.dart';
import 'package:mila/core/config.dart';
import 'package:mila/core/errors.dart';
import 'package:mila/core/session.dart';
import 'package:mila/domain/onboarding.dart';

SignedIn _at(String state, String next, {int? basicsStep}) => SignedIn(
  'u',
  Onboarding(
    state: OnboardingState.values.firstWhere((s) => s.wire == state),
    nextRoute: next,
  ),
  basicsStep: basicsStep,
);

/// Where [from] ends up; `from` itself when it stays.
String _go(
  Session session,
  String from, {
  AppGate gate = AppGate.open,
  String? remembered,
}) =>
    redirect(
      gate: gate,
      session: session,
      uri: Uri.parse(from),
      remembered: remembered,
    ).to ??
    from;

void main() {
  const out = SignedOut();
  final member = _at('active', '/intros');

  test('what stands in the way comes first, whoever it is', () {
    for (final (gate, path) in [
      (AppGate.maintenance, '/maintenance'),
      (AppGate.update, '/update'),
      (AppGate.offline, '/offline'),
      (AppGate.loading, '/loading'),
    ]) {
      for (final session in [out, member]) {
        expect(_go(session, '/intros', gate: gate), path, reason: '$gate');
        expect(_go(session, path, gate: gate), path);
      }
    }
  });

  test('legal pages and the gallery are always open', () {
    expect(_go(out, '/gallery', gate: AppGate.loading), '/gallery');
    expect(
      _go(out, '/legal/privacy', gate: AppGate.maintenance),
      '/legal/privacy',
    );
    expect(_go(_at('banned', '/blocked'), '/legal/terms'), '/legal/terms');
  });

  group('asked to agree again, safety keeps its own addresses', () {
    final asked = _at('active', '/consent');
    for (final (from, to) in [
      ('/consent', '/consent'),
      ('/safety', '/safety'),
      ('/safety/date/d1', '/safety/date/d1'),
      ('/report?type=date&id=d1&user=u2', '/report?type=date&id=d1&user=u2'),
      ('/dates/d1/today', '/safety/date/d1'),
      ('/you/help', '/safety'),
      ('/you/help/contact?topic=safety', '/account/contact?topic=safety'),
      ('/you/help/messages/ML-1', '/account/messages/ML-1'),
      ('/account/contact', '/account/contact'),
      ('/account/delete', '/account/delete'),
      ('/legal/privacy', '/legal/privacy'),
      ('/intros', '/consent'),
      ('/dates', '/consent'),
      ('/dates/d1', '/consent'),
      ('/dates/d1/chat', '/consent'),
      ('/dates/d1/feedback', '/consent'),
      ('/events', '/consent'),
      ('/you', '/consent'),
    ]) {
      test('$from goes to $to', () => expect(_go(asked, from), to));
    }

    test('a paused or approved member is one too', () {
      for (final state in ['approved', 'paused', 'id_verified']) {
        expect(_go(_at(state, '/consent'), '/safety'), '/safety');
      }
    });

    test('someone who has not been checked is not', () {
      for (final state in ['new', 'phone_verified']) {
        expect(_go(_at(state, '/consent'), '/safety'), '/consent');
        expect(_go(_at(state, '/consent'), '/dates/d1/today'), '/consent');
      }
    });

    test('a reminder tapped while the app starts is still opened', () {
      expect(
        _go(asked, '/loading', remembered: '/dates/d1/today'),
        '/safety/date/d1',
      );
    });

    test('their data and the way to leave are open too', () {
      expect(_go(asked, '/account/data'), '/account/data');
      expect(_go(asked, '/you/privacy'), '/account/data');
      expect(_go(asked, '/you/privacy/delete'), '/account/delete');
    });

    test('a page reloaded while waiting is the page that comes back', () {
      for (final path in ['/account/delete', '/account/data']) {
        // Loading parks the address; the answer brings it back.
        final parked = redirect(
          gate: AppGate.open,
          session: const SessionLoading('u'),
          uri: Uri.parse(path),
        );
        expect(parked.to, '/loading');
        expect(parked.remember, path);
        expect(_go(asked, '/loading', remembered: parked.remember), path);
      }
    });

    test('a safety page reloaded after agreeing is the same page', () {
      for (final (kept, to) in [
        ('/safety', '/you/help'),
        ('/safety/date/d1', '/dates/d1/today'),
        ('/account/data', '/you/privacy'),
        ('/account/delete', '/you/privacy/delete'),
        ('/account/messages/ML-1', '/you/help/messages/ML-1'),
      ]) {
        final parked = redirect(
          gate: AppGate.loading,
          session: member,
          uri: Uri.parse(kept),
        );
        expect(parked.remember, kept);
        expect(_go(member, '/loading', remembered: parked.remember), to);
      }
    });

    test('once agreed, the safety addresses lead to the usual screens', () {
      expect(_go(member, '/safety'), '/you/help');
      expect(_go(member, '/safety/date/d1'), '/dates/d1/today');
    });
  });

  group('signed out', () {
    for (final (from, to) in [
      ('/', '/welcome'),
      ('/welcome', '/welcome'),
      ('/join', '/join'),
      ('/join?code=ABC', '/join?code=ABC'),
      ('/consent', '/consent'),
      ('/auth/phone', '/auth/phone'),
      ('/auth/otp', '/auth/otp'),
      ('/intros', '/welcome'),
      ('/you/privacy', '/welcome'),
      ('/onboarding/verify', '/welcome'),
      ('/loading', '/welcome'),
      ('/maintenance', '/welcome'),
    ]) {
      test('$from goes to $to', () => expect(_go(out, from), to));
    }
  });

  test('while onboarding loads, everything waits', () {
    const loading = SessionLoading('u');
    expect(_go(loading, '/intros'), '/loading');
    expect(_go(loading, '/loading'), '/loading');
    expect(
      _go(const SessionLoading('u', error: NetworkError()), '/'),
      '/loading',
    );
  });

  group('follows next_route', () {
    final cases = <(SignedIn, String, String)>[
      (_at('new', '/consent'), '/', '/consent'),
      // The notice changed under a member.
      (_at('active', '/consent'), '/intros', '/consent'),
      (_at('new', '/consent'), '/intros', '/consent'),
      (_at('new', '/consent'), '/auth/otp', '/consent'),
      (_at('new', '/join'), '/consent', '/join'),
      (_at('new', '/join'), '/join?code=X1Y', '/join?code=X1Y'),
      (_at('phone_verified', '/onboarding/verify'), '/', '/onboarding/verify'),
      (
        _at('phone_verified', '/onboarding/verify'),
        '/join',
        '/onboarding/verify',
      ),
      (
        _at('phone_verified', '/onboarding/verify'),
        '/onboarding/verify/selfie',
        '/onboarding/verify/selfie',
      ),
      // No running ahead.
      (
        _at('phone_verified', '/onboarding/verify'),
        '/onboarding/profile',
        '/onboarding/verify',
      ),
      // The basics screens come from the profile row.
      (
        _at('id_verified', '/onboarding/interview/1', basicsStep: 1),
        '/',
        '/onboarding/basics/1',
      ),
      (
        _at('id_verified', '/onboarding/interview/1', basicsStep: 3),
        '/onboarding/basics/2',
        '/onboarding/basics/2',
      ),
      (
        _at('id_verified', '/onboarding/interview/1', basicsStep: 2),
        '/onboarding/basics/3',
        '/onboarding/basics/2',
      ),
      (
        _at('id_verified', '/onboarding/interview/1', basicsStep: 2),
        '/onboarding/interview/1',
        '/onboarding/basics/2',
      ),
      // The optional fifth screen, once the required four are done.
      (
        _at('id_verified', '/onboarding/interview/1'),
        '/onboarding/basics/5',
        '/onboarding/basics/5',
      ),
      (_at('id_verified', '/onboarding/basics'), '/', '/onboarding/basics/1'),
      // Back to a finished step, but not ahead.
      (
        _at('id_verified', '/onboarding/interview/4'),
        '/onboarding/interview/2',
        '/onboarding/interview/2',
      ),
      (
        _at('id_verified', '/onboarding/interview/4'),
        '/onboarding/interview/5',
        '/onboarding/interview/4',
      ),
      (
        _at('id_verified', '/onboarding/written/2'),
        '/onboarding/interview/9',
        '/onboarding/interview/9',
      ),
      (
        _at('id_verified', '/onboarding/written/2'),
        '/onboarding/written/3',
        '/onboarding/written/2',
      ),
      (
        _at('interview_done', '/onboarding/profile'),
        '/onboarding/preferences',
        '/onboarding/preferences',
      ),
      (
        _at('interview_done', '/onboarding/profile'),
        '/onboarding/profile/prompt/2',
        '/onboarding/profile/prompt/2',
      ),
      (
        _at('interview_done', '/onboarding/profile'),
        '/onboarding/preview',
        '/onboarding/preview',
      ),
      // Verification is not repeated.
      (
        _at('interview_done', '/onboarding/profile'),
        '/onboarding/verify',
        '/onboarding/profile',
      ),
      // While under review the server refuses edits.
      (
        _at('profile_submitted', '/onboarding/review'),
        '/onboarding/profile',
        '/onboarding/review',
      ),
      (
        _at('profile_submitted', '/onboarding/review'),
        '/onboarding/preview',
        '/onboarding/preview',
      ),
      // Sent back, so the builder opens again.
      (
        _at('rejected', '/onboarding/review'),
        '/onboarding/profile',
        '/onboarding/profile',
      ),
      (_at('banned', '/blocked'), '/intros', '/blocked'),
      (_at('banned', '/blocked'), '/blocked', '/blocked'),
      (_at('deleted', '/restore'), '/you', '/restore'),
      // A step this build has never heard of.
      (_at('unknown', '/onboarding/something-new'), '/', '/update'),
    ];
    for (final (session, from, to) in cases) {
      final next = session.onboarding.nextRoute;
      test(
        '${session.onboarding.state.wire} at $next: $from goes to $to',
        () => expect(_go(session, from), to),
      );
    }
  });

  group('members', () {
    for (final state in ['approved', 'active', 'paused']) {
      final session = _at(state, '/intros');
      for (final (from, to) in [
        ('/', '/intros'),
        ('/intros', '/intros'),
        ('/dates/abc/chat', '/dates/abc/chat'),
        ('/events', '/events'),
        ('/you/edit/basics/2', '/you/edit/basics/2'),
        ('/report?type=chat&id=1&user=2', '/report?type=chat&id=1&user=2'),
        ('/welcome', '/intros'),
        ('/join', '/intros'),
        ('/loading', '/intros'),
        ('/onboarding/review', '/intros'),
        ('/onboarding/preferences', '/you/preferences'),
      ]) {
        test('$state: $from goes to $to', () {
          expect(_go(session, from), to);
        });
      }
    }
  });

  test('a link waits for sign-in and onboarding, then opens once', () {
    var step = redirect(
      gate: AppGate.open,
      session: out,
      uri: Uri.parse('/dates/abc'),
    );
    expect(step, (to: '/welcome', remember: '/dates/abc'));

    // Still waiting through the sign-in screens and onboarding.
    step = redirect(
      gate: AppGate.open,
      session: out,
      uri: Uri.parse('/auth/otp'),
      remembered: step.remember,
    );
    expect(step, (to: null, remember: '/dates/abc'));
    step = redirect(
      gate: AppGate.open,
      session: _at('phone_verified', '/onboarding/verify'),
      uri: Uri.parse('/auth/otp'),
      remembered: step.remember,
    );
    expect(step, (to: '/onboarding/verify', remember: '/dates/abc'));

    step = redirect(
      gate: AppGate.open,
      session: member,
      uri: Uri.parse('/onboarding/review'),
      remembered: step.remember,
    );
    expect(step, (to: '/dates/abc', remember: null));
  });

  test('a cold start keeps the link through loading', () {
    final loading = redirect(
      gate: AppGate.loading,
      session: out,
      uri: Uri.parse('/join?code=ABC'),
    );
    expect(loading, (to: '/loading', remember: '/join?code=ABC'));
    expect(
      _go(out, '/loading', remembered: loading.remember),
      '/join?code=ABC',
    );
  });

  test('a reload part of the way through signing up stays there', () {
    for (final path in ['/consent', '/auth/phone', '/auth/otp']) {
      final loading = redirect(
        gate: AppGate.loading,
        session: out,
        uri: Uri.parse(path),
      );
      expect(loading, (to: '/loading', remember: path));
      expect(_go(out, '/loading', remembered: loading.remember), path);
    }
    // Not once signed in: there is nothing to come back to.
    final signedIn = redirect(
      gate: AppGate.loading,
      session: member,
      uri: Uri.parse('/auth/otp'),
    );
    expect(signedIn.remember, isNull);
  });

  test('a link that a member cannot open is dropped', () {
    final step = redirect(
      gate: AppGate.open,
      session: member,
      uri: Uri.parse('/intros'),
      remembered: '/join?code=ABC',
    );
    expect(step, (to: null, remember: null));
  });

  test("an event's link opens the event for members, the code for others", () {
    expect(_go(member, '/e/MEET1'), '/e/MEET1');
    expect(_go(out, '/e/MEET1'), '/join?code=MEET1');
    expect(_go(_at('phone_verified', '/join'), '/e/MEET1'), '/join?code=MEET1');

    // A cold start: who it is comes after the link.
    final loading = redirect(
      gate: AppGate.open,
      session: const SessionLoading('u'),
      uri: Uri.parse('/e/MEET1'),
    );
    expect(loading, (to: '/loading', remember: '/e/MEET1'));
    expect(_go(member, '/loading', remembered: loading.remember), '/e/MEET1');
    expect(
      _go(out, '/loading', remembered: loading.remember),
      '/join?code=MEET1',
    );
  });

  test('an account can be deleted before joining', () {
    for (final joining in [
      _at('interview_done', '/onboarding/profile'),
      _at('profile_submitted', '/onboarding/review'),
    ]) {
      expect(_go(joining, '/account/delete'), '/account/delete');
    }
    expect(_go(member, '/account/delete'), '/you/privacy/delete');
    expect(_go(out, '/account/delete'), '/welcome');
  });

  test('anyone on the way to joining can write and read the answers', () {
    for (final joining in [
      _at('interview_done', '/onboarding/profile'),
      _at('rejected', '/onboarding/review'),
    ]) {
      for (final path in [
        '/account/contact',
        '/account/messages',
        '/account/messages/ML-ABC123',
      ]) {
        expect(_go(joining, path), path);
      }
    }
    expect(_go(member, '/account/contact'), '/you/help/contact');
    expect(
      _go(member, '/account/messages/ML-ABC123'),
      '/you/help/messages/ML-ABC123',
    );
    expect(_go(out, '/account/contact'), '/welcome');
    expect(_go(_at('deleted', '/restore'), '/account/contact'), '/restore');
  });

  test('updates are open to anyone on the way to joining', () {
    for (final joining in [
      _at('phone_verified', '/join'),
      _at('phone_verified', '/onboarding/verify'),
      _at('profile_submitted', '/onboarding/review'),
      _at('rejected', '/onboarding/review'),
    ]) {
      expect(_go(joining, '/updates'), '/updates');
      // A push or an older link names the members' place for the same list.
      expect(_go(joining, '/you/updates'), '/updates');
    }
    expect(_go(member, '/updates'), '/you/updates');
    expect(_go(out, '/updates'), '/welcome');
    expect(_go(_at('banned', '/blocked'), '/updates'), '/blocked');
    expect(_go(_at('deleted', '/restore'), '/you/updates'), '/restore');

    // A tap on a push that started the app.
    final loading = redirect(
      gate: AppGate.open,
      session: const SessionLoading('u'),
      uri: Uri.parse('/you/updates'),
    );
    final waiting = _at('phone_verified', '/onboarding/verify');
    expect(
      redirect(
        gate: AppGate.open,
        session: waiting,
        uri: Uri.parse('/loading'),
        remembered: loading.remember,
      ),
      (to: '/updates', remember: null),
    );
  });
}
