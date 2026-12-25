/// How an event's times, price, ages and places are put into words and
/// pictures.
library;

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/painting.dart';
import 'package:intl/intl.dart';
import 'package:mila/core/formats.dart';
import 'package:mila/domain/event.dart';
import 'package:mila/features/events/application/event_rules.dart';
import 'package:mila/l10n/app_localizations.dart';

/// "Sat, 2 Jan, 6:00 PM".
String whenLine(DateTime instant, AppLocalizations l10n) =>
    l10n.eventsWhen(formatDay(instant), formatTime(instant));

/// "2" and "Jan", for the date set large beside a row.
String dayOfMonth(DateTime instant) =>
    DateFormat('d', 'en_US').format(toIst(instant));

String monthName(DateTime instant) =>
    DateFormat('MMM', 'en_US').format(toIst(instant));

/// "6:00 PM to 9:00 PM".
String timeRange(Event event, AppLocalizations l10n) =>
    l10n.eventsTimeRange(formatTime(event.startsAt), formatTime(event.endsAt));

String priceLine(Event event, AppLocalizations l10n) => event.pricePaise > 0
    ? l10n.eventsPayAtVenue(formatPaise(event.pricePaise))
    : l10n.eventsFree;

String? agesLine(Event event, AppLocalizations l10n) =>
    switch ((event.ageMin, event.ageMax)) {
      (final min?, final max?) => l10n.eventsAges(min, max),
      (final min?, null) => l10n.eventsAgesFrom(min),
      (null, final max?) => l10n.eventsAgesTo(max),
      _ => null,
    };

/// "Corner Cafe, Kothrud", or null when the event names no place.
String? placeLine(Event event) {
  final venue = event.venue;
  if (venue == null) return null;
  return [venue.name, venue.area].where((s) => s.isNotEmpty).join(', ');
}

/// What a row says about the member's place, or else about the places left.
String statusLine(Event event, DateTime now, AppLocalizations l10n) {
  if (event.cancelled) return l10n.eventsRowCancelled;
  final over = phaseOf(event, now) == EventPhase.over;
  if (!over && checkedIn(event)) return l10n.eventsCheckedIn;
  if (!over && isGoing(event)) return l10n.eventsYoureGoing;
  if (isWaitlisted(event)) return l10n.eventsOnWaitlist;
  return switch (phaseOf(event, now)) {
    EventPhase.started => l10n.eventsStarted,
    EventPhase.over => l10n.eventsOver,
    EventPhase.ahead =>
      !event.takingNames
          ? l10n.eventsNotTaking
          : event.spotsLeft <= 0
          ? l10n.eventsFull
          : !event.room
          ? l10n.eventsWaitlistOnly
          : l10n.eventsSpots(event.spotsLeft),
  };
}

/// The event's picture, else the café's; null to show the name instead.
ImageProvider? eventImage(Event event) {
  for (final url in [event.imageUrl, event.venue?.photoUrl]) {
    if (url != null && url.isNotEmpty) return CachedNetworkImageProvider(url);
  }
  return null;
}

/// What is written on the block that stands in for a picture.
String pictureName(Event event) => event.venue?.name ?? event.title;
