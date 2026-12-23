/// Pieces the event screens share.
library;

import 'package:flutter/widgets.dart';
import 'package:go_router/go_router.dart';
import 'package:mila/app/links.dart';
import 'package:mila/core/error_text.dart';
import 'package:mila/core/errors.dart';
import 'package:mila/l10n/app_localizations.dart';
import 'package:mila/ui/mila_ui.dart';

/// Whether the server says there is no such event: cancelled or removed.
bool isGone(Object? error) => error is RuleError && error.code == 'not_found';

/// A line that is read out when it appears.
class SayLine extends StatelessWidget {
  const new(
    this.message, {
    this.danger = false,
    this.strong = false,
    super.key,
  });

  final String message;
  final bool danger;
  final bool strong;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final type = context.type;
    return Semantics(
      liveRegion: true,
      child: Text(
        message,
        style: (strong || danger ? type.bodyStrong : type.body).copyWith(
          color: danger ? colors.danger : colors.ink,
        ),
      ),
    );
  }
}

/// A back button's action: to where the member came from, else to [fallback].
void goBack(BuildContext context, String fallback) =>
    context.canPop() ? context.pop() : context.go(fallback);

/// The page of an event that could not be read, or has stopped being listed.
class EventMissing extends StatelessWidget {
  const new({
    required this.error,
    required this.onRetry,
    required this.onBack,
    super.key,
  });

  final Object error;
  final VoidCallback onRetry;
  final VoidCallback? onBack;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return MilaScaffold(
      onBack: onBack,
      backLabel: l10n.eventsBack,
      body: isGone(error)
          ? EmptyBlock(
              title: l10n.eventsGoneTitle,
              message: l10n.eventsGoneMessage,
              actionLabel: l10n.eventsGoneAction,
              onAction: () => context.go(Paths.events),
            )
          : ErrorBlock(
              message: errorText(error, l10n),
              retryLabel: l10n.coreRetry,
              onRetry: onRetry,
            ),
    );
  }
}

class EventLoading extends StatelessWidget {
  const new({required this.onBack, super.key});

  final VoidCallback? onBack;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return MilaScaffold(
      onBack: onBack,
      backLabel: l10n.eventsBack,
      body: SkeletonRows(semanticLabel: l10n.eventsLoading),
    );
  }
}
