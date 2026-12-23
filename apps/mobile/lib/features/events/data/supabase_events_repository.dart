import 'package:mila/core/cache.dart';
import 'package:mila/core/rpc.dart';
import 'package:mila/data/contracts/events_repository.dart';
import 'package:mila/domain/json.dart';

final class SupabaseEventsRepository implements EventsRepository {
  new(this._rpc, this._cache);

  final Rpc _rpc;
  final OfflineCache _cache;

  static Event _event(Object? data) => Event.fromJson(asJson(data));

  @override
  Future<EventList> events() => _cache.readThrough(
    key: 'events',
    fetch: () => _rpc.call('list_events', parse: (data) => data),
    parse: (data) => EventList.fromJson(asJson(data)),
  );

  @override
  Future<Event> event(String eventId) => _cache.readThrough(
    key: 'event:$eventId',
    fetch: () => _rpc.call(
      'get_event',
      params: {'event_id': eventId},
      parse: (data) => data,
    ),
    parse: _event,
  );

  @override
  Future<Event> rsvp(String eventId, {required bool going}) async {
    final event = await _rpc.call(
      'rsvp_event',
      params: {'event_id': eventId, 'going': going},
      parse: _event,
    );
    // The remembered copies would show the old answer.
    await _cache.remove('events');
    await _cache.remove('event:$eventId');
    return event;
  }

  @override
  Future<List<EventPerson>> people(String eventId) => _rpc.call(
    'get_event_people',
    params: {'event_id': eventId},
    parse: (data) => asList(data, EventPerson.fromJson),
  );

  @override
  Future<int> submitPicks(String eventId, List<String> pickedIds) => _rpc.call(
    'submit_event_picks',
    params: {'event_id': eventId, 'picked_ids': pickedIds},
    parse: (data) => asInt(asJson(data)['saved']),
  );
}
