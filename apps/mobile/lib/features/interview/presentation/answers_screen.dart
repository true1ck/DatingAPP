import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mila/app/links.dart';
import 'package:mila/core/error_text.dart';
import 'package:mila/core/errors.dart';
import 'package:mila/data/providers.dart';
import 'package:mila/features/interview/application/interview.dart';
import 'package:mila/features/interview/presentation/interview_views.dart';
import 'package:mila/features/interview/presentation/written_screen.dart';
import 'package:mila/l10n/app_localizations.dart';
import 'package:mila/ui/mila_ui.dart';

/// `/you/answers`: every question with what was said, each open to change.
class AnswersScreen extends ConsumerWidget {
  const new({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    void back() => context.canPop() ? context.pop() : context.go(Paths.you);
    return InterviewLoader(
      onBack: back,
      builder: (context, interview) => MilaScaffold(
        onBack: back,
        backLabel: l10n.interviewBack,
        onRefresh: () async => await ref.refresh(interviewProvider.future),
        body: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            MilaHeading(
              title: l10n.interviewAnswersTitle,
              subtitle: l10n.interviewAnswersHelp,
            ),
            const SizedBox(height: 20),
            if (interview.questions.isEmpty)
              EmptyBlock(
                title: l10n.interviewNoQuestions,
                message: l10n.interviewNoQuestionsBody,
              )
            else
              MilaRowGroup(
                children: [
                  for (final question in interview.questions)
                    MilaRow(
                      title: question.question,
                      subtitle: _summary(
                        question,
                        interview.answers[question.id],
                        l10n,
                      ),
                      onTap: () => unawaited(
                        _edit(context, question, interview.answers),
                      ),
                    ),
                ],
              ),
          ],
        ),
      ),
    );
  }

  static String _summary(
    InterviewQuestion question,
    InterviewAnswer? answer,
    AppLocalizations l10n,
  ) {
    if (answer == null) return l10n.interviewUnanswered;
    if (answer.written case final text?) return text;
    if (answer.scaleValue case final value?) {
      return [
        l10n.interviewScale1,
        l10n.interviewScale2,
        l10n.interviewScale3,
        l10n.interviewScale4,
        l10n.interviewScale5,
      ][(value - 1).clamp(0, 4)];
    }
    return [
      for (final option in question.options)
        if (answer.choiceIds?.contains(option.id) ?? false) option.label,
    ].join(', ');
  }

  Future<void> _edit(
    BuildContext context,
    InterviewQuestion question,
    Map<String, InterviewAnswer> answers,
  ) => showMilaSheet<void>(
    context,
    closeLabel: AppLocalizations.of(context).coreClose,
    builder: (context) =>
        _EditSheet(question: question, answer: answers[question.id]),
  );
}

class _EditSheet extends ConsumerStatefulWidget {
  const new({required this.question, required this.answer});

  final InterviewQuestion question;
  final InterviewAnswer? answer;

  @override
  ConsumerState<_EditSheet> createState() => _EditSheetState();
}

class _EditSheetState extends ConsumerState<_EditSheet> {
  late Set<String> _chosen = {...?widget.answer?.choiceIds};
  late int? _scale = widget.answer?.scaleValue;
  late final _text = TextEditingController(text: widget.answer?.written ?? '');
  bool _busy = false;
  Object? _error;

  bool get _written => widget.question.kind == QuestionKind.written;

  bool get _ready {
    if (_written) {
      final length = _text.text.trim().characters.length;
      return length >= minWritten && length <= maxWritten;
    }
    return _chosen.isNotEmpty || _scale != null;
  }

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await ref
          .read(interviewProvider.notifier)
          .save(
            widget.question.id,
            choiceIds: _written || _scale != null ? null : [..._chosen],
            scaleValue: _written ? null : _scale,
            written: _written ? _text.text.trim() : null,
          );
      if (mounted) Navigator.of(context).pop();
    } on AppError catch (error) {
      if (mounted) {
        setState(() {
          _busy = false;
          _error = error;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return MilaSheet(
      title: widget.question.question,
      primaryAction: MilaButton(
        label: l10n.interviewSave,
        loading: _busy,
        onPressed: _ready ? () => unawaited(_save()) : null,
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (_written)
            MilaField(
              controller: _text,
              label: l10n.interviewWrittenLabel,
              minLines: 4,
              maxLines: null,
              maxLength: maxWritten,
              counterLabel: l10n.interviewCounter,
              helperText: l10n.interviewWrittenHelp(minWritten),
              onChanged: (_) => setState(() => _error = null),
            )
          else
            ChoiceAnswer(
              question: widget.question,
              chosen: _chosen,
              scale: _scale,
              onChosen: (chosen) => setState(() => _chosen = chosen),
              onScale: (value) => setState(() => _scale = value),
            ),
          if (_error case final error?)
            Padding(
              padding: const EdgeInsets.only(top: 12),
              child: Semantics(
                liveRegion: true,
                child: Text(
                  errorText(error, l10n),
                  style: context.type.small.copyWith(
                    color: context.colors.danger,
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}
