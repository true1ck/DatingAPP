/// One open chat: what was said, what arrives, and keeping up when the live
/// channel drops.
library;

import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart';
import 'package:mila/core/connectivity.dart';
import 'package:mila/core/errors.dart';
import 'package:mila/core/logger.dart';
import 'package:mila/core/notifications.dart';
import 'package:mila/core/platform/platform.dart';
import 'package:mila/core/session.dart';
import 'package:mila/data/dates_revision.dart';
import 'package:mila/data/providers.dart';
import 'package:mila/features/chat/application/outbox.dart';

final class ChatState {
  const new({
    this.date,
    this.conversation,
    this.messages = const [],
    this.loaded = false,
    this.error,
    this.hasMore = false,
    this.olderFailed = false,
  });

  final DateCard? date;

  /// Null once loaded means the date has no chat yet.
  final Conversation? conversation;

  /// Oldest first.
  final List<Message> messages;
  final bool loaded;

  /// Why the first read failed.
  final AppError? error;
  final bool hasMore;
  final bool olderFailed;

  ChatState copyWith({
    DateCard? date,
    Conversation? conversation,
    List<Message>? messages,
    bool? hasMore,
    bool? olderFailed,
  }) => ChatState(
    date: date ?? this.date,
    conversation: conversation ?? this.conversation,
    messages: messages ?? this.messages,
    loaded: loaded,
    error: error,
    hasMore: hasMore ?? this.hasMore,
    olderFailed: olderFailed ?? this.olderFailed,
  );
}

/// By date id.
final NotifierProviderFamily<ChatController, ChatState, String> chatProvider =
    NotifierProvider.autoDispose.family<ChatController, ChatState, String>(
      ChatController.new,
    );

const chatPageSize = 50;
const _patience = Duration(seconds: 10);
const _pollEvery = Duration(seconds: 5);

class ChatController extends Notifier<ChatState> {
  new(this.dateId);

  final String dateId;

  StreamSubscription<ChatSignal>? _signals;
  StreamSubscription<Message>? _sends;
  Timer? _down;
  Timer? _poll;
  bool _visible = true;
  bool _loadingOlder = false;
  String? _readUpTo;

  /// The dates revision this chat caused itself, by reading.
  int? _ownRevision;

  String? get _me => ref.read(sessionProvider).userId;

  @override
  ChatState build() {
    final chat = ref.watch(chatRepositoryProvider);
    String? open;
    ref
      ..listen(connectivityProvider, (was, online) {
        if (online && was == false && state.error != null) unawaited(load());
      })
      // A cancelled or rebooked date changes whether one can write.
      ..listen(datesRevisionProvider, (_, revision) {
        if (revision != _ownRevision) unawaited(_refreshInfo());
      })
      ..listen(chatOutboxProvider, (_, items) {
        final closed = items.any(
          (item) =>
              item.conversationId == state.conversation?.id &&
              item.status == OutgoingStatus.rejected,
        );
        if (closed && (state.conversation?.isOpen ?? false)) {
          unawaited(_refreshInfo());
        }
      })
      ..onDispose(() {
        unawaited(_signals?.cancel());
        unawaited(_sends?.cancel());
        _down?.cancel();
        _poll?.cancel();
        _signals = null;
        // Leaves a fresh last page behind for reading offline.
        if (open case final id? when cachesMessages) {
          unawaited(
            chat.messages(id).then<void>((_) {}, onError: (Object _) {}),
          );
        }
      });
    _sends = ref.read(chatOutboxProvider.notifier).sent.listen((message) {
      if (message.conversationId == state.conversation?.id) _merge([message]);
    });
    scheduleMicrotask(() async {
      await load();
      if (ref.mounted) open = state.conversation?.id;
    });
    return const ChatState();
  }

  Future<void> load() async {
    if (state.error != null) state = const ChatState();
    try {
      final date = await ref.read(datesRepositoryProvider).date(dateId);
      final id = date.conversationId;
      if (id == null) {
        if (ref.mounted) state = ChatState(date: date, loaded: true);
        return;
      }
      final chat = ref.read(chatRepositoryProvider);
      final conversation = await chat.conversation(id);
      final page = await chat.messages(id);
      if (!ref.mounted) return;
      state = ChatState(
        date: date,
        conversation: conversation,
        messages: _merged(state.messages, page),
        loaded: true,
        hasMore: page.length >= chatPageSize,
      );
      unawaited(ref.read(chatOutboxProvider.notifier).resume());
      _signals ??= chat
          .watch(id)
          .listen(_onSignal, onError: (Object _) => _disconnected());
      _markRead(force: date.unread > 0);
    } on AppError catch (error) {
      if (ref.mounted) state = ChatState(error: error);
    }
  }

