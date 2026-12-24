/// After an event: the people who were checked in, to say quietly who the
/// member would like to see again. Nobody learns of a pick unless it goes both
/// ways; anyone here can also be reported or blocked.
library;

import 'dart:async';

import 'package:flutter/foundation.dart' show setEquals;
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart'
    show IconButton, InkWell, Material, MaterialType;
import 'package:mila/app/links.dart';
import 'package:mila/core/analytics.dart';
import 'package:mila/core/clock.dart';
import 'package:mila/core/connectivity.dart';
import 'package:mila/core/error_text.dart';
import 'package:mila/core/errors.dart';
import 'package:mila/core/photo_urls.dart';
import 'package:mila/core/platform/platform.dart';
import 'package:mila/data/providers.dart';
import 'package:mila/features/events/application/event_rules.dart';
import 'package:mila/features/events/application/events_providers.dart';
import 'package:mila/features/events/presentation/event_parts.dart';
import 'package:mila/features/events/presentation/event_words.dart';
import 'package:mila/l10n/app_localizations.dart';
import 'package:mila/ui/mila_ui.dart';

class PicksScreen extends ConsumerStatefulWidget {
  const new(this.eventId, {super.key});

  final String eventId;

  @override
  ConsumerState<PicksScreen> createState() => _PicksScreenState();
}

class _PicksScreenState extends ConsumerState<PicksScreen> {
  /// What the member has ticked here; null until they touch it.
  Set<String>? _chosen;

  /// What was last sent from here, ahead of the next read.
  Set<String>? _sent;
  bool _sending = false;
  AppError? _problem;

  @override
  void initState() {
    super.initState();
    // The check-in may be newer than what the page behind has read.
    scheduleMicrotask(() {
      if (mounted) ref.invalidate(eventProvider(widget.eventId));
    });
  }

  Future<void> _send(Set<String> ids) async {
    setState(() {
      _sending = true;
      _problem = null;
    });
    final id = widget.eventId;
    final result = await Result.guard(
      () => ref.read(eventsRepositoryProvider).submitPicks(id, [...ids]),
    );
    if (!mounted) return;
    switch (result) {
      case Ok():
        ref.read(analyticsProvider).track(AnalyticsEvent.eventPicksSubmitted, {
          'event_id': id,
        });
        ref.read(hapticsProvider).success();
        ref
          ..invalidate(eventProvider(id))
          ..invalidate(eventsProvider);
        setState(() {
          _sending = false;
          _sent = ids;
          _chosen = null;
        });
      case Failed(:final error):
        // Someone may have left the list, or picks may have closed.
        if (error is RuleError) {
          ref
            ..invalidate(eventPeopleProvider(id))
            ..invalidate(eventProvider(id));
        }
        setState(() {
          _sending = false;
          _problem = error;
        });
    }
  }

  void _report(Person person) => unawaited(
    context.push(
      Paths.report(
        context: ContextType.event,
        contextId: widget.eventId,
        userId: person.id,
      ),
      extra: person.firstName,
    ),
  );

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final id = widget.eventId;
    void onBack() => goBack(context, Paths.event(id));
    final read = ref.watch(eventProvider(id));
    final event = read.value;
    if (event == null) {
      if (!read.hasError) return EventLoading(onBack: onBack);
      return EventMissing(
        error: read.error!,
        onRetry: () => ref.invalidate(eventProvider(id)),
        onBack: onBack,
      );
    }

    Widget closed() => _Stop(
      title: l10n.eventsClosedTitle,
      message: l10n.eventsClosedMessage,
      actionLabel: l10n.eventsSeeIntros,
      onAction: () => context.go(Paths.intros),
      onBack: onBack,
    );
    Widget notThere() => _Stop(
      title: l10n.eventsNotAttendedTitle,
      message: l10n.eventsNotAttendedMessage,
      actionLabel: l10n.eventsAbout,
      onAction: () => context.go(Paths.event(id)),
      onBack: onBack,
    );

    if (event.cancelled) {
      return _Stop(
        title: l10n.eventsCancelledTitle,
        message: l10n.eventsCancelledMessage,
        actionLabel: l10n.eventsAbout,
        onAction: () => context.go(Paths.event(id)),
        onBack: onBack,
      );
    }
    if (!checkedIn(event)) return notThere();
    if (!(event.picks?.open ?? false)) {
      if (picksHaveClosed(event, ref.watch(clockProvider)())) return closed();
      return _Stop(
        title: l10n.eventsNotOpenTitle,
        message: l10n.eventsNotOpenMessage,
        actionLabel: l10n.eventsAbout,
        onAction: () => context.go(Paths.event(id)),
        onBack: onBack,
      );
    }

