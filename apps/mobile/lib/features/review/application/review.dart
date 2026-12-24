/// What the member sees while their profile is read, and when something in it
/// has to change.
library;

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:mila/core/analytics.dart';
import 'package:mila/core/session.dart';
import 'package:mila/data/providers.dart';
import 'package:mila/domain/enums.dart';

/// A photo or answer the reviewer turned down.
@immutable
final class Marked {
  const new({this.photoNumber, this.path, this.question, this.reason});

  /// Set for a photo: its place, counted from 1.
  final int? photoNumber;
  final String? path;

  /// Set for an answer.
  final String? question;
  final String? reason;
}

@immutable
final class ReviewData {
  const new({
    required this.firstName,
    this.note,
    this.marked = const [],
    this.refused = false,
  });

  final String firstName;

  /// The reviewer's words about the whole profile.
  final String? note;
  final List<Marked> marked;

  /// Refused for good: there is nothing to change and send again.
  final bool refused;
}

final AsyncNotifierProvider<ReviewNotifier, ReviewData> reviewProvider =
    AsyncNotifierProvider.autoDispose<ReviewNotifier, ReviewData>(
      ReviewNotifier.new,
    );

class ReviewNotifier extends AsyncNotifier<ReviewData> {
  @override
  Future<ReviewData> build() async {
    // A decision changes what there is to read.
    ref.watch(
      sessionProvider.select(
        (session) => session is SignedIn ? session.onboarding.state : null,
      ),
    );
    final lifecycle = AppLifecycleListener(onResume: ref.invalidateSelf);
    ref.onDispose(lifecycle.dispose);

    final repository = ref.watch(profileRepositoryProvider);
    final me = await repository.me();
    if (me.onboardingState != OnboardingState.rejected) {
      return ReviewData(firstName: me.firstName);
    }
    final photos = await repository.photos();
    final answers = await repository.myPrompts();
    final questions = {
      for (final prompt in await repository.prompts())
        prompt.id: prompt.question,
    };
    return ReviewData(
      firstName: me.firstName,
      note: me.reviewNote,
      refused: me.refused,
      marked: [
        for (final (index, photo) in photos.indexed)
          if (photo.moderation == ModerationStatus.rejected)
            Marked(
              photoNumber: index + 1,
              path: photo.storagePath,
              reason: photo.rejectionReason,
            ),
        for (final answer in answers)
          if (answer.moderation == ModerationStatus.rejected)
            Marked(
              question: questions[answer.promptId] ?? answer.answer,
              reason: answer.rejectionReason,
            ),
      ],
    );
  }
}

/// The decision last reported, so that it is counted once.
final reviewReportedProvider =
    NotifierProvider<ReviewReportedNotifier, OnboardingState?>(
      ReviewReportedNotifier.new,
    );

class ReviewReportedNotifier extends Notifier<OnboardingState?> {
  @override
  OnboardingState? build() {
    ref.watch(sessionProvider.select((session) => session.userId));
    return null;
  }

  void report(OnboardingState decision) {
    final name = switch (decision) {
      OnboardingState.approved => 'approved',
      OnboardingState.rejected => 'rejected',
      _ => null,
    };
    if (name == null || decision == state) return;
    state = decision;
    ref.read(analyticsProvider).track(AnalyticsEvent.profileReviewed, {
      'decision': name,
    });
  }
}
