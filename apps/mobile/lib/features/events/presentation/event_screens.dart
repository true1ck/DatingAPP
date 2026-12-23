/// The list and one event. On a wide or folded-open window the list stays
/// beside what is open.
library;

import 'package:flutter/widgets.dart';
import 'package:mila/app/links.dart';
import 'package:mila/features/events/presentation/event_parts.dart';
import 'package:mila/features/events/presentation/event_view.dart';
import 'package:mila/features/events/presentation/events_list.dart';
import 'package:mila/l10n/app_localizations.dart';
import 'package:mila/ui/mila_ui.dart';

class EventsScreen extends StatelessWidget {
  const new({super.key});

  @override
  Widget build(BuildContext context) =>
      const ListDetail(list: EventsList(), placeholder: _Placeholder());
}

/// `/events/:eventId`.
class EventScreen extends StatelessWidget {
  const new(this.eventId, {super.key});

  final String eventId;

  @override
  Widget build(BuildContext context) => ListDetail(
    list: EventsList(selected: eventId),
    placeholder: const _Placeholder(),
    detail: EventView(
      key: ValueKey(eventId),
      eventId: eventId,
      // Beside the list there is nothing to go back to.
      onBack: MilaWindow.of(context).twoPane
          ? null
          : () => goBack(context, Paths.events),
    ),
  );
}

class _Placeholder extends StatelessWidget {
  const new();

  @override
  Widget build(BuildContext context) => Center(
    child: Padding(
      padding: const EdgeInsets.all(24),
      child: Text(
        AppLocalizations.of(context).eventsPickOne,
        textAlign: TextAlign.center,
        style: context.type.body.copyWith(color: context.colors.ink2),
      ),
    ),
  );
}
