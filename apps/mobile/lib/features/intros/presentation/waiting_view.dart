/// The Intros tab when there is nobody to answer: paused, before matching
/// starts, between drops, or on hold.
library;

import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';
import 'package:mila/app/links.dart';
import 'package:mila/core/clock.dart';
import 'package:mila/core/error_text.dart';
import 'package:mila/core/errors.dart';
import 'package:mila/core/formats.dart';
import 'package:mila/core/platform/platform.dart';
import 'package:mila/data/providers.dart';
import 'package:mila/data/standing.dart';
import 'package:mila/features/intros/application/week.dart';
import 'package:mila/features/intros/presentation/standing_notes.dart';
import 'package:mila/features/intros/presentation/words.dart';
import 'package:mila/l10n/app_localizations.dart';
import 'package:mila/ui/mila_ui.dart';

/// Introductions are stopped: while staff check something, or because they
/// have suspended the account, which says what that means and how to appeal.
class OnHoldView extends ConsumerWidget {
  const new({required this.suspended, this.stale, super.key});

  final bool suspended;
  final String? stale;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    return MilaScaffold(
      notice: stale,
      onRefresh: () => ref.read(weekProvider.notifier).refresh(),
      body: Padding(
        padding: const EdgeInsets.only(top: 40),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            MilaHeading(
              title: suspended
                  ? l10n.introsAccountSuspendedTitle
                  : l10n.introsSuspendedTitle,
              subtitle: suspended
                  ? l10n.introsAccountSuspendedMessage
                  : l10n.introsSuspendedMessage,
            ),
            if (suspended) ...[
              const SizedBox(height: 24),
              MilaRowGroup(
                children: [
                  MilaRow(
                    title: l10n.introsSuspendedDates,
                    onTap: () => context.go(Paths.dates),
                  ),
                  MilaRow(
                    title: l10n.introsSuspendedMessages,
                    onTap: () => unawaited(context.push(Paths.messages)),
                  ),
                ],
              ),
            ],
          ],
        ),
      ),
      footer: MilaButton(
        label: suspended ? l10n.introsAppeal : l10n.introsContactSupport,
        variant: MilaButtonVariant.outline,
        onPressed: () => context.go(suspended ? Paths.appeal : Paths.contact),
      ),
    );
  }
}

class WaitingView extends ConsumerStatefulWidget {
  const new({required this.week, this.dates = const {}, this.stale, super.key});

  final WeekIntros week;

  /// The dates of the mutual introductions, by introduction.
  final Map<String, DateCard> dates;
  final String? stale;

  @override
  ConsumerState<WaitingView> createState() => _WaitingViewState();
}

class _WaitingViewState extends ConsumerState<WaitingView> {
  bool _resuming = false;
  AppError? _resumeError;

  Future<void> _resume() async {
    setState(() {
      _resuming = true;
      _resumeError = null;
    });
    final result = await ref.read(weekProvider.notifier).resume();
    if (!mounted) return;
    setState(() {
      _resuming = false;
      _resumeError = switch (result) {
        Failed(:final error) => error,
        Ok() => null,
      };
    });
  }

