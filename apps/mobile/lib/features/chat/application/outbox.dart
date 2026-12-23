/// Messages on their way. Each gets its id here, once, and keeps it until the
/// server has the message, so sending again never sends twice. On phones the
/// queue is kept (encrypted) across restarts; in a browser, which may be
/// shared, it lives in memory only.
library;

import 'dart:async';

import 'package:collection/collection.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:mila/core/cache.dart';
import 'package:mila/core/clock.dart';
import 'package:mila/core/connectivity.dart';
import 'package:mila/core/errors.dart';
import 'package:mila/core/ids.dart';
import 'package:mila/core/logger.dart';
import 'package:mila/core/platform/platform.dart';
import 'package:mila/core/session.dart';
import 'package:mila/data/providers.dart';
import 'package:mila/domain/json.dart';

enum OutgoingStatus {
  sending,

  /// No connection; it goes by itself when there is one.
  waiting,

  /// It didn't go; a tap tries again.
  failed,

  /// The server will never take it, for example the chat has closed.
  rejected,
}

final class Outgoing {
  const new({
    required this.id,
    required this.conversationId,
    required this.body,
    required this.createdAt,
    this.status = OutgoingStatus.sending,
    this.problem,
  });

  factory fromJson(Json json) => Outgoing(
    id: json['id']! as String,
    conversationId: json['conversation_id']! as String,
    body: json['body']! as String,
    createdAt: asTime(json['created_at']),
    status:
        OutgoingStatus.values.asNameMap()[json['status']] ??
        OutgoingStatus.sending,
  );

  final String id;
  final String conversationId;
  final String body;
  final DateTime createdAt;
  final OutgoingStatus status;
  final AppError? problem;

  Outgoing withStatus(OutgoingStatus status, [AppError? problem]) => Outgoing(
    id: id,
    conversationId: conversationId,
    body: body,
    createdAt: createdAt,
    status: status,
    problem: problem,
  );

  Json toJson() => {
    'id': id,
    'conversation_id': conversationId,
    'body': body,
    'created_at': createdAt.toUtc().toIso8601String(),
    'status': status.name,
  };
}

/// Lives as long as the app, so a message leaves even after its chat is closed.
final chatOutboxProvider = NotifierProvider<ChatOutbox, List<Outgoing>>(
  ChatOutbox.new,
);

const _key = 'chat_outbox';
const _again = Duration(seconds: 10);

class ChatOutbox extends Notifier<List<Outgoing>> {
  final _sent = StreamController<Message>.broadcast();
  Future<void>? _loading;
  Timer? _retry;
  bool _running = false;
  bool _more = false;

  /// Moves on when another member signs in.
  int _owner = 0;

  /// Messages the server has just accepted.
  Stream<Message> get sent => _sent.stream;

  @override
  List<Outgoing> build() {
    ref.watch(sessionProvider.select((session) => session.userId));
    ref
      ..listen(connectivityProvider, (was, online) {
        if (online && was == false) unawaited(flush());
      })
      ..onDispose(() => _retry?.cancel());
    _owner++;
    _loading = null;
    return const [];
  }

  /// Reads what was left from before and sends it. Safe to call often.
  Future<void> resume() async {
    // Only once signed in: the cache is bound to the member by then.
    if (ref.read(sessionProvider) is! SignedIn) return;
    await (_loading ??= _load());
    await flush();
  }

  Future<void> send(String conversationId, String body) async {
    final item = Outgoing(
      id: newId(),
      conversationId: conversationId,
      body: body,
      createdAt: ref.read(clockProvider)(),
    );
    await (_loading ??= _load());
    state = [...state, item];
    await _save();
    await flush();
  }

  Future<void> retry(String id) async {
    _set(id, OutgoingStatus.sending);
    await flush();
  }

  Future<void> _load() async {
    if (!cachesMessages) return;
    final owner = _owner;
    try {
      final saved = await ref.read(offlineCacheProvider).get(_key);
      if (saved is! List || owner != _owner) return;
      final known = {for (final item in state) item.id};
      state = [
        for (final entry in saved)
          if (_restored(asJson(entry)) case final item
              when !known.contains(item.id))
            item,
        ...state,
      ];
    } on Exception catch (error) {
      logError('outbox unreadable', error);
    }
  }

  /// Whatever was waiting is tried again.
  static Outgoing _restored(Json json) {
    final item = Outgoing.fromJson(json);
    return item.status == OutgoingStatus.waiting
        ? item.withStatus(OutgoingStatus.sending)
        : item;
  }

  Future<void> _save() async {
    if (!cachesMessages) return;
    try {
      await ref.read(offlineCacheProvider).put(_key, [
        for (final item in state) item.toJson(),
      ]);
    } on Exception catch (error) {
      logError('outbox not saved', error);
    }
  }

  void _set(String id, OutgoingStatus status, [AppError? problem]) {
    Outgoing changed(Outgoing item) =>
        item.id == id ? item.withStatus(status, problem) : item;
    state = [for (final item in state) changed(item)];
    unawaited(_save());
  }

  /// Sends in order, one at a time.
  Future<void> flush() async {
    if (_running) {
      _more = true;
      return;
    }
    _running = true;
    _retry?.cancel();
    try {
      do {
        _more = false;
        await _pass();
      } while (_more);
    } finally {
      _running = false;
    }
  }

  Future<void> _pass() async {
    final owner = _owner;
    // A chat that has to wait keeps its later messages waiting behind.
    final held = <String>{};
    final tried = <String>{};
    while (true) {
      final next = state.firstWhereOrNull(
        (item) =>
            (item.status == OutgoingStatus.sending ||
                item.status == OutgoingStatus.waiting) &&
            !held.contains(item.conversationId) &&
            !tried.contains(item.id),
      );
      if (next == null) break;
      tried.add(next.id);
      _set(next.id, OutgoingStatus.sending);
      try {
        final message = await ref
            .read(chatRepositoryProvider)
            .send(
              id: next.id,
              conversationId: next.conversationId,
              body: next.body,
            );
        if (owner != _owner) return;
        _sent.add(message);
        state = [
          for (final item in state)
            if (item.id != next.id) item,
        ];
        await _save();
      } on NetworkError catch (error) {
        if (owner != _owner) return;
        held.add(next.conversationId);
        for (final item in state) {
          if (item.conversationId == next.conversationId &&
              item.status == OutgoingStatus.sending) {
            _set(item.id, OutgoingStatus.waiting, error);
          }
        }
        _retry = Timer(_again, () => unawaited(flush()));
      } on RuleError catch (error) {
        if (owner != _owner) return;
        final never = const {
          'chat_closed',
          'not_found',
          'invalid_message',
        }.contains(error.code);
        _set(
          next.id,
          never ? OutgoingStatus.rejected : OutgoingStatus.failed,
          error,
        );
      } on AppError catch (error) {
        if (owner != _owner) return;
        _set(next.id, OutgoingStatus.failed, error);
      }
    }
  }
}
