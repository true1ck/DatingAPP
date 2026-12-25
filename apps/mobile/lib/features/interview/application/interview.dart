import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:mila/core/funnel.dart';
import 'package:mila/core/session.dart';
import 'package:mila/data/providers.dart';

/// The questions in the order the server counts them, and what has been
/// answered so far.
final class Interview {
  const new(this.questions, this.answers);

  final List<InterviewQuestion> questions;
  final Map<String, InterviewAnswer> answers;

  /// Answered with a tap: `/onboarding/interview/{step}`.
  List<InterviewQuestion> get quick => [
    for (final question in questions)
      if (question.kind != QuestionKind.written) question,
  ];

  /// Answered in words: `/onboarding/written/{n}`.
  List<InterviewQuestion> get written => [
    for (final question in questions)
      if (question.kind == QuestionKind.written) question,
  ];
}

final interviewProvider = AsyncNotifierProvider<InterviewNotifier, Interview>(
  InterviewNotifier.new,
);

class InterviewNotifier extends AsyncNotifier<Interview> {
  @override
  Future<Interview> build() async {
    // Another member has other answers.
    ref.watch(sessionProvider.select((session) => session.userId));
    // Refused while asked to agree again: read again once they have.
    ref.watch(sessionProvider.select((session) => session.heldForNotice));
    final repository = ref.watch(onboardingRepositoryProvider);
    final (questions, answers) = await (
      repository.questions(),
      repository.answers(),
    ).wait;
    return Interview(questions, answers);
  }

  /// Saves one answer and reads onboarding again, so that the router allows the
  /// next step. Throws `AppError`.
  Future<void> save(
    String questionId, {
    List<String>? choiceIds,
    int? scaleValue,
    String? written,
  }) async {
    await ref
        .read(onboardingRepositoryProvider)
        .saveAnswer(
          questionId,
          choiceIds: choiceIds,
          scaleValue: scaleValue,
          written: written,
        );
    // Times the interview, not a later change of an answer.
    if (ref.read(sessionProvider)
        case SignedIn(:final userId, :final onboarding)
        when onboarding.state == OnboardingState.idVerified) {
      unawaited(ref.read(funnelProvider).interviewAnswered(userId));
    }
    if (state.value case final now?) {
      state = AsyncData(
        Interview(now.questions, {
          ...now.answers,
          questionId: InterviewAnswer.fromJson({
            'question_id': questionId,
            'choice_ids': choiceIds,
            'scale_value': scaleValue,
            'written': written,
          }),
        }),
      );
    }
    await ref.read(sessionProvider.notifier).refresh();
  }
}
