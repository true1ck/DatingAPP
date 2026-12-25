/// Check-ins, sharing, feedback, reports and blocks (api.md section 7).
library;

import 'package:mila/domain/json.dart';

enum CheckinAnswer implements Wire {
  allGood('all_good'),

  /// "I've left and I'm fine."
  left('left'),
  needHelp('need_help');

  new(this.wire);

  @override
  final String wire;
}

final class Checkin {
  new fromJson(Json json)
    : dueAt = asTime(json['due_at']),
      answeredAt = asTimeOrNull(json['answered_at']),
      answer = wireOrNull(CheckinAnswer.values, json['answer']);

  final DateTime dueAt;
  final DateTime? answeredAt;
  final CheckinAnswer? answer;
}

/// `checkin`.
final class CheckinResult {
  new fromJson(Json json)
    : checkin = Checkin.fromJson(asJson(json['checkin'])),
      emergencyNumber = json['emergency_number'] as String? ?? '112';

  final Checkin checkin;
  final String emergencyNumber;
}

/// `create_share_link`.
final class ShareLink {
  new fromJson(Json json)
    : url = json['url']! as String,
      expiresAt = asTime(json['expires_at']);

  final String url;
  final DateTime expiresAt;
}

enum MeetAgain implements Wire {
  yes('yes'),
  notSure('not_sure'),
  no('no');

  new(this.wire);

  @override
  final String wire;
}

enum MatchedProfile implements Wire {
  yes,
  mostly,
  no;

  @override
  String get wire => name;
}

/// What `submit_feedback` takes. The three answers are needed when the other
/// person showed up.
final class DateFeedback {
  const new({
    required this.otherShowedUp,
    this.meetAgain,
    this.matchedProfile,
    this.feltSafe,
    this.comment,
  });

  final bool otherShowedUp;
  final MeetAgain? meetAgain;
  final MatchedProfile? matchedProfile;
  final bool? feltSafe;
  final String? comment;
}

final class FeedbackResult {
  new fromJson(Json json) : bothYes = json['both_yes'] == true;

  /// The server says true only when both said yes, and nothing otherwise.
  final bool bothYes;
}

enum ReportCategory implements Wire {
  fake('fake'),
  harassment('harassment'),
  scam('scam'),
  safety('safety'),
  underage('underage'),
  inappropriate('inappropriate'),
  noShow('no_show'),
  other('other');

  new(this.wire);

  @override
  final String wire;
}

enum ContextType implements Wire {
  profile,
  intro,
  chat,
  date,
  event,
  feedback;

  @override
  String get wire => name;
}

/// `report_user`.
final class ReportReceipt {
  new fromJson(Json json)
    : reportId = json['report_id']! as String,
      reference = json['reference']! as String,
      added = json['added'] == true;

  final String reportId;
  final String reference;

  /// It went into a report already made, under the same reference.
  final bool added;
}

enum ReportStatus implements Wire {
  open('open'),
  inReview('in_review'),
  actioned('actioned'),
  dismissed('dismissed'),
  unknown('unknown');

  new(this.wire);

  @override
  final String wire;
}

/// A row of the member's own `reports`.
final class MyReport {
  new fromJson(Json json)
    : id = json['id']! as String,
      contextType = wireOrNull(ContextType.values, json['context_type']),
      category = wire(
        ReportCategory.values,
        json['category'],
        ReportCategory.other,
      ),
      details = json['details'] as String?,
      status = wire(ReportStatus.values, json['status'], ReportStatus.unknown),
      createdAt = asTime(json['created_at']);

  static const columns =
      'id,reporter_id,reported_id,context_type,context_id,category,details,'
      'status,created_at';

  final String id;
  final ContextType? contextType;
  final ReportCategory category;
  final String? details;
  final ReportStatus status;
  final DateTime createdAt;
}

/// `safety_people`: someone the member can report or block, and where they met.
final class SafetyPerson {
  new fromJson(Json json)
    : id = json['user_id']! as String,
      firstName = json['first_name'] as String? ?? '',
      context = wire(
        ContextType.values,
        json['context_type'],
        ContextType.profile,
      ),
      contextId = json['context_id']! as String,
      at = asTime(json['at']);

  final String id;
  final String firstName;
  final ContextType context;
  final String contextId;
  final DateTime at;
}

/// `list_blocks`.
final class BlockedMember {
  new fromJson(Json json)
    : id = json['id']! as String,
      firstName = json['first_name'] as String? ?? '',
      blockedAt = asTime(json['blocked_at']);

  final String id;
  final String firstName;
  final DateTime blockedAt;
}
