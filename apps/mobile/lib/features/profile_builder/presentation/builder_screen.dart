/// Six photos and three answers: making the profile, and changing it later.
library;

import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:mila/app/links.dart';
import 'package:mila/core/config.dart';
import 'package:mila/core/error_text.dart';
import 'package:mila/core/errors.dart';
import 'package:mila/core/platform/platform.dart';
import 'package:mila/core/session.dart';
import 'package:mila/data/providers.dart';
import 'package:mila/domain/enums.dart';
import 'package:mila/features/profile_builder/application/builder.dart';
import 'package:mila/features/profile_builder/application/uploads.dart';
import 'package:mila/features/profile_builder/presentation/photo_grid.dart';
import 'package:mila/features/profile_builder/presentation/words.dart';
import 'package:mila/l10n/app_localizations.dart';
import 'package:mila/ui/mila_ui.dart';

class BuilderScreen extends ConsumerStatefulWidget {
  const new({this.editing = false, super.key});

  /// True under You, once the profile is live.
  final bool editing;

  @override
  ConsumerState<BuilderScreen> createState() => _BuilderScreenState();
}

class _BuilderScreenState extends ConsumerState<BuilderScreen> {
  bool _submitting = false;
  AppError? _submitError;

  Future<void> _submit() async {
    setState(() {
      _submitting = true;
      _submitError = null;
    });
    final result = await ref.read(builderProvider.notifier).submit();
    if (!mounted) return;
    switch (result) {
      case Ok():
        try {
          await goToNextStep(context, ref);
        } on AppError catch (error) {
          if (mounted) setState(() => _submitError = error);
        }
        if (mounted) setState(() => _submitting = false);
      case Failed(:final error):
        setState(() {
          _submitting = false;
          _submitError = error;
        });
    }
  }

  void _back(OnboardingState? state) {
    if (context.canPop()) return context.pop();
    context.go(
      widget.editing
          ? Paths.you
          : state == OnboardingState.rejected
          ? Paths.review
          : Paths.preferences,
    );
  }

