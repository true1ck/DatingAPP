/// Notifications, settings, privacy and support (api.md section 9).
library;

import 'package:mila/domain/json.dart';

final class NotificationItem {
  new fromJson(Json json)
    : id = json['id']! as String,
      kind = json['kind']! as String,
      title = json['title'] as String? ?? '',
      body = json['body'] as String? ?? '',
      route = json['route'] as String?,
      at = asTime(json['at']),
      read = json['read'] == true;

  final String id;
  final String kind;
  final String title;
  final String body;
  final String? route;
  final DateTime at;
  final bool read;
}

/// `my_email`: the address in use, one waiting for its code, and whether this
/// server sends email at all.
final class MemberEmail {
  new fromJson(Json json)
    : email = json['email'] as String?,
      pending = json['pending'] as String?,
      available = json['available'] != false;

  final String? email;
  final String? pending;
  final bool available;
}

/// Own `notification_settings` row. Both default to on.
final class NotificationSettings {
  const new({this.reminders = true, this.events = true});

  new fromJson(Json json)
    : reminders = json['reminders'] != false,
      events = json['events'] != false;

  final bool reminders;
  final bool events;
}

enum ExportState implements Wire {
  pending,
  processing,
  done,
  failed,
  unknown;

  @override
  String get wire => name;
}

/// `get_export` and `export-my-data`.
final class ExportStatus {
  new fromJson(Json json)
    : requestId = json['request_id']! as String,
      status = wire(ExportState.values, json['status'], ExportState.unknown),
      requestedAt = asTimeOrNull(json['requested_at']),
      expiresAt = asTimeOrNull(json['expires_at']);

  final String requestId;
  final ExportState status;
  final DateTime? requestedAt;
  final DateTime? expiresAt;
}

enum SupportTopic implements Wire {
  help,
  payment,
  safety,
  grievance,
  privacy,

  /// Offered only where a decision can be appealed, such as a suspension.
  appeal;

  @override
  String get wire => name;
}

/// One message to Mila and everything said after it (`get_support_threads`).
final class SupportThread {
  new fromJson(Json json)
    : reference = json['reference']! as String,
      topic = wireOrNull(SupportTopic.values, json['topic']),
      closed = json['status'] == 'closed',
      createdAt = asTime(json['created_at']),
      messages = asList(json['messages'], SupportMessage.fromJson);

  final String reference;
  final SupportTopic? topic;
  final bool closed;
  final DateTime createdAt;

  /// Oldest first; the first is the one the member sent.
  final List<SupportMessage> messages;
}

final class SupportMessage {
  new fromJson(Json json)
    : mine = json['from'] == 'you',
      body = json['body'] as String? ?? '',
      at = asTime(json['at']);

  final bool mine;
  final String body;
  final DateTime at;
}
