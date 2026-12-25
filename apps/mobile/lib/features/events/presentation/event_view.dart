/// One event: where and when, who it is for, what it costs, and the member's
/// place at it.
library;

import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart' show ScaffoldMessenger, SnackBar;
import 'package:mila/app/links.dart';
import 'package:mila/core/clock.dart';
import 'package:mila/core/config.dart';
import 'package:mila/core/connectivity.dart';
import 'package:mila/core/error_text.dart';
import 'package:mila/core/errors.dart';
import 'package:mila/core/formats.dart';
import 'package:mila/core/platform/platform.dart';
import 'package:mila/domain/event.dart';
import 'package:mila/features/events/application/event_rules.dart';
import 'package:mila/features/events/application/events_providers.dart';
import 'package:mila/features/events/application/rsvp_controller.dart';
import 'package:mila/features/events/presentation/event_parts.dart';
import 'package:mila/features/events/presentation/event_words.dart';
import 'package:mila/features/events/presentation/give_up_sheet.dart';
import 'package:mila/l10n/app_localizations.dart';
import 'package:mila/ui/mila_ui.dart';

class EventView extends ConsumerStatefulWidget {
  const new({required this.eventId, required this.onBack, super.key});

  final String eventId;
  final VoidCallback? onBack;

  @override
  ConsumerState<EventView> createState() => _EventViewState();
}

class _EventViewState extends ConsumerState<EventView> {
  late final AppLifecycleListener _lifecycle;

  @override
  void initState() {
    super.initState();
    _lifecycle = AppLifecycleListener(
      onResume: () => ref.invalidate(eventProvider(widget.eventId)),
    );
  }

  @override
  void dispose() {
    _lifecycle.dispose();
    super.dispose();
  }

  Future<void> _refresh(String eventId) async {
    ref.invalidate(eventProvider(eventId));
    try {
      await ref.read(eventProvider(eventId).future);
    } on AppError {
      // The page says what went wrong.
    }
  }

