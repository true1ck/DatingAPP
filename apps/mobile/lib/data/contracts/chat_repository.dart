import 'package:mila/domain/chat.dart';

export 'package:mila/domain/chat.dart';

abstract interface class ChatRepository {
  Future<Conversation> conversation(String conversationId);

  /// Newest first. The first page is cached on phones.
  Future<List<Message>> messages(
    String conversationId, {
    DateTime? before,
    int pageSize = 50,
  });

  /// [id] is made on the phone; sending it again returns the stored message.
  Future<Message> send({
    required String id,
    required String conversationId,
    required String body,
  });

  /// Clears the unread badge. The other person never sees this.
  Future<void> markRead(String conversationId);

  /// Live messages for one open chat. Cancel the subscription to leave.
  Stream<ChatSignal> watch(String conversationId);
}
