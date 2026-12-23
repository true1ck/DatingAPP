import 'dart:typed_data';

import 'package:mila/domain/onboarding.dart';
import 'package:mila/domain/person.dart';
import 'package:mila/domain/profile.dart';

export 'package:mila/domain/onboarding.dart' show OnboardingState;
export 'package:mila/domain/person.dart';
export 'package:mila/domain/profile.dart';

abstract interface class ProfileRepository {
  /// The own profile row. Cached; readable offline.
  Future<OwnProfile> me();

  Future<List<OwnPhoto>> photos();

  /// The prompts that can be picked.
  Future<List<Prompt>> prompts();

  Future<List<ProfilePrompt>> myPrompts();

  /// Uploads a 4:5 JPEG (longest side at most 2048, at most 8 MB) and has the
  /// server check it. [photoId] is a new UUID; keep it when retrying so the
  /// photo is added once.
  Future<PhotoUploadResult> uploadPhoto({
    required String photoId,
    required int position,
    required Uint8List jpeg,
  });

  /// Every photo id, in the new order.
  Future<void> reorderPhotos(List<String> photoIds);

  /// Deletes the photo and then its file.
  Future<void> deletePhoto(String photoId);

  Future<void> savePrompt({
    required int position,
    required String promptId,
    required String answer,
  });

  Future<OnboardingState> submitProfile();

  /// The own profile as others see it (`get_profile` with the own id).
  Future<PublicProfile> preview();
}
