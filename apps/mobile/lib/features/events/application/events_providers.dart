/// What the event screens read.
library;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart';
import 'package:mila/core/errors.dart';
import 'package:mila/core/stale.dart';
import 'package:mila/data/providers.dart';
import 'package:mila/features/events/application/event_rules.dart';

final FutureProvider<EventList> eventsProvider =
    FutureProvider.autoDispose<EventList>((ref) {
      // A block or a report changes who is counted and who can be picked.
      ref.watch(listsStaleProvider);
      return ref.watch(eventsRepositoryProvider).events();
    });

final FutureProviderFamily<Event, String> eventProvider = FutureProvider
    .autoDispose
    .family<Event, String>((ref, eventId) {
      ref.watch(listsStaleProvider);
      return ref.watch(eventsRepositoryProvider).event(eventId);
    });

/// Who else was checked in. Read only while picks are open.
final FutureProviderFamily<List<EventPerson>, String> eventPeopleProvider =
    FutureProvider.autoDispose.family<List<EventPerson>, String>((ref, id) {
      ref.watch(listsStaleProvider);
      return ref.watch(eventsRepositoryProvider).people(id);
    });

/// For telling someone outside an event's ages before they ask. Null when it
/// can't be read; the server decides either way.
final FutureProvider<String?> myBirthDateProvider =
    FutureProvider.autoDispose<String?>((ref) async {
      try {
        final profile = await ref.watch(profileRepositoryProvider).me();
        return profile.birthDate;
      } on AppError {
        return null;
      }
    });

/// The words chosen above the list.
final eventFilterProvider = NotifierProvider<EventFilterNotifier, EventFilter>(
  EventFilterNotifier.new,
);

class EventFilterNotifier extends Notifier<EventFilter> {
  @override
  EventFilter build() => EventFilter.all;

  // A method reads better at the call site than a setter.
  // ignore: use_setters_to_change_properties
  void choose(EventFilter filter) => state = filter;
}
