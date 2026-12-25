import 'package:flutter_test/flutter_test.dart';
import 'package:mila/core/analytics.dart';
import 'package:mila/core/funnel.dart';
import 'package:mila/domain/enums.dart';
import 'package:mila/domain/join.dart';
import 'package:mila/domain/verification.dart';

import '../support/json.dart';
import '../support/platform.dart';

/// What was sent, as `event {properties}`.
List<String> _words(List<Map<String, Object>> sent) => [
  for (final payload in sent) '${payload['event']} ${payload['properties']}',
];

VerificationState _check(
  String status, {
  int attempts = 1,
  String started = '2026-12-23T08:00:00+00:00',
  String? reason,
}) => VerificationState.fromJson({
  ...verificationJson(),
  'status': status,
  'attempts_today': attempts,
  'started_at': started,
  'failure_reason': reason,
});

void main() {
  late List<Map<String, Object>> sent;
  late Analytics analytics;
  late MemorySecureStore store;
  late DateTime now;
  Funnel funnel() => Funnel(analytics, store, () => now);

  setUp(() {
    sent = [];
    now = DateTime.utc(2026, 12, 23, 9);
    store = MemorySecureStore();
    analytics = Analytics((payload) async => sent.add(payload), () => now);
  });

  test('steps wait for the answer on analytics, then go or are dropped', () {
    funnel().signedIn();
    expect(sent, isEmpty);
    analytics.start('member-1');
    expect(_words(sent), ['otp_verified {}']);

    sent.clear();
    analytics.stop();
    funnel().signedIn();
    analytics
      ..refuse()
      ..start('member-1');
    expect(sent, isEmpty);

    // Once refused, later steps are not kept for a later yes.
    analytics.refuse();
    funnel().signedIn();
    analytics.start('member-1');
    expect(sent, isEmpty);
  });

  test('codes and the waiting list', () async {
    analytics.start('member-1');
    funnel()
      ..codeRedeemed(
        RedeemResult.fromJson(const {
          'kind': 'partner',
          'partner_id': '00000000-0000-4000-8000-0000000000aa',
        }),
      )
      ..codeRedeemed(RedeemResult.fromJson(const {'already_member': true}))
      ..waitlistJoined('pune', Gender.woman);
    const partner = 'partner_id: 00000000-0000-4000-8000-0000000000aa';
    expect(_words(sent), [
      'code_redeemed {kind: partner, $partner}',
      'waitlist_joined {city: pune, gender: woman}',
    ]);
  });

  test('a link says where someone came from', () {
    for (final (link, source, code) in [
      (
        'https://site.test/join?src=Insta-Asha&code=ABC123',
        'insta-asha',
        'ABC123',
      ),
      ('https://site.test/p/KETTLE?utm_source=poster', 'poster', 'KETTLE'),
      ('mila://i/ABC123', null, 'ABC123'),
      ('https://site.test/join?src=two words', null, null),
      ('https://site.test/intros', null, null),
    ]) {
      expect(originOfLink(Uri.parse(link)), (source: source, code: code));
    }
  });

  test('where someone came from is kept for a week', () async {
    await funnel().cameFrom(source: 'insta');
    await funnel().cameFrom(code: 'ABC123');
    now = now.add(const Duration(days: 6));
    expect(await funnel().origin(), (source: 'insta', code: 'ABC123'));
    now = now.add(const Duration(days: 2));
    expect(await funnel().origin(), (source: null, code: null));
  });

  test('the interview is timed from its first answer', () async {
    analytics.start('member-1');
    await funnel().interviewAnswered('member-1');
    now = now.add(const Duration(minutes: 7));
    await funnel().interviewAnswered('member-1');
    await funnel().interviewCompleted('member-1');
    // On another phone there is nothing to time it from.
    await funnel().interviewCompleted('member-1');
    expect(_words(sent), [
      'interview_completed {minutes_taken: 7}',
      'interview_completed {}',
    ]);
  });

  test('each identity check is counted once', () async {
    analytics.start('member-1');
    final counting = funnel();
    await counting.checkRead('member-1', _check('none'));
    await counting.checkRead('member-1', _check('pending'));
    await counting.checkRead('member-1', _check('failed'));
    await counting.checkRead('member-1', _check('failed'));
    await counting.pastCheck('member-1');
    const second = '2026-12-23T10:00:00+00:00';
    await counting.checkRead(
      'member-1',
      _check('pending', attempts: 2, started: second),
    );
    // Passed on a staff call while the app was closed.
    await funnel().pastCheck('member-1');
    await funnel().pastCheck('member-1');
    expect(_words(sent), [
      'verification_completed {result: failed, attempt: 1}',
      'verification_completed {result: passed, attempt: 2}',
    ]);

    sent.clear();
    await counting.checkRead(
      'member-1',
      _check(
        'failed',
        started: '2026-12-23T11:00:00+00:00',
        reason: 'underage',
      ),
    );
    expect(sent, isEmpty);
  });
}
