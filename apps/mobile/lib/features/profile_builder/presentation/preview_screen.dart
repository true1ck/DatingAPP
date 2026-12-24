/// Exactly what others see.
library;

import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:mila/app/links.dart';
import 'package:mila/core/error_text.dart';
import 'package:mila/core/errors.dart';
import 'package:mila/core/profile_data.dart';
import 'package:mila/data/providers.dart';
import 'package:mila/features/profile_builder/application/builder.dart';
import 'package:mila/features/profile_builder/application/preview.dart';
import 'package:mila/features/profile_builder/presentation/words.dart';
import 'package:mila/l10n/app_localizations.dart';
import 'package:mila/ui/mila_ui.dart';

class PreviewScreen extends ConsumerStatefulWidget {
  const new({this.editing = false, super.key});

  final bool editing;

  @override
  ConsumerState<PreviewScreen> createState() => _PreviewScreenState();
}

class _PreviewScreenState extends ConsumerState<PreviewScreen> {
  bool _submitting = false;
  AppError? _error;

  void _back() {
    if (context.canPop()) return context.pop();
    context.go(widget.editing ? Paths.edit : Paths.root);
  }

  Future<void> _submit() async {
    setState(() {
      _submitting = true;
      _error = null;
    });
    final result = await ref.read(builderProvider.notifier).submit();
    if (!mounted) return;
    var error = switch (result) {
      Ok() => null,
      Failed(:final error) => error,
    };
    if (error == null) {
      try {
        await goToNextStep(context, ref);
      } on AppError catch (failure) {
        error = failure;
      }
    }
    if (mounted) {
      setState(() {
        _submitting = false;
        _error = error;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final preview = ref.watch(previewProvider);
    final data = preview.value;
    if (data == null) {
      final error = preview.error;
      return MilaScaffold(
        onBack: _back,
        backLabel: l10n.profileBuilderBack,
        body: Padding(
          padding: const EdgeInsets.only(top: 24),
          child: error == null
              ? SkeletonRows(semanticLabel: l10n.profileBuilderLoading)
              : ErrorBlock(
                  message: errorText(error, l10n),
                  retryLabel: l10n.coreRetry,
                  onRetry: () => ref
                    ..invalidate(builderProvider)
                    ..invalidate(previewProvider),
                ),
        ),
      );
    }

    final builder = ref.watch(builderProvider).value;
    final state = builder?.me.onboardingState;
    final canSubmit =
        !widget.editing &&
        builder != null &&
        !builder.me.refused &&
        (state == OnboardingState.interviewDone ||
            state == OnboardingState.rejected) &&
        builder.hasEnoughPhotos &&
        builder.hasMainPhoto &&
        builder.hasEnoughAnswers;

    return ProfileView(
      data: profileViewData(
        data.profile,
        l10n: l10n,
        image: (picture) => ownPicture(ref, picture.path),
        notice: [
          l10n.profileBuilderPreviewNote,
          if (data.private) l10n.profileBuilderPreviewPrivate,
          if (data.pending) l10n.profileBuilderPreviewPending,
        ].join(' '),
      ),
      onBack: _back,
      backLabel: l10n.profileBuilderBack,
      footer: canSubmit
          ? _SubmitBar(
              label: state == OnboardingState.rejected
                  ? l10n.profileBuilderResubmit
                  : l10n.profileBuilderSubmit,
              loading: _submitting,
              error: _error == null ? null : errorText(_error!, l10n),
              onSubmit: () => unawaited(_submit()),
            )
          : null,
    );
  }
}

class _SubmitBar extends StatelessWidget {
  const new({
    required this.label,
    required this.loading,
    required this.error,
    required this.onSubmit,
  });

  final String label;
  final bool loading;
  final String? error;
  final VoidCallback onSubmit;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final side = context.screenPadding;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: colors.paper,
        border: Border(top: BorderSide(color: colors.hairline)),
      ),
      child: SafeArea(
        top: false,
        minimum: const EdgeInsets.only(bottom: 12),
        child: Center(
          heightFactor: 1,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: MilaSizes.content),
            child: Padding(
              padding: EdgeInsets.fromLTRB(side, 12, side, 0),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (error case final message?)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 10),
                      child: Semantics(
                        liveRegion: true,
                        child: Text(
                          message,
                          style: context.type.body.copyWith(
                            color: colors.danger,
                          ),
                        ),
                      ),
                    ),
                  MilaButton(
                    label: label,
                    loading: loading,
                    onPressed: onSubmit,
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