    final people = ref.watch(eventPeopleProvider(id));
    final refusal = switch (people.error) {
      RuleError(:final code) => code,
      _ => null,
    };
    if (refusal == 'picks_closed') return closed();
    if (refusal == 'not_attended') return notThere();
    final list = people.value;
    if (list == null) {
      if (!people.hasError) return EventLoading(onBack: onBack);
      return MilaScaffold(
        onBack: onBack,
        backLabel: l10n.eventsBack,
        body: ErrorBlock(
          message: errorText(people.error!, l10n),
          retryLabel: l10n.coreRetry,
          onRetry: () => ref.invalidate(eventPeopleProvider(id)),
        ),
      );
    }
    if (list.isEmpty) {
      return _Stop(
        title: l10n.eventsNobodyTitle,
        message: l10n.eventsNobodyMessage,
        actionLabel: l10n.eventsAbout,
        onAction: () => context.go(Paths.event(id)),
        onBack: onBack,
      );
    }
    return _grid(context, event, list, stale: people.hasError);
  }

  Widget _grid(
    BuildContext context,
    Event event,
    List<EventPerson> list, {
    required bool stale,
  }) {
    final l10n = AppLocalizations.of(context);
    final colors = context.colors;
    final type = context.type;
    final id = event.eventId;
    final pickable = [...list.where((entry) => entry.pickable)];
    final others = [...list.where((entry) => !entry.pickable)];
    final present = {for (final entry in pickable) entry.person.id};
    final sent =
        (_sent ??
                {
                  for (final entry in list)
                    if (entry.picked) entry.person.id,
                })
            .intersection(present);
    final chosen = (_chosen ?? sent).intersection(present);
    final changed = !setEquals(chosen, sent);
    final online = ref.watch(connectivityProvider);
    final until = whenLine(event.picks!.closesAt, l10n);
    final problem = _problem;

    final String label;
    if (!changed && sent.isNotEmpty) {
      label = l10n.eventsSent;
    } else if (chosen.isNotEmpty) {
      label = l10n.eventsSend(chosen.length);
    } else {
      label = changed ? l10n.eventsClearPicks : l10n.eventsSendNone;
    }
    final String? line;
    if (!changed && sent.isNotEmpty) {
      line = l10n.eventsPicksSent(sent.length);
    } else if (!changed && _sent != null) {
      line = l10n.eventsCleared;
    } else {
      line = null;
    }

    return MilaScaffold(
      onBack: () => goBack(context, Paths.event(id)),
      backLabel: l10n.eventsBack,
      onRefresh: () async => ref.invalidate(eventPeopleProvider(id)),
      footer: pickable.isEmpty
          ? null
          : Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (problem != null) ...[
                  SayLine(errorText(problem, l10n), danger: true),
                  const SizedBox(height: 10),
                ] else if (!online) ...[
                  SayLine(l10n.eventsNeedConnection),
                  const SizedBox(height: 10),
                ] else if (line != null) ...[
                  SayLine(line),
                  const SizedBox(height: 10),
                ],
                MilaButton(
                  label: label,
                  loading: _sending,
                  onPressed: changed && online
                      ? () => unawaited(_send(chosen))
                      : null,
                ),
              ],
            ),
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (stale) MilaNotice(message: l10n.eventsStale),
          MilaHeading(
            kicker: l10n.eventsPicksKicker(event.title, until),
            title: l10n.eventsPicksTitle,
            subtitle: l10n.eventsPicksSecret,
          ),
          const SizedBox(height: 20),
          if (pickable.isEmpty)
            Text(
              l10n.eventsNoneToPick,
              style: type.body.copyWith(color: colors.ink),
            )
          else
            _faces(context, pickable, chosen),
          if (others.isNotEmpty) ...[
            const SizedBox(height: 28),
            Semantics(
              header: true,
              child: Text(
                l10n.eventsAlsoThere,
                style: type.label.copyWith(color: colors.ink2),
              ),
            ),
            const SizedBox(height: 6),
            Text(
              l10n.eventsAlsoThereNote,
              style: type.small.copyWith(color: colors.ink2),
            ),
            const SizedBox(height: 12),
            _faces(context, others, chosen),
          ],
          const SizedBox(height: 20),
          Text(
            l10n.eventsAfterPicks,
            style: type.small.copyWith(color: colors.ink2),
          ),
          const SizedBox(height: 8),
        ],
      ),
    );
  }

  Widget _faces(
    BuildContext context,
    List<EventPerson> entries,
    Set<String> chosen,
  ) => LayoutBuilder(
    builder: (context, constraints) {
      const gap = 8.0;
      // Large text needs room for a name under each face.
      final large = MediaQuery.textScalerOf(context).scale(10) > 15;
      final columns = large
          ? 2
          : (constraints.maxWidth / 108).floor().clamp(2, 5);
      final width = (constraints.maxWidth - gap * (columns - 1)) / columns;
      return Wrap(
        spacing: gap,
        runSpacing: 16,
        children: [
          for (final entry in entries)
            SizedBox(
              key: ValueKey(entry.person.id),
              width: width,
              child: _Face(
                person: entry.person,
                pickable: entry.pickable,
                picked: chosen.contains(entry.person.id),
                onToggle: _sending
                    ? null
                    : () => setState(() {
                        _problem = null;
                        _chosen = chosen.contains(entry.person.id)
                            ? chosen.difference({entry.person.id})
                            : {...chosen, entry.person.id};
                      }),
                onReport: () => _report(entry.person),
              ),
            ),
        ],
      );
    },
  );
}

