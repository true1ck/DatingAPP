/// The third tab: the member's tickets, what is coming up and what they went
/// to.
library;

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart'
    show InkWell, Material, MaterialType;
import 'package:mila/app/links.dart';
import 'package:mila/core/clock.dart';
import 'package:mila/core/error_text.dart';
import 'package:mila/core/errors.dart';
import 'package:mila/core/formats.dart';
import 'package:mila/domain/event.dart';
import 'package:mila/features/events/application/event_rules.dart';
import 'package:mila/features/events/application/events_providers.dart';
import 'package:mila/features/events/presentation/event_words.dart';
import 'package:mila/l10n/app_localizations.dart';
import 'package:mila/ui/mila_ui.dart';

class EventsList extends ConsumerStatefulWidget {
  const new({this.selected, super.key});

  /// The event open beside the list in two panes.
  final String? selected;

  @override
  ConsumerState<EventsList> createState() => _EventsListState();
}

class _EventsListState extends ConsumerState<EventsList> {
  late final AppLifecycleListener _lifecycle;

  @override
  void initState() {
    super.initState();
    // Places fill up while the app is away.
    _lifecycle = AppLifecycleListener(
      onResume: () => ref.invalidate(eventsProvider),
    );
  }

  @override
  void dispose() {
    _lifecycle.dispose();
    super.dispose();
  }

  Future<void> _refresh() async {
    ref.invalidate(eventsProvider);
    try {
      await ref.read(eventsProvider.future);
    } on AppError {
      // The page says what went wrong.
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final events = ref.watch(eventsProvider);
    return MilaScaffold(
      onRefresh: _refresh,
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          MilaHeading(
            title: l10n.eventsTitle,
            subtitle: l10n.eventsIntro,
            large: true,
          ),
          const SizedBox(height: 8),
          AsyncView<EventList>(
            data: events.value,
            errorMessage: events.hasError
                ? errorText(events.error!, l10n)
                : null,
            builder: (context, list) =>
                _Sections(list: list, selected: widget.selected),
            loading: SkeletonRows(semanticLabel: l10n.eventsLoading),
            retryLabel: l10n.coreRetry,
            onRetry: () => ref.invalidate(eventsProvider),
            staleMessage: l10n.eventsStale,
          ),
        ],
      ),
    );
  }
}

class _Sections extends ConsumerWidget {
  const new({required this.list, required this.selected});

  final EventList list;
  final String? selected;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final now = ref.watch(clockProvider)();
    if (list.upcoming.isEmpty && list.past.isEmpty) {
      return EmptyBlock(
        title: l10n.eventsEmptyTitle,
        message: l10n.eventsEmptyMessage,
      );
    }
    final filter = ref.watch(eventFilterProvider);
    final shown = filtered(list.upcoming, filter, now);
    final tickets = [...shown.where(hasTicket)];
    final others = [
      for (final event in shown)
        if (!hasTicket(event)) event,
    ];
    final past = filter == EventFilter.all ? list.past : const <Event>[];
    void choose(int index) => ref
        .read(eventFilterProvider.notifier)
        .choose(EventFilter.values[index]);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        TextOptions(
          options: [
            l10n.eventsFilterAll,
            l10n.eventsFilterWeek,
            l10n.eventsFilterGoing,
          ],
          selected: filter.index,
          onSelected: choose,
        ),
        const SizedBox(height: 16),
        if (tickets.isNotEmpty) ...[
          _SectionLabel(l10n.eventsTickets),
          MilaRowGroup(
            children: [
              for (final event in tickets)
                MilaRow(
                  title: event.title,
                  subtitle: [
                    whenLine(event.startsAt, l10n),
                    ?placeLine(event),
                  ].join('\n'),
                  onTap: () => context.go(Paths.ticket(event.eventId)),
                ),
            ],
          ),
          const SizedBox(height: 28),
        ],
        if (others.isNotEmpty) ...[
          _SectionLabel(l10n.eventsUpcoming),
          for (final event in others)
            _EventCard(event: event, selected: event.eventId == selected),
        ],
        if (tickets.isEmpty && others.isEmpty && past.isEmpty)
          EmptyBlock(
            title: switch (filter) {
              EventFilter.thisWeek => l10n.eventsEmptyWeek,
              EventFilter.going => l10n.eventsEmptyGoing,
              EventFilter.all => l10n.eventsEmptyTitle,
            },
            actionLabel: l10n.eventsShowAll,
            onAction: () => choose(EventFilter.all.index),
          ),
        if (past.isNotEmpty) ...[
          _SectionLabel(l10n.eventsPast),
          MilaRowGroup(
            children: [
              for (final event in past)
                MilaRow(
                  title: event.title,
                  subtitle: [
                    formatDay(event.startsAt),
                    if (canPick(event))
                      l10n.eventsRowPick
                    else
                      l10n.eventsRowAttended,
                  ].join('\n'),
                  onTap: () => context.go(
                    canPick(event)
                        ? Paths.picks(event.eventId)
                        : Paths.event(event.eventId),
                  ),
                ),
            ],
          ),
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
    padding: const EdgeInsets.only(bottom: 8),
    child: Semantics(
      header: true,
      child: Text(
        text,
        style: context.type.label.copyWith(color: context.colors.ink2),
      ),
    ),
  );
}

