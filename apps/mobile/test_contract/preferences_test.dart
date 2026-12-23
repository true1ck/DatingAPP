/// Preferences and the end of the interview, against the real functions.
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:mila/core/errors.dart';
import 'package:mila/domain/interview.dart';
import 'package:mila/features/interview/data/supabase_onboarding_repository.dart';

import 'onboarding_support.dart';
import 'support/stack.dart';

/// One of each shape the editors can build.
const _all = [
  Preference(
    attribute: PreferenceAttribute.age,
    importance: Importance.must,
    value: RangeValue(25, 35),
  ),
  Preference(
    attribute: PreferenceAttribute.height,
    importance: Importance.nice,
    value: RangeValue(150, 190),
  ),
  Preference(
    attribute: PreferenceAttribute.travelMinutes,
    importance: Importance.nice,
    value: MaxValue(45),
  ),
  Preference(
    attribute: PreferenceAttribute.intent,
    importance: Importance.nice,
    value: AnyOfValue(['serious', 'marriage_1_2y', 'marriage_open']),
  ),
  Preference(
    attribute: PreferenceAttribute.diet,
    importance: Importance.none,
    value: AnyOfValue(['veg', 'eggetarian', 'non_veg', 'vegan', 'jain']),
  ),
  Preference(
    attribute: PreferenceAttribute.smoking,
    importance: Importance.must,
    value: AnyOfValue(['never', 'sometimes', 'often']),
  ),
  Preference(
    attribute: PreferenceAttribute.drinking,
    importance: Importance.nice,
    value: AnyOfValue(['never']),
  ),
  Preference(
    attribute: PreferenceAttribute.children,
    importance: Importance.nice,
    value: ChildrenValue(hasChildren: false, anyOf: ['yes', 'open']),
  ),
  Preference(
    attribute: PreferenceAttribute.religion,
    importance: Importance.nice,
    value: AnyOfValue(['Hindu', 'Not religious']),
  ),
  Preference(
    attribute: PreferenceAttribute.languages,
    importance: Importance.nice,
    value: AnyOfValue(['English', 'Kannada']),
  ),
];

void main() {
  group('preferences', skip: noStack, () {
    late Member member;
    setUp(() async => member = await verifiedMember());
    tearDown(() => member.remove());

    test('every shape the editors build is kept', () async {
      final repository = SupabaseOnboardingRepository(
        member.rpc,
        scratchCache(),
      );
      // Nothing to save still answers with the numbers.
      expect(await repository.savePreferences(const []), isNotNull);
      final impact = await repository.savePreferences(_all);
      expect(impact.excludedShare.keys, contains(PreferenceAttribute.smoking));

      final saved = await repository.preferences();
      expect(
        {for (final p in saved) p.attribute: p.toJson()},
        {for (final p in _all) p.attribute: p.toJson()},
      );
    });

    test('finishing lists what is still missing', () async {
      final repository = SupabaseOnboardingRepository(
        member.rpc,
        scratchCache(),
      );
      await expectLater(
        repository.submitInterview(),
        throwsA(
          isA<RuleError>()
              .having((e) => e.code, 'code', 'incomplete')
              .having(
                (e) => e.fields,
                'fields',
                containsAll(['first_name', 'area_id', 'preferences']),
              ),
        ),
      );
    });
  });
}