/// A page with nothing to pick, and why.
class _Stop extends StatelessWidget {
  const new({
    required this.title,
    required this.message,
    required this.actionLabel,
    required this.onAction,
    required this.onBack,
  });

  final String title;
  final String message;
  final String actionLabel;
  final VoidCallback onAction;
  final VoidCallback onBack;

  @override
  Widget build(BuildContext context) => MilaScaffold(
    onBack: onBack,
    backLabel: AppLocalizations.of(context).eventsBack,
    body: EmptyBlock(
      title: title,
      message: message,
      actionLabel: actionLabel,
      onAction: onAction,
    ),
  );
}

/// One person: their picture ticks them, and the corner reports or blocks.
class _Face extends ConsumerWidget {
  const new({
    required this.person,
    required this.pickable,
    required this.picked,
    required this.onToggle,
    required this.onReport,
  });

  final Person person;
  final bool pickable;
  final bool picked;
  final VoidCallback? onToggle;
  final VoidCallback onReport;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final colors = context.colors;
    final type = context.type;
    final name = person.firstName;
    final initial = name.isEmpty ? '' : name.characters.first;
    final photo = person.photo;
    final locked = photo?.locked ?? false;
    final path = locked ? null : photo?.path;
    final image = path == null
        ? null
        : ref.watch(photoProvider((path: path, small: false))).value;
    final words = l10n.eventsPickPerson(name, person.age);

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        AspectRatio(
          aspectRatio: 4 / 5,
          child: Stack(
            fit: StackFit.expand,
            children: [
              if (locked)
                ExcludeSemantics(
                  child: LockedPhoto(
                    initial: initial,
                    message: l10n.eventsPrivatePhoto,
                  ),
                )
              else
                ExcludeSemantics(
                  child: MilaImage(image: image, initial: initial),
                ),
              if (pickable)
                Semantics(
                  label: [words, ?person.area].join(', '),
                  button: true,
                  checked: picked,
                  child: Material(
                    type: MaterialType.transparency,
                    child: InkWell(onTap: onToggle),
                  ),
                ),
              if (picked) ...[
                IgnorePointer(
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      border: Border.all(color: colors.accent, width: 3),
                    ),
                  ),
                ),
                PositionedDirectional(
                  start: 8,
                  top: 8,
                  child: IgnorePointer(
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        color: colors.accent,
                        shape: BoxShape.circle,
                      ),
                      child: Padding(
                        padding: const EdgeInsets.all(5),
                        child: MilaIcon(
                          MilaIcons.check,
                          size: 14,
                          color: colors.onAccent,
                        ),
                      ),
                    ),
                  ),
                ),
              ],
              PositionedDirectional(
                end: 0,
                top: 0,
                child: IconButton(
                  onPressed: onReport,
                  tooltip: l10n.eventsReportPerson(name),
                  // A dark disc, so the dots show on any picture.
                  icon: DecoratedBox(
                    decoration: BoxDecoration(
                      color: MilaPalette.photo.paper.withValues(alpha: 0.6),
                      shape: BoxShape.circle,
                    ),
                    child: Padding(
                      padding: const EdgeInsets.all(4),
                      child: MilaIcon(
                        MilaIcons.more,
                        size: 18,
                        color: MilaPalette.photo.ink,
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 6),
        // The tick already says who this is.
        ExcludeSemantics(
          excluding: pickable,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                l10n.eventsPerson(name, person.age),
                style: type.bodyStrong.copyWith(color: colors.ink),
              ),
              if (person.area case final area?)
                Text(area, style: type.small.copyWith(color: colors.ink2)),
            ],
          ),
        ),
      ],
    );
  }
}