  Widget _head(
    BuildContext context,
    AppLocalizations l10n,
    Standing? standing,
  ) {
    final week = widget.week;
    if (week.paused) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          MilaHeading(
            title: l10n.introsPausedTitle,
            subtitle: l10n.introsPausedMessage,
            large: true,
          ),
          if (_resumeError case final error?)
            Padding(
              padding: const EdgeInsets.only(top: 12),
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
          const SizedBox(height: 20),
          MilaButton(
            label: l10n.introsResume,
            loading: _resuming,
            onPressed: () => unawaited(_resume()),
          ),
        ],
      );
    }
    if (week.pausedUntil case final until?) {
      final day = DateFormat(
        'EEEE d MMMM',
        l10n.localeName,
      ).format(toIst(until));
      if (standing?.pauseReason == PauseReason.cancellations) {
        return MilaHeading(
          title: l10n.introsCancelledTitle,
          subtitle: l10n.introsCancelledMessage(day),
          large: true,
        );
      }
      return MilaHeading(
        title: l10n.introsMissedTitle,
        subtitle: switch (week.pauseQuestion) {
          PauseQuestion.open => l10n.introsMissedMessage(day),
          PauseQuestion.checking => l10n.introsMissedChecking(day),
          null => l10n.introsMissedDecided(day),
        },
        large: true,
      );
    }
    if (!week.matchingOpen) {
      final city = ref.watch(cityNameProvider).value;
      return MilaHeading(
        title: l10n.introsNotOpenTitle(city ?? l10n.introsYourCity),
        subtitle: l10n.introsNotOpenMessage,
        large: true,
      );
    }
    if (standing?.matchingAges case final ages?) {
      return MilaHeading(
        title: l10n.introsAgesTitle,
        subtitle: l10n.introsAgesMessage(ages.min, ages.max),
        large: true,
      );
    }
    final next = week.nextDropAt;
    final notify = ref.watch(pushProvider).available
        ? l10n.introsWillNotify
        : l10n.introsCheckBack;
    final soon = next == null
        ? null
        : l10n.introsInDays(daysUntil(next, ref.watch(clockProvider)()));
    final date = next == null ? null : nextDropDate(next, l10n);

    if (week.lastDrop?.outcome == DropOutcome.noStrongMatch) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          MilaHeading(
            title: l10n.introsNoMatchTitle,
            subtitle: l10n.introsNoMatchMessage,
            large: true,
          ),
          if (date != null) ...[
            const SizedBox(height: 28),
            MilaHeading(
              kicker: l10n.introsNextKicker,
              title: date,
              subtitle: '${soon!} $notify',
            ),
          ],
          const SizedBox(height: 12),
          MilaButton(
            label: l10n.introsReviewMusts,
            variant: MilaButtonVariant.outline,
            expand: false,
            onPressed: () => context.go(Paths.myPreferences),
          ),
        ],
      );
    }
    // Ones made by hand count too: the next are not their first.
    final first = week.lastDrop == null && !week.hadIntros;
    final kicker = first ? l10n.introsFirstKicker : l10n.introsNextKicker;
    return MilaHeading(
      kicker: kicker,
      title: date ?? kicker,
      subtitle: [?soon, if (first) l10n.introsFirstMessage, notify].join(' '),
      large: true,
    );
  }

  Widget _past(AppLocalizations l10n, Intro intro) {
    final name = intro.other.firstName;
    final passed = intro.myResponse?.kind == ResponseKind.pass;
    final expired = intro.status == IntroStatus.expired;
    final reason = intro.myResponse?.passReason;
    final date = intro.status == IntroStatus.mutual
        ? widget.dates[intro.introId]
        : null;
    if (date != null) {
      return MilaRow(
        key: ValueKey(intro.introId),
        leading: MilaThumb(
          image: pictureOf(ref, intro.other.photo),
          initial: name,
          muted: true,
        ),
        title: date.step == DateStep.cancelled
            ? l10n.introsPastCancelled(name)
            : l10n.introsPastMet(name),
        subtitle: date.meetAgain
            ? l10n.introsStatusMeetAgain
            : l10n.introsSeeDate,
        onTap: () => context.go(Paths.date(date.dateId)),
      );
    }
    return MilaRow(
      key: ValueKey(intro.introId),
      leading: MilaThumb(
        image: pictureOf(ref, intro.other.photo),
        initial: name,
        muted: true,
      ),
      title: passed
          ? l10n.introsPastPassed(name)
          : expired
          ? l10n.introsPastExpired(name)
          : l10n.introsPastClosed(name),
      subtitle: passed
          ? (reason == null ? null : passReasonLabel(reason, l10n))
          : expired
          ? l10n.introsStatusExpired
          : l10n.introsStatusClosed,
      // A profile that ran out of time can no longer be opened.
      onTap: expired ? null : () => context.go(Paths.intro(intro.introId)),
    );
  }

  /// One that is still on, listed while introductions are paused.
  Widget _current(AppLocalizations l10n, Intro intro) {
    final name = intro.other.firstName;
    final date = widget.dates[intro.introId];
    final mutual = intro.status == IntroStatus.mutual;
    return MilaRow(
      key: ValueKey(intro.introId),
      leading: MilaThumb(
        image: pictureOf(ref, intro.other.photo),
        initial: name,
      ),
      title: name,
      subtitle: mutual ? matchLine(date, l10n) : l10n.introsStatusWaiting,
      onTap: () => context.go(
        mutual ? matchPath(intro.introId, date) : Paths.intro(intro.introId),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final colors = context.colors;
    final type = context.type;
    final past = [
      for (final intro in widget.week.intros)
        if (!widget.dates.stillOn(intro)) intro,
    ];
    final current = [
      for (final intro in widget.week.intros)
        if (widget.dates.stillOn(intro)) intro,
    ];

    Widget label(String text) => Padding(
      padding: const EdgeInsets.only(top: 36, bottom: 6),
      child: Semantics(
        header: true,
        child: Text(text, style: type.label.copyWith(color: colors.ink2)),
      ),
    );

    final standing = ref.watch(standingProvider).value;
    final selfie = widget.week.paused ? null : standing?.newSelfie;
    // A selfie that holds introductions back is the news; there is no next
    // date to promise until it is in.
    final held = (selfie?.held ?? false) && widget.week.pausedUntil == null;

    return MilaScaffold(
      notice: widget.stale,
      onRefresh: () => ref.read(weekProvider.notifier).refresh(),
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const SizedBox(height: 40),
          if (selfie != null) ...[
            SelfieRequest(selfie),
            if (!held) const SizedBox(height: 40),
          ],
          if (!held) _head(context, l10n, standing),
          if (current.isNotEmpty) ...[
            label(l10n.introsStillOn),
            for (final intro in current) _current(l10n, intro),
          ],
          if (past.isNotEmpty) ...[
            label(l10n.introsRecent),
            for (final intro in past) _past(l10n, intro),
          ],
          label(l10n.introsMeanwhile),
          MilaRow(
            title: l10n.introsMeanwhileEvents,
            subtitle: l10n.introsMeanwhileEventsNote,
            onTap: () => context.go(Paths.events),
          ),
          MilaRow(
            title: l10n.introsMeanwhileProfile,
            subtitle: l10n.introsMeanwhileProfileNote,
            onTap: () => context.go(Paths.edit),
          ),
        ],
      ),
    );
  }
}
