import 'package:mila/domain/interview.dart';
import 'package:mila/domain/onboarding.dart';
import 'package:mila/domain/profile.dart';

export 'package:mila/domain/interview.dart';
export 'package:mila/domain/onboarding.dart';
export 'package:mila/domain/profile.dart' show OwnProfile, ProfileChanges;

/// Onboarding state, basics, interview and preferences. After any call that
/// moves onboarding on, call `sessionProvider.notifier.refresh()`.
abstract interface class OnboardingRepository {
  Future<Onboarding> onboarding();

  /// The youngest age taken, if this sign-in's own account was refused as
  /// under it; null otherwise. Answers for an account already erased.
  Future<int?> underAgeRefusal();

  /// Brings back an account deleted less than 30 days ago.
  Future<OnboardingState> restoreAccount();

  Future<List<Area>> areas(String cityCode);

  /// Active questions, in order.
  Future<List<InterviewQuestion>> questions();

  /// The member's answers by question id.
  Future<Map<String, InterviewAnswer>> answers();

  /// Exactly one of the three values, matching the question's kind.
  Future<void> saveAnswer(
    String questionId, {
    List<String>? choiceIds,
    int? scaleValue,
    String? written,
  });

  Future<List<Preference>> preferences();

  Future<PreferenceImpact> savePreferences(List<Preference> items);

  /// Fails with `incomplete`; the error's `fields` name what is missing.
  Future<OnboardingState> submitInterview();

  Future<void> updateProfile(ProfileChanges changes);
}
