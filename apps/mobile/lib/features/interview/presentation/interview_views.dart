import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mila/core/error_text.dart';
import 'package:mila/data/providers.dart';
import 'package:mila/features/interview/application/interview.dart';
import 'package:mila/l10n/app_localizations.dart';
import 'package:mila/ui/mila_ui.dart';

/// The choices of a tapped question: one, several, or a point on a scale.
class ChoiceAnswer extends StatelessWidget {
  const new({
    required this.question,
    required this.chosen,
    required this.scale,
    required this.onChosen,
    required this.onScale,
    super.key,
  });

  final InterviewQuestion question;
  final Set<String> chosen;
  final int? scale;

  /// Null while saving.
  final ValueChanged<Set<String>>? onChosen;
  final ValueChanged<int>? onScale;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final options = question.options;
    final pick = onChosen;
    final point = onScale;
    switch (question.kind) {
      case QuestionKind.single:
        final index = options.indexWhere((o) => chosen.contains(o.id));
        return BigChoice(
          options: [for (final option in options) option.label],
          selected: index < 0 ? null : index,
          onSelected: pick == null ? null : (i) => pick({options[i].id}),
        );
      case QuestionKind.multi:
        return MilaChips(
          children: [
            for (final option in options)
              MilaChip(
                label: option.label,
                selected: chosen.contains(option.id),
                onSelected: pick == null
                    ? null
                    : (selected) => pick(
                        selected
                            ? {...chosen, option.id}
                            : chosen.difference({option.id}),
                      ),
              ),
          ],
        );
      case QuestionKind.scale:
        final value = scale;
        return BigChoice(
          options: [
            l10n.interviewScale1,
            l10n.interviewScale2,
            l10n.interviewScale3,
            l10n.interviewScale4,
            l10n.interviewScale5,
          ],
          selected: value == null ? null : value - 1,
          onSelected: point == null ? null : (i) => point(i + 1),
        );
      case QuestionKind.written || QuestionKind.unknown:
        return Text(
          l10n.interviewUnknownKind,
          style: context.type.body.copyWith(color: context.colors.ink2),
        );
    }
  }
}

/// Loading and failure around the questions.
class InterviewLoader extends ConsumerWidget {
  const new({required this.builder, this.onBack, super.key});

  final Widget Function(BuildContext context, Interview interview) builder;

  /// The way out while loading or after a failure.
  final VoidCallback? onBack;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final interview = ref.watch(interviewProvider);
    final value = interview.value;
    if (value != null) return builder(context, value);
    return MilaScaffold(
      onBack: onBack,
      backLabel: l10n.interviewBack,
      body: interview.hasError
          ? ErrorBlock(
              message: errorText(interview.error!, l10n),
              retryLabel: l10n.coreRetry,
              onRetry: () => ref.invalidate(interviewProvider),
            )
          : Padding(
              padding: const EdgeInsets.only(top: 24),
              child: SkeletonRows(semanticLabel: l10n.interviewLoading),
            ),
    );
  }
}

/// The server asked for an answer and sent nothing to ask.
class NoQuestions extends ConsumerWidget {
  const new({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    return MilaScaffold(
      body: Padding(
        padding: const EdgeInsets.only(top: 24),
        child: EmptyBlock(
          title: l10n.interviewNoQuestions,
          message: l10n.interviewNoQuestionsBody,
          actionLabel: l10n.coreRetry,
          onAction: () => ref.invalidate(interviewProvider),
        ),
      ),
    );
  }
}
