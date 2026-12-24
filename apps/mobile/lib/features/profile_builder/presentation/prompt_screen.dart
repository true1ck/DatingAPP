/// One of the three answers: pick a question, write 10 to 200 characters.
library;

import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:mila/app/links.dart';
import 'package:mila/core/error_text.dart';
import 'package:mila/core/errors.dart';
import 'package:mila/domain/enums.dart';
import 'package:mila/features/profile_builder/application/builder.dart';
import 'package:mila/l10n/app_localizations.dart';
import 'package:mila/ui/mila_ui.dart';

/// The server's limits, so that the member hears of them before sending.
const answerMin = 10;
const answerMax = 200;

class PromptScreen extends ConsumerStatefulWidget {
  const new({required this.position, this.editing = false, super.key});

  /// 0 to 2.
  final int position;
  final bool editing;

  @override
  ConsumerState<PromptScreen> createState() => _PromptScreenState();
}

class _PromptScreenState extends ConsumerState<PromptScreen> {
  final _answer = TextEditingController();
  String? _promptId;
  bool _filled = false;
  bool _saving = false;
  AppError? _error;

  @override
  void dispose() {
    _answer.dispose();
    super.dispose();
  }

  void _leave() => context.canPop()
      ? context.pop()
      : context.go(widget.editing ? Paths.edit : Paths.profile);

  /// Starts from what is already there, once.
  void _fill(BuilderData data) {
    if (_filled) return;
    _filled = true;
    final answer = data.answerAt(widget.position);
    if (answer == null) return;
    _promptId = answer.promptId;
    _answer.text = answer.answer;
  }

  Future<void> _choose(BuilderData data) async {
    final l10n = AppLocalizations.of(context);
    final used = {
      for (final answer in data.answers)
        if (answer.position != widget.position) answer.promptId,
    };
    final chosen = await showMilaSheet<String>(
      context,
      closeLabel: l10n.coreClose,
      builder: (context) => PickerSheet(
        title: l10n.profileBuilderChoosePrompt,
        searchLabel: l10n.profileBuilderSearchPrompts,
        emptyLabel: l10n.profileBuilderNoPrompts,
        options: [
          for (final prompt in data.prompts)
            if (!used.contains(prompt.id))
              PickerOption(value: prompt.id, label: prompt.question),
        ],
        selected: {?_promptId},
        onDone: (value) => Navigator.of(context).pop(value.first),
      ),
    );
    if (chosen == null || !mounted) return;
    setState(() {
      _promptId = chosen;
      _error = null;
    });
  }

  Future<void> _save(String promptId) async {
    setState(() {
      _saving = true;
      _error = null;
    });
    final result = await ref
        .read(builderProvider.notifier)
        .savePrompt(
          position: widget.position,
          promptId: promptId,
          answer: _answer.text.trim(),
        );
    if (!mounted) return;
    switch (result) {
      case Ok():
        _leave();
      case Failed(:final error):
        setState(() {
          _saving = false;
          _error = error;
        });
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final colors = context.colors;
    final type = context.type;
    final builder = ref.watch(builderProvider);
    final data = builder.value;

    if (data == null) {
      final error = builder.error;
      return MilaScaffold(
        onBack: _leave,
        backLabel: l10n.profileBuilderBack,
        body: error == null
            ? SkeletonRows(semanticLabel: l10n.profileBuilderLoading, count: 2)
            : ErrorBlock(
                message: errorText(error, l10n),
                retryLabel: l10n.coreRetry,
                onRetry: () => ref.invalidate(builderProvider),
              ),
      );
    }
    _fill(data);
    final promptId = _promptId;
    final question = promptId == null ? null : data.questionOf(promptId);

    return ListenableBuilder(
      listenable: _answer,
      builder: (context, _) {
        final length = _answer.text.trim().runes.length;
        final fits = length >= answerMin && length <= answerMax;
        final saved = data.answerAt(widget.position);
        final turnedDown = saved?.moderation == ModerationStatus.rejected
            ? saved!.rejectionReason ?? l10n.profileBuilderRejected
            : null;
        final replacing =
            saved != null &&
            saved.moderation == ModerationStatus.approved &&
            data.me.onboardingState.isMember &&
            (saved.answer != _answer.text.trim() || saved.promptId != promptId);
        return MilaScaffold(
          onBack: _leave,
          backLabel: l10n.profileBuilderBack,
          footer: MilaButton(
            label: l10n.profileBuilderSave,
            loading: _saving,
            onPressed: promptId != null && fits
                ? () => unawaited(_save(promptId))
                : null,
          ),
          body: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const SizedBox(height: 16),
              MilaHeading(
                title: l10n.profileBuilderPromptN(widget.position + 1),
              ),
              // Why the saved answer was not accepted, where it is rewritten.
              if (turnedDown != null)
                Padding(
                  padding: const EdgeInsets.only(top: 12),
                  child: Text(
                    turnedDown,
                    style: type.bodyStrong.copyWith(color: colors.danger),
                  ),
                ),
              const SizedBox(height: 16),
              MilaRow(
                title: question ?? l10n.profileBuilderChoosePrompt,
                onTap: _saving ? null : () => unawaited(_choose(data)),
              ),
              const SizedBox(height: 24),
              MilaField(
                controller: _answer,
                label: l10n.profileBuilderAnswerLabel,
                hintText: l10n.profileBuilderAnswerHint,
                helperText: l10n.profileBuilderAnswerHelper(answerMin),
                maxLength: answerMax,
                counterLabel: l10n.profileBuilderAnswerCounter,
                minLines: 3,
                maxLines: null,
                enabled: !_saving,
              ),
              if (_error case final error?)
                Padding(
                  padding: const EdgeInsets.only(top: 12),
                  child: Semantics(
                    liveRegion: true,
                    child: Text(
                      errorText(error, l10n),
                      style: type.body.copyWith(color: colors.danger),
                    ),
                  ),
                )
              else if (replacing)
                Padding(
                  padding: const EdgeInsets.only(top: 12),
                  child: Text(
                    l10n.profileBuilderKeptShowing,
                    style: type.body.copyWith(color: colors.ink2),
                  ),
                )
              else if (promptId == null && length > 0)
                Padding(
                  padding: const EdgeInsets.only(top: 12),
                  child: Text(
                    l10n.profileBuilderPickFirst,
                    style: type.body.copyWith(color: colors.ink2),
                  ),
                ),
            ],
          ),
        );
      },
    );
  }
}
