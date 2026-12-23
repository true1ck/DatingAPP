/// The second tab: what needs doing, the next date, and the ones before.
library;

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:mila/app/links.dart';
import 'package:mila/core/clock.dart';
import 'package:mila/core/error_text.dart';
import 'package:mila/core/errors.dart';
import 'package:mila/core/formats.dart';
import 'package:mila/data/dates_revision.dart';
import 'package:mila/domain/date.dart';
import 'package:mila/features/dates/application/dates_providers.dart';
import 'package:mila/features/dates/presentation/date_actions.dart';
import 'package:mila/features/dates/presentation/date_parts.dart';
import 'package:mila/features/dates/presentation/date_words.dart';
import 'package:mila/l10n/app_localizations.dart';
import 'package:mila/ui/mila_ui.dart';

class DatesList extends ConsumerWidget {
  const new({this.selected, super.key});

  /// The date open beside the list in two panes.
  final String? selected;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final dates = ref.watch(datesProvider);
    return MilaScaffold(
      onRefresh: () async {
        ref.read(datesRevisionProvider.notifier).bump();
        try {
          await ref.read(datesProvider.future);
        } on AppError {
          // The page says what went wrong.
        }
      },
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          MilaHeading(title: l10n.datesTitle, large: true),
          const SizedBox(height: 16),
          AsyncView<DateList>(
            data: dates.value,
            errorMessage: dates.hasError ? errorText(dates.error!, l10n) : null,
            builder: (context, list) =>
                _Sections(list: list, selected: selected),
            loading: SkeletonRows(semanticLabel: l10n.datesLoading),
            retryLabel: l10n.coreRetry,
            onRetry: () => ref.invalidate(datesProvider),
            staleMessage: l10n.datesStale,
          ),
        ],
      ),
    );
  }
}

class _Sections extends ConsumerWidget {
  const new({required this.list, required this.selected});

  final DateList list;
  final String? selected;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final now = ref.watch(clockProvider)();
    if (list.upcoming.isEmpty && list.past.isEmpty) {
      return EmptyBlock(
        title: l10n.datesEmptyTitle,
        message: l10n.datesEmptyMessage,
      );
    }
    final on = [...list.upcoming.where(isOn)]
      ..sort((a, b) {
        final first = a.slot?.startsAt;
        final second = b.slot?.startsAt;
        if (first == null || second == null) return 0;
        return first.compareTo(second);
      });
    final next = on.isEmpty ? null : on.first;
    final waiting = [
      for (final date in list.upcoming)
        if (!isOn(date)) date,
    ];

    Widget rows(List<DateCard> dates, {bool past = false}) => MilaRowGroup(
      children: [
        for (final date in dates)
          _DateRow(
            date: date,
            line: stepLine(date, now, l10n),
            past: past,
            selected: date.dateId == selected,
          ),
      ],
    );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        if (waiting.isNotEmpty) ...[rows(waiting), const SizedBox(height: 28)],
        if (next != null) ...[
          _NextDate(date: next, selected: next.dateId == selected),
          const SizedBox(height: 28),
        ],
        if (on.length > 1) ...[
          _SectionLabel(l10n.datesSectionAlso),
          rows(on.sublist(1)),
          const SizedBox(height: 28),
        ],
        if (list.past.isNotEmpty) ...[
          _SectionLabel(l10n.datesSectionEarlier),
          rows(list.past, past: true),
        ],
      ],
    );
  }
}

class _SectionLabel extends StatelessWidget {
  const new(this.text);

  final String text;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: 6),
    child: Semantics(
      header: true,
      child: Text(
        text,
        style: context.type.label.copyWith(color: context.colors.ink2),
      ),
    ),
  );
}

/// Where a date in the list leads: choosing screens by introduction, the rest
/// by date.
String _pathOf(DateCard date) =>
    isChoosing(date) ? Paths.book(date.introId) : Paths.date(date.dateId);

class _Unread extends StatelessWidget {
  const new(this.count);

  final int count;

  @override
  Widget build(BuildContext context) => Semantics(
    label: AppLocalizations.of(context).datesUnread(count),
    child: SizedBox.square(
      dimension: 10,
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: context.colors.accent,
          shape: BoxShape.circle,
        ),
      ),
    ),
  );
}

class _DateRow extends StatelessWidget {
  const new({
    required this.date,
    required this.line,
    required this.past,
    required this.selected,
  });

  final DateCard date;
  final String line;
  final bool past;
  final bool selected;

  @override
  Widget build(BuildContext context) {
    final row = MilaRow(
      title: date.other.firstName,
      subtitle: line,
      leading: PersonThumb(date.other, muted: past),
      trailing: date.unread > 0 ? _Unread(date.unread) : null,
      chevron: true,
      stackTrailing: false,
      onTap: () => context.go(_pathOf(date)),
    );
    if (!selected) return row;
    return Semantics(
      selected: true,
      child: ColoredBox(color: context.colors.soft, child: row),
    );
  }
}

/// The next booked date, led by its place.
class _NextDate extends ConsumerWidget {
  const new({required this.date, required this.selected});

  final DateCard date;
  final bool selected;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final colors = context.colors;
    final type = context.type;
    final window = MilaWindow.of(context);
    final slot = date.slot;
    final name = date.other.firstName;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        Semantics(
          button: true,
          selected: selected,
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: () => context.go(Paths.date(date.dateId)),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              mainAxisSize: MainAxisSize.min,
              children: [
                if (slot != null) ...[
                  PlacePhoto(
                    name: slot.venue.name,
                    image: venueImage(slot.venue),
                    height: window.short || window.small ? 130 : 220,
                  ),
                  const SizedBox(height: 14),
                  Text(
                    date.step == DateStep.today
                        ? l10n.datesRowTodayAt(formatTime(slot.startsAt))
                        : dayTime(slot.startsAt, l10n),
                    style: type.label.copyWith(color: colors.ink2),
                  ),
                ],
                const SizedBox(height: 4),
                Text(
                  l10n.datesWith(name),
                  style: type.headline.copyWith(color: colors.ink),
                ),
                if (slot != null)
                  Text(
                    venueLine(slot.venue),
                    style: type.body.copyWith(color: colors.ink2),
                  ),
                if (date.unread > 0)
                  Padding(
                    padding: const EdgeInsets.only(top: 6),
                    child: Text(
                      l10n.datesUnread(date.unread),
                      style: type.bodyStrong.copyWith(color: colors.accentText),
                    ),
                  ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 14),
        DateActions(date: date, calendar: false),
        const SizedBox(height: 8),
        MilaRow(
          title: l10n.datesSafety,
          subtitle: l10n.datesSafetyHint,
          onTap: () => context.go(Paths.today(date.dateId)),
        ),
      ],
    );
  }
}