  Future<void> loadOlder() async {
    final id = state.conversation?.id;
    if (id == null || !state.hasMore || _loadingOlder) return;
    if (state.messages.isEmpty) return;
    _loadingOlder = true;
    if (state.olderFailed) state = state.copyWith(olderFailed: false);
    try {
      final page = await ref
          .read(chatRepositoryProvider)
          .messages(id, before: state.messages.first.createdAt);
      if (!ref.mounted) return;
      state = state.copyWith(
        messages: _merged(state.messages, page),
        hasMore: page.length >= chatPageSize,
      );
    } on AppError {
      if (ref.mounted) state = state.copyWith(olderFailed: true);
    } finally {
      _loadingOlder = false;
    }
  }

  void send(String text) {
    final id = state.conversation?.id;
    final body = text.trim();
    if (id == null || body.isEmpty) return;
    unawaited(ref.read(chatOutboxProvider.notifier).send(id, body));
  }

  Future<void> retry(String messageId) =>
      ref.read(chatOutboxProvider.notifier).retry(messageId);

  /// Whether the member can see the chat: nothing is marked read behind a
  /// locked screen.
  void seen({required bool visible}) {
    if (_visible == visible) return;
    _visible = visible;
    if (visible) unawaited(_refresh());
  }

  void _onSignal(ChatSignal signal) {
    switch (signal) {
      case ChatConnected():
        _down?.cancel();
        _poll?.cancel();
        _down = _poll = null;
        unawaited(_refresh());
      case ChatDisconnected():
        _disconnected();
      case ChatMessageSignal(:final message):
        if (message.conversationId != state.conversation?.id) return;
        _merge([message]);
        if (message.senderId != _me) {
          // A live row carries no safety tip; the read does.
          if (message.tip == null) unawaited(_refresh());
          _markRead();
        }
    }
  }

  /// After ten seconds without the channel, read every five.
  void _disconnected() {
    _down ??= Timer(_patience, () {
      _poll = Timer.periodic(_pollEvery, (_) => unawaited(_refresh()));
    });
  }

  /// The newest page again, and whether one can still write.
  Future<void> _refresh() async {
    final id = state.conversation?.id;
    if (id == null) return;
    try {
      final chat = ref.read(chatRepositoryProvider);
      final page = await chat.messages(id);
      final conversation = await chat.conversation(id);
      if (!ref.mounted) return;
      // More than a page went by unseen: start again from the newest, so
      // there is no hole in the middle.
      final known = {for (final message in state.messages) message.id};
      final gap =
          page.length >= chatPageSize &&
          state.messages.isNotEmpty &&
          page.every((message) => !known.contains(message.id));
      state = state.copyWith(
        conversation: conversation,
        messages: _merged(gap ? const [] : state.messages, page),
        hasMore: gap || state.hasMore,
      );
      _markRead();
    } on AppError catch (error) {
      logError('chat refresh', error.code);
    }
  }

  Future<void> _refreshInfo() async {
    final id = state.conversation?.id;
    if (id == null) return;
    try {
      final conversation = await ref
          .read(chatRepositoryProvider)
          .conversation(id);
      final date = await ref.read(datesRepositoryProvider).date(dateId);
      if (ref.mounted) {
        state = state.copyWith(conversation: conversation, date: date);
      }
    } on AppError catch (error) {
      logError('chat refresh', error.code);
    }
  }

  void _merge(List<Message> messages) =>
      state = state.copyWith(messages: _merged(state.messages, messages));

  /// By id, in server order. A tip, once received, stays.
  static List<Message> _merged(List<Message> before, List<Message> incoming) {
    final byId = {for (final message in before) message.id: message};
    for (final message in incoming) {
      final old = byId[message.id];
      byId[message.id] = old?.tip != null && message.tip == null
          ? old!
          : message;
    }
    return byId.values.toList()..sort(Message.compare);
  }

  /// Clears the unread badge when something from the other person is on screen.
  void _markRead({bool force = false}) {
    final id = state.conversation?.id;
    if (id == null || !_visible) return;
    final newest = state.messages.lastWhere(
      (message) => message.senderId != _me,
      orElse: () => _none,
    );
    final newestId = identical(newest, _none) ? null : newest.id;
    if (!force && (newestId == null || newestId == _readUpTo)) return;
    _readUpTo = newestId;
    final chat = ref.read(chatRepositoryProvider);
    unawaited(() async {
      try {
        await chat.markRead(id);
      } on AppError catch (error) {
        logError('mark read', error.code);
        return;
      }
      if (!ref.mounted) return;
      _ownRevision = ref.read(datesRevisionProvider) + 1;
      ref.read(datesRevisionProvider.notifier).bump();
      await ref.read(badgesProvider.notifier).refresh();
    }());
  }

  static final _none = Message.fromJson(const {
    'id': '',
    'conversation_id': '',
    'sender_id': '',
    'body': '',
    'created_at': '1970-01-01T00:00:00Z',
  });
}
