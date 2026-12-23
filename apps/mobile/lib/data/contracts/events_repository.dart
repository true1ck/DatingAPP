import 'package:mila/domain/event.dart';

export 'package:mila/domain/event.dart';

abstract interface class EventsRepository {
  /// Cached with tickets; readable offline.
  Future<EventList> events();

  Future<Event> event(String eventId);

  Future<Event> rsvp(String eventId, {required bool going});

  Future<List<EventPerson>> people(String eventId);

  /// Replaces earlier picks. Returns how many were saved.
  Future<int> submitPicks(String eventId, List<String> pickedIds);
}
