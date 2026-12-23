import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mila/app/links.dart';
import 'package:mila/core/error_text.dart';
import 'package:mila/core/errors.dart';
import 'package:mila/core/platform/platform.dart';
import 'package:mila/data/providers.dart';
import 'package:mila/features/interview/application/interview.dart';
import 'package:mila/features/interview/presentation/interview_views.dart';
import 'package:mila/l10n/app_localizations.dart';
import 'package:mila/ui/mila_ui.dart';

/// How long a single choice stays on screen before the next question.
const _advanceAfter = Duration(milliseconds: 250);

/// The last basics screen, which "back" on the first question returns to.
const _lastBasics = 5;

/// `/onboarding/interview/{step}`: one tapped question.
class QuestionScreen extends ConsumerWidget {
  const new({required this.step, super.key});

  final int step;

  @override
  Widget build(BuildContext context, WidgetRef ref) => InterviewLoader(
    builder: (context, interview) {
      final quick = interview.quick;
      if (quick.isEmpty) return const NoQuestions();
      if (step < 1 || step > quick.length) {
        // Past the last one: on to the written answers.
        scheduleMicrotask(() {
          if (context.mounted) {
            context.go(
              interview.written.isEmpty ? Paths.preferences : Paths.written(1),
            );
          }
        });
        return const MilaScaffold(body: SizedBox.shrink());
      }
      return _Question(
        key: ValueKey(quick[step - 1].id),
        step: step,
        interview: interview,
      );
    },
  );
}

class _Question extends ConsumerStatefulWidget {
  const new({required this.step, required this.interview, super.key});

  final int step;
  final Interview interview;

  @override
  ConsumerState<_Question> createState() => _QuestionState();
}

class _QuestionState extends ConsumerState<_Question> {
  late final InterviewQuestion _question =
      widget.interview.quick[widget.step - 1];
  late Set<String> _chosen = {
    ...?widget.interview.answers[_question.id]?.choiceIds,
  };
  late int? _scale = widget.interview.answers[_question.id]?.scaleValue;
  bool _busy = false;
  Object? _error;

  bool get _multi => _question.kind == QuestionKind.multi;
  bool get _answered => _chosen.isNotEmpty || _scale != null;

  void _back() => context.go(
    widget.step > 1
        ? Paths.interview(widget.step - 1)
        : Paths.basics(_lastBasics),
  );

  void _next() {
    final interview = widget.interview;
    context.go(
      widget.step < interview.quick.length
          ? Paths.interview(widget.step + 1)
          : interview.written.isNotEmpty
          ? Paths.written(1)
          : Paths.preferences,
    );
  }

  Future<void> _save({required bool moveOn}) async {
    if (_busy || !_answered) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await ref
          .read(interviewProvider.notifier)
          .save(
            _question.id,
            choiceIds: _scale == null ? [..._chosen] : null,
            scaleValue: _scale,
          );
      if (moveOn) {
        // Long enough to see what was picked; back undoes it.
        await Future<void>.delayed(_advanceAfter);
        if (mounted) _next();
      }
    } on AppError catch (error) {
      if (mounted) setState(() => _error = error);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _pick(Set<String> chosen) {
    ref.read(hapticsProvider).select();
    setState(() {
      _chosen = chosen;
      _error = null;
    });
    if (!_multi) unawaited(_save(moveOn: true));
  }

  void _point(int value) {
    ref.read(hapticsProvider).select();
    setState(() {
      _scale = value;
      _error = null;
    });
    unawaited(_save(moveOn: true));
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final colors = context.colors;
    final type = context.type;
    final total = widget.interview.questions.length;
    final showNext = _multi || _answered;
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _back();
      },
      child: MilaScaffold(
        onBack: _back,
        backLabel: l10n.interviewBack,
        stepLabel: l10n.interviewStep(widget.step, total),
        footer: !showNext && _error == null
            ? null
            : Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (_error case final error?)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 8),
                      child: Semantics(
                        liveRegion: true,
                        child: Text(
                          errorText(error, l10n),
                          style: type.small.copyWith(color: colors.danger),
                        ),
                      ),
                    ),
                  if (showNext)
                    MilaButton(
                      label: l10n.interviewNext,
                      loading: _busy,
                      onPressed: _answered
                          ? () => unawaited(
                              // A single choice is already saved when seen
                              // again; saving once more is harmless.
                              _save(moveOn: true),
                            )
                          : null,
                    ),
                ],
              ),
        body: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            ProgressLine(
              step: widget.step,
              total: total,
              semanticLabel: l10n.interviewProgress(widget.step, total),
            ),
            const SizedBox(height: 28),
            MilaHeading(
              title: _question.question,
              subtitle: _multi ? l10n.interviewChooseAny : null,
            ),
            const SizedBox(height: 24),
            ChoiceAnswer(
              question: _question,
              chosen: _chosen,
              scale: _scale,
              onChosen: _busy ? null : _pick,
              onScale: _busy ? null : _point,
            ),
          ],
        ),
      ),
    );
  }
}
