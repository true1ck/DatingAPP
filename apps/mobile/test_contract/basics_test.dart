/// The profile fields the basics screens write, and what they read.
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:mila/domain/enums.dart';
import 'package:mila/domain/options.dart';
import 'package:mila/domain/profile.dart';
import 'package:mila/features/basics/data/supabase_intro_rules.dart';
import 'package:mila/features/interview/data/supabase_onboarding_repository.dart';
import 'package:mila/features/profile_builder/data/supabase_profile_repository.dart';

import 'onboarding_support.dart';
import 'support/stack.dart';

void main() {
  group('the basics', skip: noStack, () {
    late Member member;
    setUp(() async => member = await verifiedMember());
    tearDown(() => member.remove());

    test('every field the screens offer is taken', () async {
      final onboarding = SupabaseOnboardingRepository(
        member.rpc,
        scratchCache(),
      );
      final profile = SupabaseProfileRepository(member.rpc, scratchCache());
      expect((await profile.me()).firstMissingBasicsStep, 1);

      final areas = await onboarding.areas(city);
      expect(areas, isNotEmpty);
      await onboarding.updateProfile(
        ProfileChanges()
          ..firstName('Asha')
          ..gender(Gender.woman),
      );
      await onboarding.updateProfile(
        ProfileChanges()..interestedIn([Gender.man, Gender.nonbinary]),
      );
      await onboarding.updateProfile(
        ProfileChanges()
          ..cityCode(city)
          ..areaId(areas.first.id),
      );
      await onboarding.updateProfile(
        ProfileChanges()..intent(RelationshipIntent.marriageOneToTwoYears),
      );
      expect((await profile.me()).firstMissingBasicsStep, isNull);

      await onboarding.updateProfile(
        ProfileChanges()
          ..heightCm(172)
          ..diet(Diet.jain)
          ..smoking(Frequency.never)
          ..drinking(Frequency.sometimes)
          ..hasChildren(value: false)
          ..wantsChildren(WantsChildren.open)
          ..languages(languageOptions.take(maxLanguages).toList())
          ..religion(religionOptions.first)
          ..jobTitle('Teacher')
          ..company(null)
          ..education('B.Com 2015-2019'),
      );
      final me = await profile.me();
      expect(me.heightCm, 172);
      expect(me.languages, hasLength(maxLanguages));
      expect(me.education, 'B.Com 2015-2019');
    });

    test('gender can be corrected until the profile is sent', () async {
      final onboarding = SupabaseOnboardingRepository(
        member.rpc,
        scratchCache(),
      );
      await onboarding.updateProfile(ProfileChanges()..gender(Gender.woman));
      await onboarding.updateProfile(ProfileChanges()..gender(Gender.man));
      await setProfile(member, {
        'profile_submitted_at': DateTime.now().toUtc().toIso8601String(),
      });
      await expectLater(
        onboarding.updateProfile(ProfileChanges()..gender(Gender.woman)),
        rule('protected_field'),
      );
    });

    test('whether same-gender introductions are open can be read', () async {
      expect(
        await SupabaseIntroRules(member.rpc).sameGenderOpen(city),
        isA<bool>(),
      );
      expect(
        await SupabaseIntroRules(member.rpc).sameGenderOpen(null),
        isA<bool>(),
      );
    });
  });
}
