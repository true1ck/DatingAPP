/// Invite codes and the waitlist, against the real functions.
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:mila/domain/enums.dart';
import 'package:mila/domain/join.dart';
import 'package:mila/features/join/data/supabase_join_repository.dart';

import 'onboarding_support.dart';
import 'support/stack.dart';

void main() {
  group('invite codes', skip: noStack, () {
    openCity();

    late Member inviter;
    late Member member;
    setUp(() async {
      inviter = await Member.create();
      member = await consentedMember();
    });
    tearDown(() async {
      await member.remove();
      await inviter.remove();
    });

    test('a code is checked signed out and redeemed once', () async {
      final code = await invite(inviter);
      final anonymous = Caller.anonymous();
      addTearDown(anonymous.close);
      // Typed in small letters, as people do.
      final info = await SupabaseJoinRepository(anonymous.rpc)
          .checkCode(code.toLowerCase());
      expect(info.kind, CodeKind.invite);
      expect(info.cityCode, city);

      final join = SupabaseJoinRepository(member.rpc);
      final redeemed = await join.redeemCode(code);
      expect(redeemed.kind, CodeKind.invite);
      expect(redeemed.cityCode, city);
      expect((await join.redeemCode(code)).alreadyMember, isTrue);
      await expectLater(
        SupabaseJoinRepository(anonymous.rpc).checkCode(code),
        rule('code_used'),
      );
    });
  });

  group('the waitlist', skip: noStack, () {
    late Member member;
    setUp(() async => member = await consentedMember());
    tearDown(() => member.remove());

    test('is joined once and gives a place as a band', () async {
      final join = SupabaseJoinRepository(member.rpc);
      expect(await join.waitlist(), isNull);
      final joined = await join.joinWaitlist(
        cityCode: city,
        gender: Gender.woman,
      );
      expect(WaitBand.values, contains(joined.positionBand));

      final entry = await join.waitlist();
      expect(entry!.cityCode, city);
      expect(entry.gender, Gender.woman);
      expect(entry.admitted, joined.admitted);
      await expectLater(
        join.joinWaitlist(cityCode: city, gender: Gender.woman),
        rule('already_listed'),
      );
    });
  });
}
