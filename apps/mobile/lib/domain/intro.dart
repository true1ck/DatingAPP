/// Introductions (api.md section 4).
library;

import 'package:mila/domain/json.dart';
import 'package:mila/domain/person.dart';

export 'package:mila/domain/person.dart';

enum IntroStatus implements Wire {
  /// The member can answer.
  open,

  /// The member said yes; the other has not answered.
  waiting,
  mutual,

  /// One of the two passed. The app never says who.
  closed,
  expired,
  unknown;

  @override
  String get wire => name;
}

enum IntroSource implements Wire {
  weekly,
  event,
  manual,
  unknown;

  @override
  String get wire => name;
}

enum ResponseKind implements Wire {
  yes,
  pass;

  @override
  String get wire => name;
}

enum YesTargetType implements Wire {
  profile,
  photo,
  prompt;

  @override
  String get wire => name;
}

/// What a yes is about.
final class YesTarget {
  const new profile() : type = YesTargetType.profile, id = null;
  const new photo(String this.id) : type = YesTargetType.photo;
  const new prompt(String this.id) : type = YesTargetType.prompt;

  final YesTargetType type;
  final String? id;
}

enum PassReason implements Wire {
  values_('values'),
  distance('distance'),
  attraction('attraction'),
  timing('timing'),
  other('other'),
  preferNot('prefer_not');

  new(this.wire);

  @override
  final String wire;
}

final class YesHint {
  new fromJson(Json json)
    : targetType = wire(
        YesTargetType.values,
        json['target_type'],
        YesTargetType.profile,
      ),
      targetId = json['target_id'] as String?,
      promptQuestion = json['prompt_question'] as String?,
      note = json['note'] as String?;

  final YesTargetType targetType;
  final String? targetId;
  final String? promptQuestion;
  final String? note;
}

final class MyResponse {
  new fromJson(Json json)
    : kind = wire(ResponseKind.values, json['kind'], ResponseKind.pass),
      targetType = wireOrNull(YesTargetType.values, json['target_type']),
      targetId = json['target_id'] as String?,
      note = json['note'] as String?,
      passReason = wireOrNull(PassReason.values, json['pass_reason']),
      respondedAt = asTime(json['responded_at']);

  final ResponseKind kind;
  final YesTargetType? targetType;
  final String? targetId;
  final String? note;
  final PassReason? passReason;
  final DateTime respondedAt;
}

final class Intro {
  new fromJson(Json json)
    : introId = json['intro_id']! as String,
      source = wire(IntroSource.values, json['source'], IntroSource.unknown),
      status = wire(IntroStatus.values, json['status'], IntroStatus.unknown),
      sentAt = asTime(json['sent_at']),
      expiresAt = asTime(json['expires_at']),
      other = Person.fromJson(asJson(json['other'])),
      note = json['note'] as String?,
      myResponse = json['my_response'] == null
          ? null
          : MyResponse.fromJson(asJson(json['my_response'])),
      theirYesHint = json['their_yes_hint'] == null
          ? null
          : YesHint.fromJson(asJson(json['their_yes_hint'])),
      dateId = json['date_id'] as String?;

  final String introId;
  final IntroSource source;
  final IntroStatus status;
  final DateTime sentAt;
  final DateTime expiresAt;
  final Person other;
  final String? note;
  final MyResponse? myResponse;
  final YesHint? theirYesHint;
  final String? dateId;
}

enum DropOutcome implements Wire {
  introduced('introduced'),
  noStrongMatch('no_strong_match'),
  notInPool('not_in_pool'),
  unknown('unknown');

  new(this.wire);

  @override
  final String wire;
}

/// Whether a member whose introductions are paused can still say they were
/// there, or has and nobody has decided.
enum PauseQuestion implements Wire {
  open,
  checking;

  @override
  String get wire => name;
}

/// `get_week_intros`.
final class WeekIntros {
  new fromJson(Json json, {this.saved = false})
    : intros = asList(json['intros'], Intro.fromJson),
      nextDropAt = asTimeOrNull(json['next_drop_at']),
      matchingOpen = json['matching_open'] == true,
      paused = json['paused'] == true,
      hadIntros = json['had_intros'] == true,
      // A server without `on_hold` said "on hold" with `suspended`.
      onHold = json['on_hold'] == true || json['suspended'] == true,
      suspended = json.containsKey('on_hold') && json['suspended'] == true,
      pausedUntil = asTimeOrNull(json['paused_until']),
      pauseQuestion = wireOrNull(PauseQuestion.values, json['pause_question']),
      lastDrop = json['last_drop'] == null
          ? null
          : LastDrop.fromJson(asJson(json['last_drop'])),
      reveal = json['reveal'] == null
          ? null
          : Reveal.fromJson(asJson(json['reveal']));

  /// Kept from before: the server could not be reached just now.
  final bool saved;

  /// Everything sent in the last seven days, newest first.
  final List<Intro> intros;

  /// Null while matching is not open in the city.
  final DateTime? nextDropAt;
  final bool matchingOpen;
  final bool paused;

  /// Introductions were made before, weekly or by hand, however long ago.
  final bool hadIntros;

  /// Introductions are stopped: a suspension, or staff checking something.
  final bool onHold;

  /// Staff have suspended the account.
  final bool suspended;

  /// After a missed date: no new introductions until then.
  final DateTime? pausedUntil;

  /// Where the member's own word about that date stands.
  final PauseQuestion? pauseQuestion;
  final LastDrop? lastDrop;

  /// Set until `mark_drop_seen`; drives the reveal once.
  final Reveal? reveal;
}

final class LastDrop {
  new fromJson(Json json)
    : at = asTime(json['at']),
      outcome = wire(DropOutcome.values, json['outcome'], DropOutcome.unknown);

  final DateTime at;
  final DropOutcome outcome;
}

final class Reveal {
  new fromJson(Json json)
    : runId = json['run_id']! as String,
      introIds = asStrings(json['intro_ids']),
      at = asTimeOrNull(json['at']);

  final String runId;
  final List<String> introIds;

  /// When these were sent.
  final DateTime? at;
}

/// `respond_to_intro`.
final class IntroAnswer {
  new fromJson(Json json)
    : status = wire(IntroStatus.values, json['status'], IntroStatus.unknown),
      dateId = json['date_id'] as String?;

  final IntroStatus status;

  /// Only on `mutual`.
  final String? dateId;
}
