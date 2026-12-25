/// What holds introductions back (`get_standing`), and what cancelling a date
/// would cost.
library;

import 'package:mila/domain/json.dart';

/// Why new introductions are paused until a day.
enum PauseReason implements Wire {
  cancellations('cancellations'),
  missedDate('missed_date');

  new(this.wire);

  @override
  final String wire;
}

/// Why a new selfie is wanted. `check` says no more than that: who said what
/// about someone is not for them.
enum NewSelfieReason implements Wire {
  yearly,
  photos,
  check,
  staff;

  @override
  String get wire => name;
}

/// A selfie asked of an approved member.
final class NewSelfie {
  new fromJson(Json json)
    : id = json['id']! as String,
      reason = wire(
        NewSelfieReason.values,
        json['reason'],
        NewSelfieReason.check,
      ),
      dueBy = asTime(json['due_by']),
      waiting = json['waiting'] == true,
      held = json['held'] == true,
      refused = json['refused'] as String?;

  /// Sent with the picture, as the first selfie's `ref` is.
  final String id;
  final NewSelfieReason reason;

  /// New introductions stop at this time if it isn't sent.
  final DateTime dueBy;

  /// Sent, and someone is looking at it.
  final bool waiting;

  /// New introductions have stopped until this is done.
  final bool held;

  /// Why the last one could not be used.
  final String? refused;
}

final class AgeRange {
  new fromJson(Json json) : min = asInt(json['min']), max = asInt(json['max']);

  final int min;
  final int max;
}

final class Standing {
  const new({
    this.pausedUntil,
    this.pauseReason,
    this.newSelfie,
    this.matchingAges,
  });

  new fromJson(Json json)
    : pausedUntil = asTimeOrNull(asJsonOrNull(json['pause'])?['until']),
      pauseReason = wireOrNull(
        PauseReason.values,
        asJsonOrNull(json['pause'])?['reason'],
      ),
      newSelfie = switch (asJsonOrNull(json['new_selfie'])) {
        final selfie? => NewSelfie.fromJson(selfie),
        null => null,
      },
      matchingAges = switch (asJsonOrNull(json['matching_ages'])) {
        final ages? => AgeRange.fromJson(ages),
        null => null,
      };

  final DateTime? pausedUntil;
  final PauseReason? pauseReason;
  final NewSelfie? newSelfie;

  /// Set when the member's age is outside the ones matched for now.
  final AgeRange? matchingAges;
}

/// `cancel_warning`.
final class CancelWarning {
  new fromJson(Json json)
    : counts = json['counts'] == true,
      late = json['late'] == true,
      pauses = json['pauses'] == true;

  /// The date has an agreed time, so cancelling it is counted.
  final bool counts;

  /// Less than six hours ahead.
  final bool late;

  /// The second in 30 days: new introductions pause for a week.
  final bool pauses;
}