  /// Someone still making a profile has no You tab: what they may need from it
  /// is here.
  Future<void> _help() {
    final l10n = AppLocalizations.of(context);
    final email = ref.read(configProvider).value?.supportEmail ?? '';
    final router = GoRouter.of(context);
    final session = ref.read(sessionProvider.notifier);
    final page = ref.read(hostedPageProvider);
    return showMilaSheet<void>(
      context,
      closeLabel: l10n.coreClose,
      builder: (sheet) {
        void leave(VoidCallback then) {
          Navigator.of(sheet).pop();
          then();
        }

        return MilaSheet(
          title: l10n.profileBuilderHelpTitle,
          closeLabel: l10n.coreClose,
          child: MilaRowGroup(
            children: [
              if (email.isNotEmpty)
                MilaRow(
                  title: l10n.profileBuilderEmailUs,
                  subtitle: email,
                  onTap: () => leave(
                    () => unawaited(
                      page.open(Uri(scheme: 'mailto', path: email)),
                    ),
                  ),
                ),
              MilaRow(
                title: l10n.youContactTitle,
                onTap: () =>
                    leave(() => unawaited(router.push(Paths.earlyContact))),
              ),
              MilaRow(
                title: l10n.profileBuilderUpdates,
                onTap: () =>
                    leave(() => unawaited(router.push(Paths.earlyUpdates))),
              ),
              MilaRow(
                title: l10n.profileBuilderSignOut,
                onTap: () => leave(() => unawaited(session.signOut())),
              ),
              MilaRow(
                title: l10n.profileBuilderDelete,
                danger: true,
                onTap: () =>
                    leave(() => unawaited(router.push(Paths.earlyDelete))),
              ),
            ],
          ),
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final builder = ref.watch(builderProvider);
    final data = builder.value;
    final state = data?.me.onboardingState;

    if (data == null) {
      final error = builder.error;
      return MilaScaffold(
        onBack: widget.editing ? () => _back(null) : null,
        backLabel: l10n.profileBuilderBack,
        body: Padding(
          padding: const EdgeInsets.only(top: 24),
          child: error == null
              ? SkeletonRows(semanticLabel: l10n.profileBuilderLoading)
              : ErrorBlock(
                  message: errorText(error, l10n),
                  retryLabel: l10n.coreRetry,
                  onRetry: () => ref.invalidate(builderProvider),
                ),
        ),
      );
    }

    final uploading = ref
        .watch(uploadsProvider)
        .any(
          (u) =>
              u.stage == UploadStage.queued || u.stage == UploadStage.sending,
        );
    final ready =
        data.hasEnoughPhotos && data.hasMainPhoto && data.hasEnoughAnswers;

    return MilaScaffold(
      onBack: () => _back(state),
      backLabel: l10n.profileBuilderBack,
      trailing: widget.editing
          ? null
          : MilaButton(
              label: l10n.profileBuilderHelp,
              variant: MilaButtonVariant.text,
              expand: false,
              onPressed: () => unawaited(_help()),
            ),
      notice: builder.hasError ? errorText(builder.error!, l10n) : null,
      onRefresh: () => ref.read(builderProvider.notifier).reload(),
      footer: widget.editing
          ? null
          : data.me.refused
          // Refused for good: sending it again is not offered.
          ? Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Padding(
                  padding: const EdgeInsets.only(bottom: 10),
                  child: Semantics(
                    liveRegion: true,
                    child: Text(
                      l10n.profileBuilderRefused,
                      style: context.type.body.copyWith(
                        color: context.colors.danger,
                      ),
                    ),
                  ),
                ),
                MilaButton(
                  label: l10n.profileBuilderWriteToUs,
                  onPressed: () => unawaited(context.push(Paths.earlyContact)),
                ),
              ],
            )
          : Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (_submitError case final error?)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 10),
                    child: Semantics(
                      liveRegion: true,
                      child: Text(
                        errorText(error, l10n),
                        style: context.type.body.copyWith(
                          color: context.colors.danger,
                        ),
                      ),
                    ),
                  ),
                MilaButton(
                  label: state == OnboardingState.rejected
                      ? l10n.profileBuilderResubmit
                      : l10n.profileBuilderSubmit,
                  loading: _submitting,
                  onPressed: ready && !uploading
                      ? () => unawaited(_submit())
                      : null,
                ),
              ],
            ),
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const SizedBox(height: 16),
          MilaHeading(
            title: widget.editing
                ? l10n.profileBuilderEditTitle
                : l10n.profileBuilderHeading,
            subtitle: widget.editing
                ? l10n.profileBuilderEditSubtitle
                : l10n.profileBuilderSubtitle,
          ),
          if (state == OnboardingState.rejected)
            if (data.me.reviewNote case final note? when note.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(top: 16),
                child: Text(
                  note,
                  style: context.type.bodyStrong.copyWith(
                    color: context.colors.danger,
                  ),
                ),
              ),
          _Label(l10n.profileBuilderPhotos),
          PhotoGrid(data: data, editing: widget.editing),
          _Label(l10n.profileBuilderPrompts),
          for (var position = 0; position < promptSlots; position++)
            _prompt(l10n, data, position),
          // What was turned down may be one of these, so they can be changed.
          if (!widget.editing &&
              state == OnboardingState.rejected &&
              !data.me.refused)
            ..._fixRows(l10n),
          if (widget.editing)
            ..._aboutRows(l10n, data)
          else
            ..._checks(l10n, data),
        ],
      ),
    );
  }

  Widget _prompt(AppLocalizations l10n, BuilderData data, int position) {
    final answer = data.answerAt(position);
    final rejected = answer?.moderation == ModerationStatus.rejected;
    final reason = answer?.rejectionReason;
    return MilaRow(
      key: ValueKey('prompt-$position'),
      kicker: answer == null
          ? null
          : moderationText(answer.moderation, data.me.onboardingState, l10n),
      title: answer == null
          ? l10n.profileBuilderPromptN(position + 1)
          : data.questionOf(answer.promptId) ??
                l10n.profileBuilderPromptN(position + 1),
      subtitle: answer == null
          ? l10n.profileBuilderAddAnswer
          : rejected && reason != null && reason.isNotEmpty
          ? '${answer.answer}\n$reason'
          : answer.answer,
      onTap: () => context.push(
        widget.editing
            ? Paths.editPrompt(position + 1)
            : Paths.prompt(position + 1),
      ),
    );
  }

  List<Widget> _checks(AppLocalizations l10n, BuilderData data) {
    StatusRow check(String label, {required bool done}) => StatusRow(
      label: label,
      status: done ? l10n.profileBuilderDone : l10n.profileBuilderToDo,
      tone: done ? StatusTone.done : StatusTone.active,
    );
    return [
      _Label(l10n.profileBuilderChecklist),
      check(l10n.profileBuilderNeedPhotos, done: data.hasEnoughPhotos),
      check(l10n.profileBuilderNeedMain, done: data.hasMainPhoto),
      check(l10n.profileBuilderNeedPrompts, done: data.hasEnoughAnswers),
      MilaRow(
        title: l10n.profileBuilderPreview,
        subtitle: l10n.profileBuilderPreviewNote,
        onTap: () => context.push(Paths.preview),
      ),
    ];
  }

  List<Widget> _fixRows(AppLocalizations l10n) => [
    _Label(l10n.profileBuilderAboutYou),
    MilaRow(
      title: l10n.profileBuilderMore,
      subtitle: l10n.profileBuilderMoreNote,
      onTap: () => context.push(Paths.profileBasics(5)),
    ),
  ];

  List<Widget> _aboutRows(AppLocalizations l10n, BuilderData data) {
    MilaRow row(String title, String path, {String? subtitle}) => MilaRow(
      title: title,
      subtitle: subtitle,
      onTap: () => context.push(path),
    );
    return [
      _Label(l10n.profileBuilderAboutYou),
      row(
        l10n.profileBuilderName,
        Paths.contact,
        subtitle: l10n.profileBuilderNameLocked(data.me.firstName),
      ),
      row(l10n.profileBuilderMeet, Paths.editBasics(2)),
      row(l10n.profileBuilderArea, Paths.editBasics(3)),
      row(l10n.profileBuilderIntent, Paths.editBasics(4)),
      row(l10n.profileBuilderMore, Paths.editBasics(5)),
      row(
        l10n.profileBuilderPreview,
        Paths.editPart('preview'),
        subtitle: l10n.profileBuilderPreviewNote,
      ),
    ];
  }
}

class _Label extends StatelessWidget {
  const new(this.text);

  final String text;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(top: 28, bottom: 8),
    child: Semantics(
      header: true,
      child: Text(
        text,
        style: context.type.label.copyWith(color: context.colors.ink2),
      ),
    ),
  );
}
