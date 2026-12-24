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

/// What the safety words under a flagged message should be about, worst first.
/// The server says only that it was flagged, so its words are read here.
enum TipKind {
  money,
  link,
  elsewhere,
  number;

  static final _money = RegExp(
    r'₹|\brs\.? ?\d|\b(inr|rupees?|paise|paisa|money|loan|cash|funds|upi|g ?pay|'
    'google ?pay|phone ?pe|paytm|bank|account|ifsc|neft|imps|rtgs|wallet|otp|'
    r'crypto|bitcoin|btc|usdt|forex|trading|invest\w*|gift ?cards?|qr)\b|'
    // A UPI id: like an e-mail address with no dot after the at.
    r'[a-z0-9._-]{2,}@[a-z]{2,}(?![a-z0-9]|\.[a-z])',
    caseSensitive: false,
  );
  static final _app = RegExp(
    r'@[a-z0-9-]+\.[a-z]{2,}|'
    r'\b(whats ?app|watsapp|telegram|insta\w*|snapchat|signal|e-?mail)\b',
    caseSensitive: false,
  );
  static final _link = RegExp(
    r'https?:|\bwww\.|\b[a-z0-9-]{2,}\.'
    r'(com|net|org|io|xyz|link|top|online|shop|site|info|app|gg|ly|in|me|co)\b',
    caseSensitive: false,
  );
  static final _number = RegExp(r'(\d[\s().-]*){8,}');

  /// Money when nothing tells it apart: the warning that matters most.
  static TipKind of(String body) {
    if (_money.hasMatch(body)) return money;
    if (_app.hasMatch(body)) return elsewhere;
    if (_link.hasMatch(body)) return link;
    if (_number.hasMatch(body)) return number;
    return money;
  }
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
