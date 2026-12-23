/// Taking a place, and giving it up.
library;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart';
import 'package:mila/core/analytics.dart';
import 'package:mila/core/errors.dart';
import 'package:mila/core/platform/platform.dart';
import 'package:mila/data/providers.dart';
import 'package:mila/features/events/application/events_providers.dart';

/// What the last tap did, until the next one.
enum RsvpChange { going, waitlisted, gaveUp, leftWaitlist }

final class RsvpState {
  const new({this.busy = false, this.problem, this.change});

  final bool busy;
  final AppError? problem;
  final RsvpChange? change;
}

final NotifierProviderFamily<RsvpController, RsvpState, String> rsvpProvider =
    NotifierProvider.autoDispose.family<RsvpController, RsvpState, String>(
      RsvpController.new,
    );

class RsvpController extends Notifier<RsvpState> {
  new(this.eventId);

  final String eventId;

  @override
  RsvpState build() => const RsvpState();

  /// [wasWaitlisted] only chooses the words for giving up.
  Future<void> set({required bool going, bool wasWaitlisted = false}) async {
    if (state.busy) return;
    state = const RsvpState(busy: true);
    final keepAlive = ref.keepAlive();
    try {
      final event = await ref
          .read(eventsRepositoryProvider)
          .rsvp(eventId, going: going);
      final waitlisted = event.myRsvp?.status == RsvpStatus.waitlisted;
      if (going) {
        ref.read(analyticsProvider).track(AnalyticsEvent.eventRsvped, {
          'event_id': eventId,
        });
        if (!waitlisted) ref.read(hapticsProvider).success();
      }
      await _reload();
      if (ref.mounted) {
        state = RsvpState(
          change: going
              ? (waitlisted ? RsvpChange.waitlisted : RsvpChange.going)
              : (wasWaitlisted ? RsvpChange.leftWaitlist : RsvpChange.gaveUp),
        );
      }
    } on AppError catch (error) {
      // After a refusal the event has usually moved on: show it, with why.
      if (error is RuleError) await _reload();
      if (ref.mounted) state = RsvpState(problem: error);
    } finally {
      keepAlive.close();
    }
  }

  Future<void> _reload() async {
    ref
      ..invalidate(eventProvider(eventId))
      ..invalidate(eventsProvider);
    try {
      await ref.read(eventProvider(eventId).future);
    } on AppError {
      // The screen shows its own failure.
    }
  }
}
