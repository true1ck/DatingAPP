/// A pass, with one private reason.
library;

import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:mila/app/links.dart';
import 'package:mila/core/connectivity.dart';
import 'package:mila/core/error_text.dart';
import 'package:mila/core/errors.dart';
import 'package:mila/data/providers.dart';
import 'package:mila/features/intros/application/week.dart';
import 'package:mila/features/intros/presentation/words.dart';
import 'package:mila/l10n/app_localizations.dart';
import 'package:mila/ui/mila_ui.dart';

const List<PassReason> _reasons = [
  PassReason.attraction,
  PassReason.distance,
  PassReason.values_,
  PassReason.timing,
  PassReason.other,
  PassReason.preferNot,
];

class PassSheet extends ConsumerStatefulWidget {
  const new({required this.introId, this.leaveProfile = false, super.key});

  final String introId;

  /// Opened over the profile: afterwards there is nothing more to do there.
  final bool leaveProfile;

  @override
  ConsumerState<PassSheet> createState() => _PassSheetState();
}

class _PassSheetState extends ConsumerState<PassSheet> {
  PassReason? _reason;
  bool _sending = false;
  bool _sent = false;
  AppError? _error;

  Future<void> _send(Intro intro, PassReason reason) async {
    final router = GoRouter.of(context);
    final navigator = Navigator.of(context);
    setState(() {
      _sending = true;
      _error = null;
    });
    final result = await ref.read(weekProvider.notifier).pass(intro, reason);
    if (!mounted) return;
    switch (result) {
      case Ok():
        setState(() => _sent = true);
        // Leaving the profile closes the sheet too, in one step of the history.
        if (widget.leaveProfile) {
          router.go(Paths.intros);
        } else {
          navigator.pop();
        }
      case Failed(:final error):
        setState(() {
          _sending = false;
          _error = error;
        });
    }
  }

  /// Reporting is its own thing and records no pass.
  void _report(Intro intro) {
    final router = GoRouter.of(context);
    Navigator.of(context).pop();
    unawaited(
      router.push(
        Paths.report(
          context: ContextType.intro,
          contextId: intro.introId,
          userId: intro.other.id,
        ),
        extra: intro.other.firstName,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final colors = context.colors;
    final type = context.type;
    final intro = ref.watch(weekProvider).value?.byId(widget.introId);
    if (intro == null) {
      return MilaSheet(
        title: l10n.introsPassTitle,
        child: SkeletonRows(semanticLabel: l10n.introsLoading, count: 2),
      );
    }
    final open = intro.status == IntroStatus.open || _sent;
    final reason = _reason;
    final online = ref.watch(connectivityProvider);

    Widget line(String text, Color color) => Padding(
      padding: const EdgeInsets.only(top: 12),
      child: Semantics(
        liveRegion: true,
        child: Text(text, style: type.body.copyWith(color: color)),
      ),
    );

    return MilaSheet(
      title: l10n.introsPassSheetTitle(intro.other.firstName),
      // Passing can't be undone: a way out that says so.
      closeLabel: l10n.coreClose,
      primaryAction: open
          ? MilaButton(
              label: l10n.introsConfirmPass,
              loading: _sending,
              onPressed: reason == null
                  ? null
                  : () => unawaited(_send(intro, reason)),
            )
          : null,
      secondaryAction: MilaButton(
        label: l10n.introsFeltOff,
        variant: MilaButtonVariant.text,
        onPressed: _sending ? null : () => _report(intro),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            l10n.introsPassSheetSubtitle,
            style: type.body.copyWith(color: colors.ink2),
          ),
          const SizedBox(height: 8),
          if (open)
            for (final option in _reasons)
              RadioRow(
                title: passReasonLabel(option, l10n),
                selected: option == reason,
                onTap: _sending ? null : () => setState(() => _reason = option),
              ),
          if (_error case final error?)
            line(errorText(error, l10n), colors.danger)
          else if (!open)
            line(
              intro.status == IntroStatus.expired
                  ? l10n.introsStatusExpired
                  : l10n.introsStatusClosed,
              colors.ink,
            )
          else if (!online)
            line(l10n.introsOfflineAnswer, colors.ink2),
        ],
      ),
    );
  }
}
