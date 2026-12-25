/// Events (api.md section 8).
library;

import 'package:mila/domain/date.dart';
import 'package:mila/domain/json.dart';

export 'package:mila/domain/date.dart' show Person, Picture, Venue;

enum RsvpStatus implements Wire {
  going,
  waitlisted,
  cancelled,
  unknown;

  @override
  String get wire => name;
}

final class MyRsvp {
  new fromJson(Json json)
    : status = wire(RsvpStatus.values, json['status'], RsvpStatus.unknown),
      ticketCode = json['ticket_code'] as String?,
      checkedIn = json['checked_in'] == true;

  final RsvpStatus status;

  /// Only when going. Drawn as a QR of the bare code.
  final String? ticketCode;
  final bool checkedIn;
}

final class EventPicks {
  new fromJson(Json json)
    : open = json['open'] == true,
      closesAt = asTime(json['closes_at']),
      submitted = asIntOrNull(json['submitted']) ?? 0;

  final bool open;
  final DateTime closesAt;
  final int submitted;
}

final class Event {
  new fromJson(Json json)
    : eventId = json['event_id']! as String,
      title = json['title']! as String,
      description = json['description'] as String?,
      imageUrl = json['image_url'] as String?,
      host = json['host'] as String? ?? '',
      venue = json['venue'] == null
          ? null
          : Venue.fromJson(asJson(json['venue'])),
      startsAt = asTime(json['starts_at']),
      endsAt = asTime(json['ends_at']),
      ageMin = asIntOrNull(json['age_min']),
      ageMax = asIntOrNull(json['age_max']),
      pricePaise = asIntOrNull(json['price_paise']) ?? 0,
      capacity = asIntOrNull(json['capacity']) ?? 0,
      going = asIntOrNull(json['going']) ?? 0,
      spotsLeft = asIntOrNull(json['spots_left']) ?? 0,
      room = json['room'] != false,
      takingNames = json['taking_names'] != false,
      cancelled = json['cancelled'] == true,
      myRsvp = json['my_rsvp'] == null
          ? null
          : MyRsvp.fromJson(asJson(json['my_rsvp'])),
      picks = json['picks'] == null
          ? null
          : EventPicks.fromJson(asJson(json['picks']));

  final String eventId;
  final String title;
  final String? description;

  /// An absolute public URL.
  final String? imageUrl;
  final String host;
  final Venue? venue;
  final DateTime startsAt;
  final DateTime endsAt;
  final int? ageMin;
  final int? ageMax;

  /// Paid at the door.
  final int pricePaise;
  final int capacity;
  final int going;
  final int spotsLeft;

  /// False when the places left are being held for the balance of the room, so
  /// this member would be waitlisted.
  final bool room;

  /// False when nobody can reserve or join the waitlist, however many places
  /// are free: the café closed that day, or the host is not live.
  final bool takingNames;

  /// Still shown to those who had asked for a place, with no ticket.
  final bool cancelled;
  final MyRsvp? myRsvp;
  final EventPicks? picks;
}

/// `list_events`.
final class EventList {
  new fromJson(Json json)
    : upcoming = asList(json['upcoming'], Event.fromJson),
      past = asList(json['past'], Event.fromJson);

  final List<Event> upcoming;
  final List<Event> past;
}

/// A person at the same event, for picks.
final class EventPerson {
  new fromJson(Json json)
    : person = Person.fromJson(asJson(json['person'])),
      picked = json['picked'] == true,
      pickable = json['pickable'] != false;

  final Person person;
  final bool picked;

  /// Whether the member may pick them. Anyone there can be reported or blocked.
  final bool pickable;
}
