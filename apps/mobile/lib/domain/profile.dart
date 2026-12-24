/// The member's own profile, photos and prompts.
library;

import 'package:mila/domain/enums.dart';
import 'package:mila/domain/json.dart';
import 'package:mila/domain/onboarding.dart';

/// Own `profiles` row. The columns are named so that `select=*` is never used:
/// the server keeps some columns from members.
final class OwnProfile {
  new fromJson(Json json)
    : raw = json,
      id = json['id']! as String,
      firstName = json['first_name'] as String? ?? '',
      gender = wireOrNull(Gender.values, json['gender']),
      interestedIn = [
        for (final value in asStrings(json['interested_in']))
          ?wireOrNull(Gender.values, value),
      ],
      birthDate = json['birth_date'] as String?,
      cityCode = json['city_code'] as String?,
      areaId = json['area_id'] as String?,
      intent = wireOrNull(RelationshipIntent.values, json['intent']),
      jobTitle = json['job_title'] as String?,
      company = json['company'] as String?,
      education = json['education'] as String?,
      heightCm = asIntOrNull(json['height_cm']),
      languages = asStrings(json['languages']),
      religion = json['religion'] as String?,
      diet = wireOrNull(Diet.values, json['diet']),
      smoking = wireOrNull(Frequency.values, json['smoking']),
      drinking = wireOrNull(Frequency.values, json['drinking']),
      hasChildren = json['has_children'] as bool?,
      wantsChildren = wireOrNull(WantsChildren.values, json['wants_children']),
      onboardingState = wire(
        OnboardingState.values,
        json['onboarding_state'],
        OnboardingState.unknown,
      ),
      privatePhotos = json['private_photos'] == true,
      pausedAt = asTimeOrNull(json['paused_at']),
      invitesLeft = asIntOrNull(json['invites_left']) ?? 0,
      reviewNote = json['review_note'] as String?,
      refused = json['rejected_final_at'] != null,
      createdAt = asTime(json['created_at']),
      updatedAt = asTime(json['updated_at']);

  static const columns =
      'id,first_name,gender,interested_in,birth_date,city_code,area_id,'
      'intent,job_title,company,education,height_cm,languages,religion,diet,'
      'smoking,drinking,has_children,wants_children,onboarding_state,'
      'private_photos,paused_at,invites_left,review_note,rejected_final_at,'
      'created_at,updated_at';

  final Json raw;
  final String id;
  final String firstName;
  final Gender? gender;
  final List<Gender> interestedIn;

  /// `YYYY-MM-DD`.
  final String? birthDate;
  final String? cityCode;
  final String? areaId;
  final RelationshipIntent? intent;
  final String? jobTitle;
  final String? company;
  final String? education;
  final int? heightCm;
  final List<String> languages;
  final String? religion;
  final Diet? diet;
  final Frequency? smoking;
  final Frequency? drinking;
  final bool? hasChildren;
  final WantsChildren? wantsChildren;
  final OnboardingState onboardingState;
  final bool privatePhotos;
  final DateTime? pausedAt;
  final int invitesLeft;
  final String? reviewNote;

  /// Staff have refused the profile for good: it can't be sent in again.
  final bool refused;
  final DateTime createdAt;
  final DateTime updatedAt;

  /// The first required basics step still empty (1 name and gender, 2 who to
  /// meet, 3 area, 4 what you're looking for), or null when all are filled.
  int? get firstMissingBasicsStep {
    if (firstName.isEmpty || gender == null) return 1;
    if (interestedIn.isEmpty) return 2;
    if (cityCode == null || areaId == null) return 3;
    if (intent == null) return 4;
    return null;
  }
}

/// A `PATCH` of the own profile: only the fields that were set are sent, and
/// setting one to null clears it. `gender` and `cityCode` can be set once.
final class ProfileChanges {
  final Json _fields = {};

  Json toJson() => Map.unmodifiable(_fields);
  bool get isEmpty => _fields.isEmpty;

