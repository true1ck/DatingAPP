import 'package:mila/core/cache.dart';
import 'package:mila/core/errors.dart';
import 'package:mila/core/rpc.dart';
import 'package:mila/data/contracts/events_repository.dart';
import 'package:mila/domain/json.dart';

final class SupabaseEventsRepository implements EventsRepository {
  new(this._rpc, this._cache);

  final Rpc _rpc;
  final OfflineCache _cache;

  static const _listKey = 'events';

  static Event _event(Object? data) => Event.fromJson(asJson(data));

  @override
  Future<EventList> events() => _cache.readThrough(
    key: _listKey,
    fetch: () => _rpc.call('list_events', parse: (data) => data),
    parse: (data) => EventList.fromJson(asJson(data)),
  );

  @override
  Future<Event> event(String eventId) async {
    try {
      return await _cache.readThrough(
        key: 'event:$eventId',
        fetch: () => _rpc.call(
          'get_event',
          params: {'event_id': eventId},
          parse: (data) => data,
        ),
        parse: _event,
      );
    } on NetworkError {
      // Only the list may have been read; a ticket in it must still open.
      final saved = await _cache.get(_listKey);
      if (saved != null) {
        final list = EventList.fromJson(asJson(saved));
        for (final event in [...list.upcoming, ...list.past]) {
          if (event.eventId == eventId) return event;
        }
      }
      rethrow;
    }
  }

  @override
  Future<Event> rsvp(String eventId, {required bool going}) async {
    final (data, event) = await _rpc.call(
      'rsvp_event',
      params: {'event_id': eventId, 'going': going},
      parse: (data) => (asJson(data), _event(data)),
    );
    // A new ticket has to open with no connection, so both remembered copies
    // take the answer just given.
    await _cache.put('event:$eventId', data);
    await _replaceInList(eventId, data);
    return event;
  }

  Future<void> _replaceInList(String eventId, Json event) async {
    final saved = await _cache.get(_listKey);
    if (saved == null) return;
    final list = asJson(saved);
    List<Object?> replaced(String key) => [
      for (final item in list[key] as List<Object?>? ?? const [])
        if (asJson(item)['event_id'] == eventId) event else item,
    ];
    await _cache.put(_listKey, {
      ...list,
      'upcoming': replaced('upcoming'),
      'past': replaced('past'),
    });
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