  Future<void> _directions(Venue venue) async {
    final l10n = AppLocalizations.of(context);
    final opened = await ref
        .read(mapsProvider)
        .open(
          query: [
            venue.name,
            venue.address,
          ].where((s) => s.isNotEmpty).join(', '),
          lat: venue.lat,
          lng: venue.lng,
        );
    if (!opened && mounted) {
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(l10n.eventsNoMaps)));
    }
  }

  @override
  Widget build(BuildContext context) {
    final id = widget.eventId;
    final read = ref.watch(eventProvider(id));
    // The list already has it, so there is something to show at once.
    final event =
        read.value ??
        (read.hasError ? null : findEvent(ref.watch(eventsProvider).value, id));
    void retry() => ref.invalidate(eventProvider(id));
    // A cancelled event stops being listed, even while it is on screen.
    if (read.hasError && (event == null || isGone(read.error))) {
      return EventMissing(
        error: read.error!,
        onRetry: retry,
        onBack: widget.onBack,
      );
    }
    if (event == null) return EventLoading(onBack: widget.onBack);
    return _content(context, event, stale: read.hasError);
  }

  Widget _content(BuildContext context, Event event, {required bool stale}) {
    final l10n = AppLocalizations.of(context);
    final colors = context.colors;
    final type = context.type;
    final window = MilaWindow.of(context);
    final now = ref.watch(clockProvider)();
    final online = ref.watch(connectivityProvider);
    final rsvp = ref.watch(rsvpProvider(event.eventId));
    final number = ref.watch(configProvider).value?.emergencyNumber ?? '112';
    final phase = phaseOf(event, now);
    final ahead = !event.cancelled && phase == EventPhase.ahead;
    final otherAges = outsideAges(
      event,
      ref.watch(myBirthDateProvider).value,
      now,
    );
    final venue = event.venue;
    final ages = agesLine(event, l10n);
    final description = event.description?.trim() ?? '';

    final standing = switch (null) {
      // "This event is over." says all there is to say.
      _ when phase == EventPhase.over => null,
      _ when !event.cancelled && checkedIn(event) => l10n.eventsCheckedIn,
      _ when isGoing(event) => l10n.eventsYoureGoing,
      _ when isWaitlisted(event) => l10n.eventsOnWaitlist,
      _ => null,
    };
    final when = event.cancelled
        ? null
        : switch (phase) {
            EventPhase.ahead => null,
            EventPhase.started => l10n.eventsStarted,
            EventPhase.over => l10n.eventsOver,
          };
    // Said only while it is still so: a place can open up later.
    final change = switch (rsvp.change) {
      RsvpChange.going when isGoing(event) => l10n.eventsNowGoing,
      RsvpChange.waitlisted when isWaitlisted(event) =>
        l10n.eventsNowWaitlisted,
      RsvpChange.gaveUp when standing == null => l10n.eventsNowGivenUp,
      RsvpChange.leftWaitlist when standing == null => l10n.eventsNowLeft,
      _ => null,
    };

    return MilaScaffold(
      onBack: widget.onBack,
      backLabel: l10n.eventsBack,
      title: event.title,
      onRefresh: () => _refresh(event.eventId),
      picture: PlacePhoto(
        name: pictureName(event),
        image: eventImage(event),
        height: window.short
            ? 130
            : window.small
            ? 170
            : 260,
        radius: 0,
        retryLabel: l10n.coreRetry,
      ),
      footer: _footer(context, event, now, online: online, other: otherAges),
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const SizedBox(height: 18),
          if (stale) MilaNotice(message: l10n.eventsStale),
          if (event.host.isNotEmpty)
            Text(
              l10n.eventsHost(event.host),
              style: type.label.copyWith(color: colors.ink2),
            ),
          const SizedBox(height: 4),
          Semantics(
            header: true,
            child: Text(
              event.title,
              style: type.headline.copyWith(color: colors.ink),
            ),
          ),
          // What a tap just did says it better than the standing line.
          if (event.cancelled) ...[
            const SizedBox(height: 10),
            SayLine(l10n.eventsCancelled, danger: true),
          ] else if (change != null) ...[
            const SizedBox(height: 10),
            SayLine(change, strong: true),
          ] else if (standing != null) ...[
            const SizedBox(height: 10),
            Text(standing, style: type.bodyStrong.copyWith(color: colors.ink)),
          ],
          if (when != null) ...[
            const SizedBox(height: 6),
            Text(when, style: type.body.copyWith(color: colors.ink2)),
          ],
          const SizedBox(height: 16),
          MilaRowGroup(
            children: [
              MilaRow(
                title: formatDay(event.startsAt),
                subtitle: timeRange(event, l10n),
              ),
              if (venue != null)
                MilaRow(
                  title: venue.name,
                  subtitle: [
                    venue.fullAddress,
                    l10n.eventsDirections,
                  ].where((s) => s.isNotEmpty).join('\n'),
                  onTap: () => unawaited(_directions(venue)),
                ),
              if (ages != null)
                MilaRow(
                  title: ages,
                  subtitle: ahead && otherAges ? l10n.eventsOtherAges : null,
                ),
              MilaRow(
                title: priceLine(event, l10n),
                subtitle: event.pricePaise > 0
                    ? l10n.eventsPayAtVenueNote
                    : null,
              ),
              if (ahead)
                MilaRow(
                  title: l10n.eventsGoingCount(event.going),
                  subtitle: !event.takingNames
                      ? l10n.eventsNotTakingHint
                      : event.spotsLeft <= 0
                      // No waitlist to offer someone who is in or on it.
                      ? (isGoing(event) || isWaitlisted(event)
                            ? l10n.eventsFullHeld
                            : l10n.eventsFull)
                      : !event.room && !isGoing(event)
                      ? l10n.eventsHeld
                      : l10n.eventsSpots(event.spotsLeft),
                ),
            ],
          ),
          if (description.isNotEmpty) ...[
            const SizedBox(height: 20),
            Text(description, style: type.body.copyWith(color: colors.ink)),
          ],
          if (!event.cancelled) ...[
            const SizedBox(height: 24),
            Semantics(
              header: true,
              child: Text(
                l10n.eventsAfterTitle,
                style: type.label.copyWith(color: colors.ink2),
              ),
            ),
            const SizedBox(height: 6),
            Text(
              l10n.eventsHowPicks,
              style: type.aside.copyWith(color: colors.ink),
            ),
          ],
          if (!event.cancelled && (isGoing(event) || checkedIn(event))) ...[
            const SizedBox(height: 20),
            MilaRowGroup(
              children: [
                MilaRow(
                  title: l10n.eventsProblemTitle,
                  subtitle: l10n.eventsProblemHint(number),
                  onTap: () => unawaited(context.push(Paths.contact)),
                ),
              ],
            ),
          ],
          if (ahead && isGoing(event) && !checkedIn(event))
            Align(
              alignment: AlignmentDirectional.centerStart,
              child: MilaButton(
                label: l10n.eventsGiveUp,
                variant: MilaButtonVariant.destructiveText,
                expand: false,
                onPressed: online && !rsvp.busy
                    ? () => unawaited(_giveUp(event.eventId))
                    : null,
              ),
            ),
          const SizedBox(height: 12),
        ],
      ),
    );
  }

  /// From `rsvp_event`, `not_found` means cancelled or closed to new names,
  /// and the server's sentence says which.
  String _problemText(AppError problem, AppLocalizations l10n) =>
      switch (problem) {
        RuleError(code: 'not_found', :final message) when message.isNotEmpty =>
          message,
        _ => errorText(problem, l10n),
      };

  Future<void> _giveUp(String eventId) async {
    final sure = await confirmGiveUp(context);
    if (!sure || !mounted) return;
    await ref.read(rsvpProvider(eventId).notifier).set(going: false);
  }

  /// The one thing to do now, if there is one.
  Widget? _footer(
    BuildContext context,
    Event event,
    DateTime now, {
    required bool online,
    required bool other,
  }) {
    final l10n = AppLocalizations.of(context);
    final id = event.eventId;
    final rsvp = ref.watch(rsvpProvider(id));
    final phase = phaseOf(event, now);
    final picks = event.picks;

    VoidCallback? ask({required bool going, bool waitlisted = false}) => online
        ? () => unawaited(
            ref
                .read(rsvpProvider(id).notifier)
                .set(going: going, wasWaitlisted: waitlisted),
          )
        : null;

    final ticket = MilaButton(
      label: l10n.eventsShowTicket,
      onPressed: () => context.go(Paths.ticket(id)),
    );

    String? note;
    Widget? action;
    var needsNetwork = false;
    if (canPick(event)) {
      note = l10n.eventsPicksOpenUntil(whenLine(picks!.closesAt, l10n));
      action = MilaButton(
        label: picks.submitted > 0
            ? l10n.eventsChangePicks
            : l10n.eventsPickPeople,
        onPressed: () => context.go(Paths.picks(id)),
      );
    } else if (event.cancelled) {
      // Nothing left to do.
    } else if (checkedIn(event) && picksHaveClosed(event, now)) {
      note = l10n.eventsPicksClosedNote;
      action = MilaButton(
        label: l10n.eventsSeeIntros,
        variant: MilaButtonVariant.outline,
        onPressed: () => context.go(Paths.intros),
      );
    } else if (phase != EventPhase.over && hasTicket(event)) {
      action = ticket;
    } else if (phase == EventPhase.ahead) {
      if (isWaitlisted(event)) {
        needsNetwork = true;
        action = MilaButton(
          label: l10n.eventsLeaveWaitlist,
          variant: MilaButtonVariant.outline,
          loading: rsvp.busy,
          onPressed: ask(going: false, waitlisted: true),
        );
      } else if (!isGoing(event) && !other && event.takingNames) {
        needsNetwork = true;
        action = MilaButton(
          label: event.spotsLeft > 0 && event.room
              ? l10n.eventsReserve
              : l10n.eventsJoinWaitlist,
          loading: rsvp.busy,
          onPressed: ask(going: true),
        );
      }
    }

    final problem = event.cancelled ? null : rsvp.problem;
    if (action == null && problem == null) return null;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (problem != null) ...[
          SayLine(_problemText(problem, l10n), danger: true),
          const SizedBox(height: 10),
        ] else if (needsNetwork && !online) ...[
          SayLine(l10n.eventsNeedConnection),
          const SizedBox(height: 10),
        ],
        if (note != null) ...[
          Text(
            note,
            style: context.type.small.copyWith(color: context.colors.ink2),
          ),
          const SizedBox(height: 10),
        ],
        ?action,
      ],
    );
  }
}