/// An upcoming event: its picture, then the date set large beside what it is.
class _EventCard extends ConsumerWidget {
  const new({required this.event, required this.selected});

  final Event event;
  final bool selected;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final colors = context.colors;
    final type = context.type;
    final window = MilaWindow.of(context);
    final now = ref.watch(clockProvider)();
    // With large text the date goes above the words, not beside them.
    final large = MediaQuery.textScalerOf(context).scale(10) > 14;
    final time = formatTime(event.startsAt);
    final place = placeLine(event);
    final quiet = type.small.copyWith(color: colors.ink2);

    final words = Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(event.title, style: type.bodyStrong.copyWith(color: colors.ink)),
        Text(
          place == null ? time : l10n.eventsTimeAt(time, place),
          style: quiet,
        ),
        if (event.host.isNotEmpty)
          Text(l10n.eventsHost(event.host), style: quiet),
        if (agesLine(event, l10n) case final ages?) Text(ages, style: quiet),
        Padding(
          padding: const EdgeInsets.only(top: 2),
          child: Text(
            statusLine(event, now, l10n),
            style: type.small.copyWith(color: colors.accentText),
          ),
        ),
      ],
    );

    final date = large
        ? Text(formatDay(event.startsAt), style: type.label)
        : Semantics(
            label: formatDay(event.startsAt),
            excludeSemantics: true,
            child: SizedBox(
              width: 46,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    dayOfMonth(event.startsAt),
                    style: type.headline.copyWith(color: colors.ink),
                  ),
                  Text(
                    monthName(event.startsAt),
                    style: type.label.copyWith(color: colors.ink2),
                  ),
                ],
              ),
            ),
          );

    Widget card = Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        PlacePhoto(
          name: pictureName(event),
          image: eventImage(event),
          height: window.short || window.small ? 130 : 180,
        ),
        const SizedBox(height: 12),
        if (large) ...[
          date,
          const SizedBox(height: 2),
          words,
        ] else
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              date,
              const SizedBox(width: 14),
              Expanded(child: words),
            ],
          ),
      ],
    );
    if (selected) card = ColoredBox(color: colors.soft, child: card);

    return Padding(
      padding: const EdgeInsets.only(bottom: 24),
      child: MergeSemantics(
        child: Semantics(
          button: true,
          selected: selected,
          child: Material(
            type: MaterialType.transparency,
            child: InkWell(
              onTap: () => context.go(Paths.event(event.eventId)),
              child: card,
            ),
          ),
        ),
      ),
    );
  }
}