  void firstName(String value) => _fields['first_name'] = value;
  void gender(Gender value) => _fields['gender'] = value.wire;
  void interestedIn(Iterable<Gender> value) =>
      _fields['interested_in'] = [for (final g in value) g.wire];
  void cityCode(String value) => _fields['city_code'] = value;
  void areaId(String value) => _fields['area_id'] = value;
  void intent(RelationshipIntent value) => _fields['intent'] = value.wire;
  void jobTitle(String? value) => _fields['job_title'] = value;
  void company(String? value) => _fields['company'] = value;
  void education(String? value) => _fields['education'] = value;
  void heightCm(int? value) => _fields['height_cm'] = value;
  void languages(List<String> value) => _fields['languages'] = value;
  void religion(String? value) => _fields['religion'] = value;
  void diet(Diet? value) => _fields['diet'] = value?.wire;
  void smoking(Frequency? value) => _fields['smoking'] = value?.wire;
  void drinking(Frequency? value) => _fields['drinking'] = value?.wire;
  void hasChildren({required bool? value}) => _fields['has_children'] = value;
  void wantsChildren(WantsChildren? value) =>
      _fields['wants_children'] = value?.wire;
  void privatePhotos({required bool value}) =>
      _fields['private_photos'] = value;
}

final class OwnPhoto {
  new fromJson(Json json)
    : id = json['id']! as String,
      storagePath = json['storage_path']! as String,
      position = asInt(json['position']),
      width = asIntOrNull(json['width']),
      height = asIntOrNull(json['height']),
      hasFace = json['has_face'] as bool?,
      matchesSelfie = json['matches_selfie'] as bool?,
      moderation = wire(
        ModerationStatus.values,
        json['moderation'],
        ModerationStatus.pending,
      ),
      createdAt = asTime(json['created_at']),
      rejectionReason = json['rejection_reason'] as String?;

  static const columns =
      'id,user_id,storage_path,position,width,height,has_face,matches_selfie,'
      'moderation,created_at,rejection_reason';

  final String id;
  final String storagePath;

  /// 0 to 5; 0 is the main photo.
  final int position;
  final int? width;
  final int? height;
  final bool? hasFace;
  final bool? matchesSelfie;
  final ModerationStatus moderation;
  final DateTime createdAt;
  final String? rejectionReason;
}

enum UploadRejection implements Wire {
  noFace('no_face'),
  notMatchingSelfie('not_matching_selfie'),
  inappropriate('inappropriate'),
  tooLarge('too_large'),
  unsupportedFormat('unsupported_format'),
  other('other');

  new(this.wire);

  @override
  final String wire;
}

/// `photo-upload-complete`. A rejection is a normal answer, not an error.
final class PhotoUploadResult {
  new fromJson(Json json)
    : moderation = wire(
        ModerationStatus.values,
        json['moderation'],
        ModerationStatus.pending,
      ),
      reason = json['reason'] == null
          ? null
          : wire(UploadRejection.values, json['reason'], UploadRejection.other);

  final ModerationStatus moderation;
  final UploadRejection? reason;
}

/// A row of `prompts`, the list to pick from.
final class Prompt {
  new fromJson(Json json)
    : id = json['id']! as String,
      question = json['question']! as String,
      category = json['category'] as String? ?? '',
      sort = asIntOrNull(json['sort']) ?? 0;

  final String id;
  final String question;
  final String category;
  final int sort;
}

/// A row of the member's own `profile_prompts`.
final class ProfilePrompt {
  new fromJson(Json json)
    : id = json['id']! as String,
      promptId = json['prompt_id']! as String,
      answer = json['answer']! as String,
      position = asInt(json['position']),
      moderation = wire(
        ModerationStatus.values,
        json['moderation'],
        ModerationStatus.pending,
      ),
      rejectionReason = json['rejection_reason'] as String?,
      createdAt = asTime(json['created_at']),
      updatedAt = asTime(json['updated_at']);

  static const columns =
      'id,user_id,prompt_id,answer,position,moderation,rejection_reason,'
      'created_at,updated_at';

  final String id;
  final String promptId;
  final String answer;

  /// 0 to 2.
  final int position;
  final ModerationStatus moderation;
  final String? rejectionReason;
  final DateTime createdAt;
  final DateTime updatedAt;
}

/// Own `private_details` row.
final class PrivateDetails {
  new fromJson(Json json)
    : phoneE164 = json['phone_e164']! as String,
      email = json['email'] as String?,
      marketingOptIn = json['marketing_opt_in'] == true;

  static const columns = 'user_id,phone_e164,email,marketing_opt_in,updated_at';

  final String phoneE164;
  final String? email;
  final bool marketingOptIn;
}
