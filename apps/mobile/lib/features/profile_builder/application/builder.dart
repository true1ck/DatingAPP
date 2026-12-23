/// The member's photos and answers, and what can be done with them.
library;

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:mila/core/analytics.dart';
import 'package:mila/core/errors.dart';
import 'package:mila/core/session.dart';
import 'package:mila/data/providers.dart';
import 'package:mila/domain/enums.dart';

/// A profile holds at most this many photos, and needs this many to be sent.
const photoLimit = 6;
const photosNeeded = 3;
const promptSlots = 3;

@immutable
final class BuilderData {
  const new({
    required this.me,
    required this.photos,
    required this.answers,
    required this.prompts,
  });

  final OwnProfile me;

  /// In the order they are shown to others.
  final List<OwnPhoto> photos;
  final List<ProfilePrompt> answers;

  /// The prompts that can be picked.
  final List<Prompt> prompts;

  ProfilePrompt? answerAt(int position) =>
      answers.where((answer) => answer.position == position).firstOrNull;

  String? questionOf(String promptId) =>
      prompts.where((prompt) => prompt.id == promptId).firstOrNull?.question;

  bool get hasEnoughPhotos =>
      photos.where((p) => p.moderation != ModerationStatus.rejected).length >=
      photosNeeded;

  bool get hasMainPhoto =>
      photos.isNotEmpty &&
      photos.first.position == 0 &&
      photos.first.moderation != ModerationStatus.rejected;

  bool get hasEnoughAnswers =>
      answers.where((a) => a.moderation != ModerationStatus.rejected).length >=
      promptSlots;

  BuilderData withPhotos(List<OwnPhoto> value) =>
      BuilderData(me: me, photos: value, answers: answers, prompts: prompts);
}

final AsyncNotifierProvider<BuilderNotifier, BuilderData> builderProvider =
    AsyncNotifierProvider.autoDispose<BuilderNotifier, BuilderData>(
      BuilderNotifier.new,
    );

class BuilderNotifier extends AsyncNotifier<BuilderData> {
  @override
  Future<BuilderData> build() {
    ref.watch(sessionProvider.select((session) => session.userId));
    return _read(ref.watch(profileRepositoryProvider));
  }

  Future<BuilderData> _read(ProfileRepository repository) async {
    final results = await Future.wait<Object>([
      repository.me(),
      repository.photos(),
      repository.myPrompts(),
      repository.prompts(),
    ]);
    return BuilderData(
      me: results[0] as OwnProfile,
      photos: results[1] as List<OwnPhoto>,
      answers: results[2] as List<ProfilePrompt>,
      prompts: results[3] as List<Prompt>,
    );
  }

  /// Reads again, leaving what is on screen if that fails.
  Future<void> reload() async {
    try {
      final data = await _read(ref.read(profileRepositoryProvider));
      if (ref.mounted) state = AsyncData(data);
    } on AppError catch (error, stack) {
      if (ref.mounted) state = AsyncError(error, stack);
    }
  }

  /// Moves a photo to place [to]. It is shown there at once, and put back if
  /// the server says no.
  Future<Result<void>> move(String photoId, int to) async {
    final data = state.value;
    if (data == null) return const Ok(null);
    final order = [...data.photos];
    final from = order.indexWhere((photo) => photo.id == photoId);
    if (from < 0 || from == to || to < 0 || to >= order.length) {
      return const Ok(null);
    }
    order.insert(to, order.removeAt(from));
    state = AsyncData(data.withPhotos(order));
    return await _then(
      () => ref.read(profileRepositoryProvider).reorderPhotos([
        for (final photo in order) photo.id,
      ]),
    );
  }

  Future<Result<void>> delete(String photoId) =>
      _then(() => ref.read(profileRepositoryProvider).deletePhoto(photoId));

  Future<Result<void>> savePrompt({
    required int position,
    required String promptId,
    required String answer,
  }) => _then(
    () => ref
        .read(profileRepositoryProvider)
        .savePrompt(position: position, promptId: promptId, answer: answer),
  );

  /// Sends the profile for review.
  Future<Result<OnboardingState>> submit() async {
    final photos = state.value?.photos.length ?? 0;
    final result = await Result.guard(
      () => ref.read(profileRepositoryProvider).submitProfile(),
    );
    if (result is Ok<OnboardingState>) {
      ref.read(analyticsProvider).track(AnalyticsEvent.profileSubmitted, {
        'photo_count': photos,
      });
    } else {
      await reload();
    }
    return result;
  }

  Future<Result<void>> _then(Future<void> Function() change) async {
    final result = await Result.guard(change);
    await reload();
    return result;
  }
}
