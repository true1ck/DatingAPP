/// Members at the points of onboarding the contract tests start from.
library;

import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:mila/core/errors.dart';
import 'package:mila/domain/consent.dart';
import 'package:mila/features/consent/data/supabase_consent_repository.dart';
import 'package:mila/features/join/data/supabase_join_repository.dart';
import 'package:mila/features/system/data/supabase_config_repository.dart';

import 'support/stack.dart';

/// The city the seed has, and the tests use.
const String city = 'blr';

Matcher rule(String code) =>
    throwsA(isA<RuleError>().having((e) => e.code, 'code', code));

/// Opens [city] before a group. It is left open: test files run side by side,
/// and closing it again would pull it from under another one.
void openCity() => setUpAll(
  () => asAdmin(
    (admin) => admin.from('cities').update({'is_open': true}).eq('code', city),
  ),
);

/// Signed up, and has agreed to the notice.
Future<Member> consentedMember() async {
  final member = await Member.create();
  final version = (await SupabaseConfigRepository(
    member.rpc,
  ).publicConfig()).consentNoticeVersion;
  await SupabaseConsentRepository(member.rpc)
      .accept(noticeVersion: version, purposes: {ConsentPurpose.coreService});
  return member;
}

Future<void> setProfile(Member member, Map<String, Object?> fields) => asAdmin(
  (admin) => admin.from('profiles').update(fields).eq('id', member.id),
);

/// A fresh invite from a member already in [city].
Future<String> invite(Member inviter) async {
  await setProfile(inviter, {'city_code': city, 'onboarding_state': 'active'});
  final random = Random.secure();
  const letters = 'ABCDEFGHJKMNPQRSTUVWXYZ23456789';
  final code = List.generate(
    8,
    (_) => letters[random.nextInt(letters.length)],
  ).join();
  await asAdmin(
    (admin) =>
        admin.from('invites').insert({'code': code, 'inviter_id': inviter.id}),
  );
  return code;
}

/// Let in with an invite, which is what verification needs.
Future<({Member member, Member inviter})> admittedMember() async {
  final inviter = await Member.create();
  final code = await invite(inviter);
  final member = await consentedMember();
  await SupabaseJoinRepository(member.rpc).redeemCode(code);
  return (member: member, inviter: inviter);
}

/// Past the identity check, as the reviewer of a video call leaves someone.
Future<Member> verifiedMember() async {
  final member = await consentedMember();
  await setProfile(member, {
    'onboarding_state': 'id_verified',
    'birth_date': '1996-04-02',
  });
  return member;
}
