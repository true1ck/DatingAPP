/// Chat (api.md section 6).
library;

import 'package:mila/domain/json.dart';
import 'package:mila/domain/person.dart';

export 'package:mila/domain/person.dart' show Person, Picture;

enum MessageTip implements Wire {
  neverSendMoney('never_send_money');

  new(this.wire);

  @override
  final String wire;
}

/// There is deliberately no "delivered" state: it would show a held message.
final class Message {
  new fromJson(Json json)
    : raw = json,
      id = json['id']! as String,
      conversationId = json['conversation_id']! as String,
      senderId = json['sender_id']! as String,
      body = json['body']! as String,
      createdAt = asTime(json['created_at']),
      tip = wireOrNull(MessageTip.values, json['tip']);

  final Json raw;
  final String id;
  final String conversationId;
  final String senderId;
  final String body;
  final DateTime createdAt;

  /// Set only for the recipient of a flagged message.
  final MessageTip? tip;

  /// Server order: by time, then by id.
  static int compare(Message a, Message b) {
    final byTime = a.createdAt.compareTo(b.createdAt);
    return byTime != 0 ? byTime : a.id.compareTo(b.id);
  }
}

/// `get_conversation`.
final class Conversation {
  new fromJson(Json json)
    : id = json['id']! as String,
      dateId = json['date_id']! as String,
      other = Person.fromJson(asJson(json['other'])),
      isOpen = json['is_open'] == true,
      closesAt = asTimeOrNull(json['closes_at']),
      closedAt = asTimeOrNull(json['closed_at']),
      readOnlyUntil = asTimeOrNull(json['read_only_until']);

  final String id;
  final String dateId;
  final Person other;
  final bool isOpen;
  final DateTime? closesAt;
  final DateTime? closedAt;
  final DateTime? readOnlyUntil;
}

/// What the live channel of an open chat reports.
sealed class ChatSignal {
  const new();
}

/// A message arrived, or a held one was released. Merge by id.
final class ChatMessageSignal extends ChatSignal {
  const new(this.message);

  final Message message;
}

/// The channel (re)connected. Realtime never replays, so read again.
final class ChatConnected extends ChatSignal {
  const new();
}

/// The channel is down; poll until it comes back.
final class ChatDisconnected extends ChatSignal {
  const new();
}
