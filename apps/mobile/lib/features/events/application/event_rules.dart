/// Where a member stands with an event. Pure functions of what the server said
/// and the time.
library;

import 'package:mila/core/formats.dart';
import 'package:mila/domain/event.dart';

enum EventPhase {
  /// Places can still be taken and given up.
  ahead,

  /// Under way: tickets are shown at the door.
  started,
  over,
}

EventPhase phaseOf(Event event, DateTime now) {
  if (now.isBefore(event.startsAt)) return EventPhase.ahead;
  return now.isBefore(event.endsAt) ? EventPhase.started : EventPhase.over;
}

bool hasTicket(Event event) =>
    isGoing(event) && (event.myRsvp?.ticketCode?.isNotEmpty ?? false);

bool isGoing(Event event) =>
    !event.cancelled && event.myRsvp?.status == RsvpStatus.going;

bool isWaitlisted(Event event) =>
    !event.cancelled && event.myRsvp?.status == RsvpStatus.waitlisted;

bool checkedIn(Event event) => event.myRsvp?.checkedIn ?? false;

/// The member was checked in and can still say who they would like to see.
bool canPick(Event event) => checkedIn(event) && (event.picks?.open ?? false);

bool picksHaveClosed(Event event, DateTime now) {
  final picks = event.picks;
  return picks != null && !picks.open && now.isAfter(picks.closesAt);
}

/// Staff check members in from two hours before the start until the end.
bool doorIsOpen(Event event, DateTime now) =>
    !now.isBefore(event.startsAt.subtract(const Duration(hours: 2))) &&
    now.isBefore(event.endsAt);

/// Whole years of someone born on [birthDate] (`YYYY-MM-DD`) on the day of
/// [instant] in India.
int ageOn(String birthDate, DateTime instant) {
  final born = DateTime.parse(birthDate);
  final day = toIst(instant);
  final had =
      day.month > born.month ||
      (day.month == born.month && day.day >= born.day);
  return day.year - born.year - (had ? 0 : 1);
}

/// True only when the member is outside the band both today and on the day of
/// the event, so that nobody the server would let in is turned away here.
bool outsideAges(Event event, String? birthDate, DateTime now) {
  if (birthDate == null || DateTime.tryParse(birthDate) == null) return false;
  bool outside(int age) =>
      (event.ageMin != null && age < event.ageMin!) ||
      (event.ageMax != null && age > event.ageMax!);
  return outside(ageOn(birthDate, now)) &&
      outside(ageOn(birthDate, event.startsAt));
}

enum EventFilter { all, thisWeek, going }

List<Event> filtered(List<Event> events, EventFilter filter, DateTime now) =>
    switch (filter) {
      EventFilter.all => events,
      EventFilter.thisWeek => [
        for (final event in events)
          if (event.startsAt.isBefore(now.add(const Duration(days: 7)))) event,
      ],
      EventFilter.going => [
        for (final event in events)
          if (isGoing(event) || isWaitlisted(event)) event,
      ],
    };

/// The event with [eventId] in either list.
Event? findEvent(EventList? list, String eventId) {
  if (list == null) return null;
  for (final event in [...list.upcoming, ...list.past]) {
    if (event.eventId == eventId) return event;
  }
  return null;
}
