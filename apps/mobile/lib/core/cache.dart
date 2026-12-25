/// What the app keeps for reading offline. Records belong to one member and are
/// wiped on sign-out, on a change of user and when the account closes. On
/// phones the file is encrypted with a key held in secure storage.
library;

import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:mila/core/errors.dart';
import 'package:mila/core/logger.dart';
import 'package:mila/core/platform/platform.dart';
import 'package:pointycastle/export.dart';
import 'package:sembast/sembast.dart';

const _databaseName = 'mila_cache.db';
const _keyName = 'mila.cache_key';

final offlineCacheProvider = Provider<OfflineCache>((ref) {
  final secure = ref.watch(secureStoreProvider);
  return OfflineCache(() => openEncryptedCache(secure));
});

/// Opens the cache; a file that can no longer be read is thrown away.
Future<Database> openEncryptedCache(SecureStore secure) async {
  SembastCodec? codec;
  if (cachesMessages) {
    var encoded = await secure.read(_keyName);
    if (encoded == null) {
      encoded = base64Encode(randomBytes(32));
      await secure.write(_keyName, encoded);
    }
    codec = encryptionCodec(base64Decode(encoded));
  }
  try {
    return await openCacheDatabase(_databaseName, codec: codec);
  } on Exception catch (error) {
    logError('cache unreadable, starting again', error);
    await deleteCacheDatabase(_databaseName);
    return await openCacheDatabase(_databaseName, codec: codec);
  }
}

final class OfflineCache {
  new(this._open);

  static final StoreRef<String, Map<String, Object?>> _records =
      stringMapStoreFactory.store('member');
  static final StoreRef<String, Map<String, Object?>> _shared =
      stringMapStoreFactory.store('shared');
  static final _meta = StoreRef<String, String>('meta');

  final Future<Database> Function() _open;
  Future<Database>? _database;
  String? _userId;

  Future<Database> get _db => _database ??= _open();

  /// Call on sign-in. Another member's records are removed first.
  Future<void> bindUser(String userId) async {
    final db = await _db;
    if (await _meta.record('owner').get(db) != userId) {
      await _records.delete(db);
      await _meta.record('owner').put(db, userId);
    }
    _userId = userId;
  }

  /// Keeps JSON for the signed-in member; does nothing when signed out.
  Future<void> put(String key, Object? value) async {
    final userId = _userId;
    if (userId == null) return;
    await _records.record(key).put(await _db, {'u': userId, 'v': value});
  }

  Future<Object?> get(String key) async {
    final userId = _userId;
    if (userId == null) return null;
    final record = await _records.record(key).get(await _db);
    return record?['u'] == userId ? record!['v'] : null;
  }

  Future<void> remove(String key) async {
    await _records.record(key).delete(await _db);
  }

  /// Fetches and remembers; with no connection, answers from memory, after
  /// calling [onSaved].
  Future<T> readThrough<T>({
    required String key,
    required Future<Object?> Function() fetch,
    required T Function(Object? data) parse,
    void Function()? onSaved,
  }) async {
    try {
      final data = await fetch();
      final value = parse(data);
      await put(key, data);
      return value;
    } on NetworkError {
      final saved = await get(key);
      if (saved == null) rethrow;
      onSaved?.call();
      return parse(saved);
    }
  }

  /// Sign-out and account closure.
  Future<void> wipe() async {
    _userId = null;
    final db = await _db;
    await _records.delete(db);
    await _meta.record('owner').delete(db);
  }

  /// For what is the same for everyone, such as the public settings.
  Future<void> putShared(String key, Object? value) async {
    await _shared.record(key).put(await _db, {'v': value});
  }

  Future<Object?> getShared(String key) async =>
      (await _shared.record(key).get(await _db))?['v'];
}

Uint8List randomBytes(int length) {
  final random = Random.secure();
  return Uint8List.fromList([
    for (var i = 0; i < length; i++) random.nextInt(256),
  ]);
}

/// AES-256-GCM with a fresh nonce for every record.
SembastCodec encryptionCodec(Uint8List key) =>
    SembastCodec(signature: 'mila-aes-gcm-1', codec: _AesGcmCodec(key));

final class _AesGcmCodec extends Codec<Object?, String> {
  new(this._key);

  final Uint8List _key;

  @override
  Converter<Object?, String> get encoder => _Encrypt(_key);

  @override
  Converter<String, Object?> get decoder => _Decrypt(_key);
}

const _nonceLength = 12;

GCMBlockCipher _cipher(
  Uint8List key,
  Uint8List nonce, {
  required bool encrypt,
}) => GCMBlockCipher(AESEngine())
  ..init(encrypt, AEADParameters(KeyParameter(key), 128, nonce, Uint8List(0)));

final class _Encrypt extends Converter<Object?, String> {
  const new(this._key);

  final Uint8List _key;

  @override
  String convert(Object? input) {
    final nonce = randomBytes(_nonceLength);
    final sealed = _cipher(
      _key,
      nonce,
      encrypt: true,
    ).process(utf8.encode(jsonEncode(input)));
    return base64Encode([...nonce, ...sealed]);
  }
}

final class _Decrypt extends Converter<String, Object?> {
  const new(this._key);

  final Uint8List _key;

  @override
  Object? convert(String input) {
    final bytes = base64Decode(input);
    final nonce = Uint8List.sublistView(bytes, 0, _nonceLength);
    final body = Uint8List.sublistView(bytes, _nonceLength);
    try {
      final plain = _cipher(_key, nonce, encrypt: false).process(body);
      return jsonDecode(utf8.decode(plain));
    } on InvalidCipherTextException {
      // The wrong key or a damaged record.
      throw const FormatException('cache record unreadable');
    }
  }
}
