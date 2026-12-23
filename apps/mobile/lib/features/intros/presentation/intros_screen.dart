/// The Intros tab: one screen, chosen from what the server says.
library;

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:mila/core/error_text.dart';
import 'package:mila/features/intros/application/week.dart';
import 'package:mila/features/intros/presentation/reveal_view.dart';
import 'package:mila/features/intros/presentation/stories_view.dart';
import 'package:mila/features/intros/presentation/waiting_view.dart';
import 'package:mila/l10n/app_localizations.dart';
import 'package:mila/ui/mila_ui.dart';

class IntrosScreen extends ConsumerWidget {
  const new({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final week = ref.watch(weekProvider);
    final data = week.value;

    if (data == null) {
      final error = week.error;
      return MilaScaffold(
        body: Padding(
          padding: const EdgeInsets.only(top: 32),
          child: error == null
              ? SkeletonRows(semanticLabel: l10n.introsLoading)
              : ErrorBlock(
                  message: errorText(error, l10n),
                  retryLabel: l10n.coreRetry,
                  onRetry: () => ref.invalidate(weekProvider),
                ),
        ),
      );
    }

    final stale = week.hasError ? l10n.introsCouldNotRefresh : null;
    if (data.suspended) return SuspendedView(stale: stale);

    final reveal = data.reveal;
    if (reveal != null && reveal.runId != ref.watch(openedDropProvider)) {
      final people = [
        for (final id in reveal.introIds)
          if (data.byId(id) case final intro? when intro.isLive) intro,
      ];
      if (people.isNotEmpty) {
        return RevealView(reveal: reveal, intros: people);
      }
    }

    final live = [
      for (final intro in data.intros)
        if (intro.isLive) intro,
    ];
    if (live.isNotEmpty) return StoriesView(intros: live);
    return WaitingView(week: data, stale: stale);
  }
}
