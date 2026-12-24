import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mila/app/links.dart';
import 'package:mila/core/error_text.dart';
import 'package:mila/core/session.dart';
import 'package:mila/l10n/app_localizations.dart';
import 'package:mila/ui/mila_ui.dart';

/// How many basics screens there are; the last one is optional.
const basicsSteps = 5;

/// The frame every step shares. While onboarding it counts the steps and goes
/// back one; from "Edit profile" it goes back there.
class BasicsFrame extends ConsumerWidget {
  const new({
    required this.step,
    required this.editing,
    required this.title,
    required this.children,
    required this.primaryLabel,
    required this.onPrimary,
    this.subtitle,
    this.busy = false,
    this.error,
    this.secondary,
    super.key,
  });

  final int step;
  final bool editing;
  final String title;
  final String? subtitle;
  final List<Widget> children;
  final String primaryLabel;
  final VoidCallback? onPrimary;
  final bool busy;

  /// Why the last save failed.
  final Object? error;
  final Widget? secondary;

  void _back(BuildContext context) {
    if (!editing) {
      context.go(Paths.basics(step - 1));
    } else if (context.canPop()) {
      context.pop();
    } else {
      context.go(Paths.edit);
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final first = !editing && step == 1;
    return PopScope(
      canPop: editing || first,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _back(context);
      },
      child: MilaScaffold(
        onBack: first ? null : () => _back(context),
        backLabel: l10n.basicsBack,
        stepLabel: editing ? null : l10n.basicsStep(step, basicsSteps),
        trailing: first
            ? MilaButton(
                label: l10n.basicsSignOut,
                variant: MilaButtonVariant.text,
                expand: false,
                onPressed: () =>
                    unawaited(ref.read(sessionProvider.notifier).signOut()),
              )
            : null,
        footer: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (error case final error?)
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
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
            MilaButton(
              label: primaryLabel,
              loading: busy,
              onPressed: onPrimary,
            ),
            ?secondary,
          ],
        ),
        body: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            MilaHeading(title: title, subtitle: subtitle),
            const SizedBox(height: 24),
            ...children,
          ],
        ),
      ),
    );
  }
}

/// A line that asks once before something that is not easily changed later.
Future<bool> confirmForever(
  BuildContext context, {
  required String title,
  required String body,
}) async {
  final l10n = AppLocalizations.of(context);
  final yes = await showMilaSheet<bool>(
    context,
    closeLabel: l10n.coreClose,
    builder: (context) => MilaSheet(
      title: title,
      primaryAction: MilaButton(
        label: l10n.basicsConfirm,
        onPressed: () => Navigator.of(context).pop(true),
      ),
      secondaryAction: MilaButton(
        label: l10n.basicsGoBack,
        variant: MilaButtonVariant.text,
        onPressed: () => Navigator.of(context).pop(false),
      ),
      child: Text(
        body,
        style: context.type.body.copyWith(color: context.colors.ink2),
      ),
    ),
  );
  return yes ?? false;
}

/// After a step: the next one while onboarding, back to the editor otherwise.
void leaveStep(
  BuildContext context, {
  required int step,
  required bool editing,
}) {
  if (!editing) {
    context.go(step < basicsSteps ? Paths.basics(step + 1) : Paths.root);
  } else if (context.canPop()) {
    context.pop();
  } else {
    context.go(Paths.edit);
  }
}
