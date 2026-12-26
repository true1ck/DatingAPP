/// Client setup. Repositories use the pure `supabase` package; only this file
/// knows about `supabase_flutter`.
library;

import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:mila/core/env.dart';
import 'package:mila/core/photo_urls.dart';
import 'package:mila/core/platform/interfaces.dart';
import 'package:mila/core/rpc.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

export 'package:supabase/supabase.dart' show SupabaseClient;

/// Available once [initSupabase] has run.
final supabaseProvider = Provider<SupabaseClient>(
  (ref) => Supabase.instance.client,
);

Future<void> initSupabase(Env env, SecureStore store) => Supabase.initialize(
  url: env.supabaseUrl,
  publishableKey: env.supabaseKey,
  // Sign-in is by phone code only; no link ever carries a session.
  authOptions: FlutterAuthClientOptions(
    localStorage: SecureSessionStorage(store),
    detectSessionInUri: false,
  ),
);

/// Keeps the session, and with it the refresh token, in secure storage.
final class SecureSessionStorage extends LocalStorage {
  new(this._store);

  static const _key = 'mila.session';
  final SecureStore _store;

  @override
  Future<void> initialize() async {}

  @override
  Future<bool> hasAccessToken() async => await _store.read(_key) != null;

  @override
  Future<String?> accessToken() => _store.read(_key);

  @override
  Future<void> removePersistedSession() => _store.delete(_key);

  @override
  Future<void> persistSession(String persistSessionString) =>
      _store.write(_key, persistSessionString);
}

/// What a live subscription reports.
sealed class RowSignal {
  const new();
}

final class RowChanged extends RowSignal {
  const new(this.record);

  /// What the server sent: a chat message's row, or nothing for a list that
  /// only says it changed.
  final Map<String, dynamic> record;
}

/// Subscribed, or subscribed again. Realtime never replays, so read again.
final class RowsConnected extends RowSignal {
  const new();
}

final class RowsDisconnected extends RowSignal {
  const new();
}

/// What the server tells this member as [event] happens: 'message',
/// 'introductions' or 'dates' (supabase/migrations/0320). One private channel
/// carries them all, shared by every screen that listens: a second channel on
/// the same topic would close the first. Cancelling the last subscription
/// leaves it.
Stream<RowSignal> watchMine(SupabaseClient client, String event) {
  late final StreamController<RowSignal> controller;
  _MemberFeed? feed;
  controller = StreamController<RowSignal>(
    onListen: () {
      final me = client.auth.currentUser?.id;
      // Signed out: there is no channel to join.
      if (me == null) return;
      var open = _feeds[client];
      if (open == null || open.member != me) {
        open = _feeds[client] = _MemberFeed(client, me);
      }
      (feed = open).add(controller, event);
    },
    onCancel: () => feed?.remove(controller),
  );
  return controller.stream;
}

final _feeds = Expando<_MemberFeed>();

final class _MemberFeed {
  new(this.client, this.member);

  static const events = ['message', 'introductions', 'dates'];

  final SupabaseClient client;
  final String member;
  final _listeners = <StreamController<RowSignal>, String>{};
  RealtimeChannel? _channel;
  bool _connected = false;

  void add(StreamController<RowSignal> listener, String event) {
    _listeners[listener] = event;
    if (_channel == null) {
      _open();
    } else if (_connected) {
      listener.add(const RowsConnected());
    }
  }

  Future<void> remove(StreamController<RowSignal> listener) async {
    _listeners.remove(listener);
    final channel = _channel;
    if (_listeners.isNotEmpty || channel == null) return;
    _channel = null;
    _connected = false;
    await client.removeChannel(channel);
  }

  void _open() {
    // Private: the server lets this member alone listen.
    final channel = client.channel(
      'member:$member',
      opts: const RealtimeChannelConfig(private: true),
    );
    for (final event in events) {
      channel.onBroadcast(
        event: event,
        callback: (frame) {
          final row = frame['payload'];
          _tell(
            RowChanged(row is Map ? Map<String, dynamic>.from(row) : const {}),
            event,
          );
        },
      );
    }
    _channel = channel
      ..subscribe((status, error) {
        // A channel that was left says so after the next one has opened.
        if (!identical(_channel, channel)) return;
        _connected = status == RealtimeSubscribeStatus.subscribed;
        _tell(_connected ? const RowsConnected() : const RowsDisconnected());
      });
  }

  void _tell(RowSignal signal, [String? event]) {
    for (final entry in _listeners.entries.toList()) {
      if (event != null && entry.value != event) continue;
      if (!entry.key.isClosed) entry.key.add(signal);
    }
  }
}

final photoSignerProvider = Provider<PhotoSigner>(
  (ref) => SupabasePhotoSigner(ref.watch(rpcProvider)),
);

final class SupabasePhotoSigner implements PhotoSigner {
  new(this._rpc);

  static const _bucket = 'photos';
  final Rpc _rpc;

  @override
  Future<Map<String, String>> sign(
    List<String> paths, {
    required int expiresIn,
  }) => _rpc.run('sign_photos', () async {
    final results = await _rpc.client.storage
        .from(_bucket)
        .createSignedUrlsResult(paths, expiresIn);
    return {
      for (final result in results)
        if (result is SignedUrlSuccess) result.path: result.signedUrl,
    };
  });

  @override
  Future<String> signThumbnail(
    String path, {
    required int width,
    required int expiresIn,
  }) => _rpc.run(
    'sign_thumbnail',
    () => _rpc.client.storage
        .from(_bucket)
        .createSignedUrl(
          path,
          expiresIn,
          transform: TransformOptions(width: width),
        ),
  );
}
