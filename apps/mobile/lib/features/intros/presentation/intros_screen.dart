/// The Intros tab: one screen, chosen from what the server says.
library;

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:mila/app/links.dart';
import 'package:mila/core/connectivity.dart';
import 'package:mila/core/error_text.dart';
import 'package:mila/data/providers.dart';
import 'package:mila/data/standing.dart';
import 'package:mila/features/intros/application/week.dart';
import 'package:mila/features/intros/presentation/reveal_view.dart';
import 'package:mila/features/intros/presentation/standing_notes.dart';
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

    // With no connection at all the app says that itself.
    final stale =
        week.hasError || (data.saved && ref.watch(connectivityProvider))
        ? l10n.introsCouldNotRefresh
        : null;
    if (data.onHold) {
      return OnHoldView(suspended: data.suspended, stale: stale);
    }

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

    // Only a mutual yes has a date, so nothing else waits for them to be read.
    final dates = data.intros.any((intro) => intro.status == IntroStatus.mutual)
        ? ref.watch(introDatesProvider).value ?? const <String, DateCard>{}
        : const <String, DateCard>{};
    final live = [
      for (final intro in data.intros)
        if (dates.stillOn(intro)) intro,
    ];
    // Paused with nothing to answer: that is what the tab has to say, with
    // what is still on listed under it.
    final paused = data.paused || data.pausedUntil != null;
    final toAnswer = live.any((intro) => intro.status == IntroStatus.open);
    if (live.isNotEmpty && (toAnswer || !paused)) {
      final lapsed = [
        for (final intro in data.intros)
          if (intro.status == IntroStatus.expired && intro.myResponse == null)
            intro,
      ];
      final stories = StoriesView(intros: live, dates: dates, lapsed: lapsed);
      final asked = selfieBanner(
        ref.watch(standingProvider).value?.newSelfie,
        l10n,
      );
      if (asked == null) return stories;
      return Column(
        children: [
          SafeArea(
            bottom: false,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
              child: MilaBanner(
                message: asked,
                onTap: () => context.go(Paths.newSelfie),
              ),
            ),
          ),
          Expanded(
            child: MediaQuery.removePadding(
              context: context,
              removeTop: true,
              child: stories,
            ),
          ),
        ],
      );
    }
    return WaitingView(week: data, dates: dates, stale: stale);
  }
}
