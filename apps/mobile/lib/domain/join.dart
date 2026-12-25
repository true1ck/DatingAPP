import 'package:mila/domain/enums.dart';
import 'package:mila/domain/json.dart';

enum CodeKind implements Wire {
  invite,
  partner,
  event,
  unknown;

  @override
  String get wire => name;
}

/// Where someone stands on the waitlist. The server gives a band, never a
/// number.
enum WaitBand implements Wire {
  soon,
  weeks,
  later;

  @override
  String get wire => name;
}

/// `check_code`.
final class CodeInfo {
  new fromJson(Json json)
    : kind = wire(CodeKind.values, json['kind'], CodeKind.unknown),
      cityCode = json['city_code'] as String?,
      eventId = json['event_id'] as String?;

  final CodeKind kind;
  final String? cityCode;

  /// The event an `event` code is for.
  final String? eventId;
}

/// `redeem_code`.
final class RedeemResult {
  new fromJson(Json json)
    : alreadyMember = json['already_member'] == true,
      kind = wireOrNull(CodeKind.values, json['kind']),
      cityCode = json['city_code'] as String?,
      partnerId = json['partner_id'] as String?;

  final bool alreadyMember;
  final CodeKind? kind;
  final String? cityCode;

  /// Who brought them, for a partner's or an event's code.
  final String? partnerId;
}

/// `join_waitlist`.
final class WaitlistJoin {
  new fromJson(Json json)
    : positionBand = wire(
        WaitBand.values,
        json['position_band'],
        WaitBand.later,
      ),
      admitted = json['admitted'] == true;

  final WaitBand positionBand;
  final bool admitted;
}

/// `get_waitlist`.
final class WaitlistEntry {
  new fromJson(Json json)
    : cityCode = json['city_code']! as String,
      gender = wireOrNull(Gender.values, json['gender']),
      positionBand = wire(
        WaitBand.values,
        json['position_band'],
        WaitBand.later,
      ),
      joinedAt = asTime(json['joined_at']),
      admitted = json['admitted'] == true;

  final String cityCode;
  final Gender? gender;
  final WaitBand positionBand;
  final DateTime joinedAt;
  final bool admitted;
}

/// `create_invite`. The link is `{site_url}/i/{code}`.
final class NewInvite {
  new fromJson(Json json)
    : code = json['code']! as String,
      expiresAt = asTime(json['expires_at']);

  final String code;
  final DateTime expiresAt;
}

/// A row of the member's own `invites`.
final class InviteRecord {
  new fromJson(Json json)
    : code = json['code']! as String,
      redeemedAt = asTimeOrNull(json['redeemed_at']),
      expiresAt = asTime(json['expires_at']),
      createdAt = asTime(json['created_at']);

  final String code;
  final DateTime? redeemedAt;
  final DateTime expiresAt;
  final DateTime createdAt;
}
