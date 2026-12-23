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

  /// The row after an insert or update, as this member may see it.
  final Map<String, dynamic> record;
}

/// Subscribed, or subscribed again. Realtime never replays, so read again.
final class RowsConnected extends RowSignal {
  const new();
}

final class RowsDisconnected extends RowSignal {
  const new();
}

int _channels = 0;

/// Inserts and updates of [table], optionally only where [column] is [value].
/// Cancelling the subscription leaves the channel.
Stream<RowSignal> watchRows(
  SupabaseClient client,
  String table, {
  String? column,
  Object? value,
}) {
  RealtimeChannel? channel;
  late final StreamController<RowSignal> controller;
  void add(RowSignal signal) {
    if (!controller.isClosed) controller.add(signal);
  }

  controller = StreamController<RowSignal>(
    onListen: () {
      final filter = column == null || value == null
          ? null
          : PostgresChangeFilter(
              type: PostgresChangeFilterType.eq,
              column: column,
              value: value,
            );
      // Each subscription needs its own topic.
      final opened = client.channel('$table:${_channels++}');
      for (final event in const [
        PostgresChangeEvent.insert,
        PostgresChangeEvent.update,
      ]) {
        opened.onPostgresChanges(
          event: event,
          schema: 'public',
          table: table,
          filter: filter,
          callback: (change) => add(RowChanged(change.newRecord)),
        );
      }
      // The server joins the channel a moment before it starts sending changes,
      // and says so separately. Connected is told again then, so that whatever
      // happened in between is read.
      opened.onSystemEvents((payload) {
        if (payload is Map &&
            payload['extension'] == 'postgres_changes' &&
            payload['status'] == 'ok') {
          add(const RowsConnected());
        }
      });
      channel = opened
        ..subscribe((status, error) {
          add(
            status == RealtimeSubscribeStatus.subscribed
                ? const RowsConnected()
                : const RowsDisconnected(),
          );
        });
    },
    onCancel: () async {
      final open = channel;
      if (open != null) await client.removeChannel(open);
    },
  );
  return controller.stream;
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
