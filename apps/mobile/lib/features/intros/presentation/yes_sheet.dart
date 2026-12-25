/// A yes, to the whole profile or to one photo or answer, with a short note.
library;

import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:mila/app/links.dart';
import 'package:mila/core/config.dart';
import 'package:mila/core/connectivity.dart';
import 'package:mila/core/error_text.dart';
import 'package:mila/core/errors.dart';
import 'package:mila/core/platform/platform.dart';
import 'package:mila/data/providers.dart';
import 'package:mila/features/intros/application/week.dart';
import 'package:mila/features/intros/presentation/words.dart';
import 'package:mila/l10n/app_localizations.dart';
import 'package:mila/ui/mila_ui.dart';

/// Used when the public settings have not arrived; the server decides anyway.
const _noteMax = 140;

class YesSheet extends ConsumerStatefulWidget {
  const new({
    required this.introId,
    this.type = YesTargetType.profile,
    this.targetId,
    super.key,
  });

  final String introId;
  final YesTargetType type;
  final String? targetId;

  @override
  ConsumerState<YesSheet> createState() => _YesSheetState();
}

class _YesSheetState extends ConsumerState<YesSheet> {
  final _note = TextEditingController();
  bool _sending = false;
  bool _sent = false;
  AppError? _error;

  /// The note that [_error] was about.
  String? _refused;
  late final Map<String, String> _drafts;

  @override
  void initState() {
    super.initState();
    _drafts = ref.read(noteDraftsProvider);
    _note
      ..text = _drafts[widget.introId] ?? ''
      ..addListener(_noteChanged);
  }

  void _noteChanged() {
    final text = _note.text;
    if (text.isEmpty) {
      _drafts.remove(widget.introId);
    } else {
      _drafts[widget.introId] = text;
    }
    // What was said about the old words is not about the new ones.
    if (_error != null && text.trim() != _refused) {
      setState(() => _error = null);
    }
  }

  @override
  void dispose() {
    _note.dispose();
    super.dispose();
  }

  /// The target, or the whole profile if that photo or answer has gone.
  YesTarget _target(PublicProfile? profile) {
    final id = widget.targetId;
    if (profile == null || id == null) return const YesTarget.profile();
    return switch (widget.type) {
      YesTargetType.prompt when profile.prompts.any((p) => p.id == id) =>
        YesTarget.prompt(id),
      YesTargetType.photo when profile.photos.any((p) => p.id == id) =>
        YesTarget.photo(id),
      _ => const YesTarget.profile(),
    };
  }

  Future<void> _send(Intro intro, YesTarget target) async {
    final router = GoRouter.of(context);
    final navigator = Navigator.of(context);
    final haptics = ref.read(hapticsProvider);
    final note = _note.text.trim();
    setState(() {
      _sending = true;
      _error = null;
    });
    final result = await ref
        .read(weekProvider.notifier)
        .sayYes(intro, target, note.isEmpty ? null : note);
    if (!mounted) return;
    switch (result) {
      case Ok(:final value):
        _drafts.remove(widget.introId);
        setState(() => _sent = true);
        // Going on closes the sheet too, in one step of the history.
        if (value.status == IntroStatus.mutual) {
          haptics.warning();
          router.go(Paths.book(intro.introId));
        } else {
          navigator.pop();
        }
      case Failed(:final error):
        setState(() {
          _sending = false;
          _refused = note;
          _error = error;
        });
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final colors = context.colors;
    final type = context.type;
    final intro = ref.watch(weekProvider).value?.byId(widget.introId);
    if (intro == null) {
      return MilaSheet(
        title: l10n.introsYesTitle,
        child: SkeletonRows(semanticLabel: l10n.introsLoading, count: 2),
      );
    }
    final name = intro.other.firstName;
    final profile = ref.watch(personProvider(intro.profileKey)).value;
    final target = _target(profile);
    final max = ref.watch(configProvider).value?.noteMaxChars ?? _noteMax;
    final open = intro.status == IntroStatus.open || _sent;
    final online = ref.watch(connectivityProvider);

    final quoted = switch (target.type) {
      YesTargetType.prompt => _QuotedPrompt(
        item: profile!.prompts.firstWhere((p) => p.id == target.id),
      ),
      YesTargetType.photo => Row(
        children: [
          MilaThumb(
            image: pictureOf(
              ref,
              profile!.photos.firstWhere((p) => p.id == target.id),
            ),
            initial: name,
            size: 64,
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Text(
              l10n.introsYesPhoto(name),
              style: type.bodyStrong.copyWith(color: colors.ink),
            ),
          ),
        ],
      ),
      YesTargetType.profile => Text(
        l10n.introsYesProfile(name),
        style: type.promptAnswer.copyWith(color: colors.ink),
      ),
    };

    return ListenableBuilder(
      listenable: _note,
      builder: (context, _) {
        final tooLong = _note.text.trim().runes.length > max;
        return MilaSheet(
          title: l10n.introsYesSheetTitle(name),
          actionsInRow: open,
          primaryAction: open
              ? YesButton(
                  label: l10n.introsSendYes,
                  loading: _sending,
                  onPressed: tooLong
                      ? null
                      : () => unawaited(_send(intro, target)),
                )
              : null,
          secondaryAction: MilaButton(
            label: open ? l10n.introsNotYet : l10n.coreClose,
            variant: MilaButtonVariant.text,
            onPressed: _sending ? null : () => Navigator.of(context).pop(),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              quoted,
              const SizedBox(height: 20),
              if (open)
                MilaField(
                  controller: _note,
                  label: l10n.introsNoteLabel,
                  hintText: l10n.introsNoteHint,
                  helperText: l10n.introsNoteHelper(name),
                  maxLength: max,
                  counterLabel: l10n.introsNoteCounter,
                  minLines: 2,
                  maxLines: null,
                  enabled: !_sending,
                ),
              if (_error case final error?)
                _Line(text: errorText(error, l10n), color: colors.danger)
              else if (!open)
                _Line(
                  text: switch (intro.status) {
                    IntroStatus.waiting => l10n.introsStatusWaiting,
                    IntroStatus.mutual => l10n.introsStatusMutual,
                    IntroStatus.expired => l10n.introsStatusExpired,
                    _ => l10n.introsStatusClosed,
                  },
                  color: colors.ink,
                )
              else if (!online)
                _Line(text: l10n.introsOfflineAnswer, color: colors.ink2),
            ],
          ),
        );
      },
    );
  }
}

class _QuotedPrompt extends StatelessWidget {
  const new({required this.item});

  final PromptItem item;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final type = context.type;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(item.question, style: type.label.copyWith(color: colors.ink2)),
        const SizedBox(height: 8),
        Text(item.answer, style: type.promptAnswer.copyWith(color: colors.ink)),
      ],
    );
  }
}

class _Line extends StatelessWidget {
  const new({required this.text, required this.color});

  final String text;
  final Color color;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(top: 12),
    child: Semantics(
      liveRegion: true,
      child: Text(text, style: context.type.body.copyWith(color: color)),
    ),
  );
}
