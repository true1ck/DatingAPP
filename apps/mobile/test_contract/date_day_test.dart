/// Sharing, check-in and feedback against the real functions.
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:mila/core/errors.dart';
import 'package:mila/core/photo_urls.dart';
import 'package:mila/core/supabase.dart';
import 'package:mila/domain/date.dart';
import 'package:mila/domain/safety.dart';
import 'package:mila/features/report/data/supabase_safety_repository.dart';

import 'date_day_support.dart';
import 'intros_support.dart';
import 'support/stack.dart';

Matcher _rule(String code) =>
    throwsA(isA<RuleError>().having((e) => e.code, 'code', code));

void main() {
  group('the date day', skip: noStack, () {
    late SupabaseClient service;
    late String venue;
    final members = <Member>[];
    Object? siteBefore;

    Future<Member> member(String name, String gender) async {
      final made = await Member.create();
      members.add(made);
      await prepare(service, made.id, name: name, gender: gender);
      return made;
    }

    SupabaseSafetyRepository repository(Member of) => SupabaseSafetyRepository(
      of.rpc,
      scratchCache(),
      PhotoUrls(SupabasePhotoSigner(of.rpc), DateTime.now),
    );

    setUpAll(() async {
      service = serviceClient();
      venue = await testVenue(service);
      siteBefore = (await service
          .from('app_config')
          .select('value')
          .eq('key', 'site_url')
          .single())['value'];
      await service
          .from('app_config')
          .update({'value': 'https://site.test'})
          .eq('key', 'site_url');
    });
    tearDownAll(() async {
      await service
          .from('app_config')
          .update({'value': siteBefore})
          .eq('key', 'site_url');
      for (final made in members) {
        await made.remove();
      }
      await service.dispose();
    });

    test('share, check in, stop sharing', () async {
      final asha = await member('Asha', 'woman');
      final ravi = await member('Ravi', 'man');
      final date = await bookedDate(
        service,
        venue,
        asha.id,
        ravi.id,
        startsAt: DateTime.now().add(const Duration(minutes: 20)),
      );
      final safety = repository(asha);

      expect(await safety.sharedUntil(date.dateId), isNull);
      final link = await safety.createShareLink(date.dateId);
      expect(link.url, startsWith('https://site.test/s/'));
      final until = await safety.sharedUntil(date.dateId);
      expect(until, isNotNull);
      expect(until!.isAtSameMomentAs(link.expiresAt), isTrue);

      // Check-in opens when the date does.
      await expectLater(
        safety.checkin(date.dateId, CheckinAnswer.allGood),
        _rule('not_today'),
      );
      await date.startAt(
        service,
        DateTime.now().subtract(const Duration(minutes: 1)),
      );
      final okay = await safety.checkin(date.dateId, CheckinAnswer.allGood);
      expect(okay.checkin.answer, CheckinAnswer.allGood);
      expect(okay.checkin.answeredAt, isNotNull);
      expect(okay.emergencyNumber, '112');
      final left = await safety.checkin(date.dateId, CheckinAnswer.left);
      expect(left.checkin.answer, CheckinAnswer.left);
      final help = await safety.checkin(date.dateId, CheckinAnswer.needHelp);
      expect(help.checkin.answer, CheckinAnswer.needHelp);

      await safety.revokeShareLink(date.dateId);
      expect(await safety.sharedUntil(date.dateId), isNull);
    });

    test('a check-in waits for the day, unless help was asked for', () async {
      final asha = await member('Asha', 'woman');
      final ravi = await member('Ravi', 'man');
      final date = await bookedDate(
        service,
        venue,
        asha.id,
        ravi.id,
        startsAt: DateTime.now().add(const Duration(days: 3)),
      );
      await expectLater(
        repository(asha).checkin(date.dateId, CheckinAnswer.allGood),
        _rule('not_today'),
      );
      // Help can be asked for at any time, and taken back.
      await repository(asha).checkin(date.dateId, CheckinAnswer.needHelp);
      final back = await repository(asha)
          .checkin(date.dateId, CheckinAnswer.allGood);
      expect(back.checkin.answer, CheckinAnswer.allGood);
    });

    test('feedback opens after the date and is taken once', () async {
      final asha = await member('Asha', 'woman');
      final ravi = await member('Ravi', 'man');
      final date = await bookedDate(
        service,
        venue,
        asha.id,
        ravi.id,
        startsAt: DateTime.now().add(const Duration(minutes: 30)),
      );
      const good = DateFeedback(
        otherShowedUp: true,
        meetAgain: MeetAgain.notSure,
        matchedProfile: MatchedProfile.mostly,
        feltSafe: true,
        comment: 'Good coffee.',
      );
      await expectLater(
        repository(asha).submitFeedback(date.dateId, good),
        _rule('too_early'),
      );
      await date.startAt(
        service,
        DateTime.now().subtract(const Duration(hours: 4)),
      );
      final sent = await repository(asha).submitFeedback(date.dateId, good);
      expect(sent.bothYes, isNot(true));
      await expectLater(
        repository(asha).submitFeedback(date.dateId, good),
        _rule('already_submitted'),
      );
      // A no-show needs no other answers.
      await repository(
        ravi,
      ).submitFeedback(date.dateId, const DateFeedback(otherShowedUp: false));
    });

    test('one said not to have come answers that', () async {
      final asha = await member('Asha', 'woman');
      final ravi = await member('Ravi', 'man');
      final date = await bookedDate(
        service,
        venue,
        asha.id,
        ravi.id,
        startsAt: DateTime.now().add(const Duration(minutes: 30)),
      );
      await date.startAt(
        service,
        DateTime.now().subtract(const Duration(hours: 4)),
      );
      await expectLater(
        repository(ravi).answerNoShow(date.dateId, wasThere: true),
        _rule('not_asked'),
      );
      await repository(
        asha,
      ).submitFeedback(date.dateId, const DateFeedback(otherShowedUp: false));
      final card = await repository(
        ravi,
      ).answerNoShow(date.dateId, wasThere: false, note: 'My train stopped.');
      expect(card.missed!.state, MissedState.confirmed);
      expect(card.missed!.wasThere, isFalse);
      expect(card.missed!.pausedUntil, isNotNull);
      await expectLater(
        repository(ravi).answerNoShow(date.dateId, wasThere: true),
        _rule('already_submitted'),
      );
    });
  });
}
