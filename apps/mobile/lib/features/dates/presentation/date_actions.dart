/// Message, directions and the calendar file.
library;

import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart' show ScaffoldMessenger, SnackBar;
import 'package:mila/app/links.dart';
import 'package:mila/core/clock.dart';
import 'package:mila/core/platform/platform.dart';
import 'package:mila/domain/date.dart';
import 'package:mila/features/dates/application/calendar.dart';
import 'package:mila/features/dates/presentation/date_words.dart';
import 'package:mila/l10n/app_localizations.dart';
import 'package:mila/ui/mila_ui.dart';

void _say(BuildContext context, String message) =>
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(message)));

Future<void> openDirections(
  BuildContext context,
  WidgetRef ref,
  Venue venue,
) async {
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
  if (!opened && context.mounted) _say(context, l10n.datesNoMaps);
}

class DateActions extends ConsumerWidget {
  const new({required this.date, this.calendar = true, super.key});

  final DateCard date;
  final bool calendar;

  Future<void> _calendar(BuildContext context, WidgetRef ref) async {
    final slot = date.slot!;
    final l10n = AppLocalizations.of(context);
    final file = calendarFile(
      id: date.dateId,
      title: dateTitle(date, l10n),
      place: [
        slot.venue.name,
        slot.venue.address,
      ].where((s) => s.isNotEmpty).join(', '),
      start: slot.startsAt,
      length: Duration(minutes: slot.durationMin),
      now: ref.read(clockProvider)(),
    );
    try {
      await ref
          .read(sharerProvider)
          .file(file, name: 'mila-date.ics', mimeType: 'text/calendar');
    } on Exception {
      if (context.mounted) _say(context, l10n.datesNoCalendar);
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final slot = date.slot;
    final upcoming =
        date.step == DateStep.booked || date.step == DateStep.today;
    return Wrap(
      spacing: 8,
      runSpacing: 8,
      children: [
        if (date.conversationId != null)
          MilaButton(
            // A closed chat can still be read, and reported from, for a while.
            label: !date.chatOpen
                ? l10n.datesClosedChat(date.unread)
                : date.unread > 0
                ? l10n.datesMessageUnread(date.unread)
                : l10n.datesMessage,
            variant: MilaButtonVariant.outline,
            expand: false,
            onPressed: () => context.go(Paths.chat(date.dateId)),
          ),
        if (slot != null && upcoming)
          MilaButton(
            label: l10n.datesDirections,
            icon: MilaIcons.mapPin,
            variant: MilaButtonVariant.outline,
            expand: false,
            onPressed: () =>
                unawaited(openDirections(context, ref, slot.venue)),
          ),
        if (calendar && slot != null && upcoming)
          MilaButton(
            label: l10n.datesAddToCalendar,
            icon: MilaIcons.dates,
            variant: MilaButtonVariant.outline,
            expand: false,
            onPressed: () => unawaited(_calendar(context, ref)),
          ),
      ],
    );
  }
}
