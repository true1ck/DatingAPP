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
  privacy;

  @override
  String get wire => name;
}
