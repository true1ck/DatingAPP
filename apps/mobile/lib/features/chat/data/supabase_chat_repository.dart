import 'package:mila/core/cache.dart';
import 'package:mila/core/rpc.dart';
import 'package:mila/core/supabase.dart';
import 'package:mila/data/contracts/chat_repository.dart';
import 'package:mila/domain/json.dart';

final class SupabaseChatRepository implements ChatRepository {
  new(this._rpc, this._cache, {required this.cacheMessages});

  final Rpc _rpc;
  final OfflineCache _cache;

  /// False in browsers, which may be shared.
  final bool cacheMessages;

  @override
  Future<Conversation> conversation(String conversationId) =>
      _cache.readThrough(
        key: 'conversation:$conversationId',
        fetch: () => _rpc.call(
          'get_conversation',
          params: {'conversation_id': conversationId},
          parse: (data) => data,
        ),
        parse: (data) => Conversation.fromJson(asJson(data)),
      );

  @override
  Future<List<Message>> messages(
    String conversationId, {
    DateTime? before,
    int pageSize = 50,
  }) {
    Future<Object?> fetch() => _rpc.call(
      'get_messages',
      params: {
        'conversation_id': conversationId,
        'before': before?.toUtc().toIso8601String(),
        'page_size': pageSize,
      },
      parse: (data) => data,
    );
    List<Message> parse(Object? data) => asList(data, Message.fromJson);

    if (before != null || !cacheMessages) return fetch().then(parse);
    return _cache.readThrough(
      key: 'chat:$conversationId',
      fetch: fetch,
      parse: parse,
    );
  }

  @override
  Future<Message> send({
    required String id,
    required String conversationId,
    required String body,
  }) => _rpc.call(
    'send_message',
    params: {'id': id, 'conversation_id': conversationId, 'body': body},
    parse: (data) => Message.fromJson(asJson(data)),
  );

  @override
  Future<void> markRead(String conversationId) =>
      _rpc.command('mark_read', {'conversation_id': conversationId});

  @override
  Stream<ChatSignal> watch(String conversationId) =>
      watchMine(_rpc.client, 'message')
          // The channel carries every chat of this member's.
          .where(
            (signal) =>
                signal is! RowChanged ||
                signal.record['conversation_id'] == conversationId,
          )
          .map(
            (signal) => switch (signal) {
              RowChanged(:final record) => ChatMessageSignal(
                Message.fromJson(record),
              ),
              RowsConnected() => const ChatConnected(),
              RowsDisconnected() => const ChatDisconnected(),
            },
          );
}
