import 'dart:async';

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/painting.dart';
import 'package:flutter_cache_manager/flutter_cache_manager.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart';
import 'package:mila/core/clock.dart';
import 'package:mila/core/errors.dart';
import 'package:mila/core/logger.dart';
import 'package:mila/core/supabase.dart';

/// Signs storage paths with the member's own token, so the server decides again
/// who may see each picture. Throws only `AppError`.
abstract interface class PhotoSigner {
  /// Links by path. A path the member may not read is left out.
  Future<Map<String, String>> sign(
    List<String> paths, {
    required int expiresIn,
  });

  Future<String> signThumbnail(
    String path, {
    required int width,
    required int expiresIn,
  });
}

/// Signed links for pictures, kept until five minutes before they expire. The
/// image cache is keyed by path: the path changes when the picture changes.
final class PhotoUrls {
  new(this._signer, this._now, {this.cache});

  static const _lifetime = Duration(hours: 1);
  static const _margin = Duration(minutes: 5);
  static const thumbnailWidth = 160;

  final PhotoSigner _signer;
  final Clock _now;

  /// The downloaded files, when there is a place to keep them.
  final BaseCacheManager? cache;

  final _large = <String, ({String url, DateTime until})>{};
  final _thumbs = <String, ({String url, DateTime until})>{};
  final _queued = <String, Completer<String?>>{};

  /// The link for a full picture, or null if it may not be seen. Requests made
  /// in the same turn are signed in one call.
  Future<String?> large(String path) {
    final known = _fresh(_large, path);
    if (known != null) return Future.syncValue(known);
    final waiting = _queued[path];
    if (waiting != null) return waiting.future;
    if (_queued.isEmpty) scheduleMicrotask(_flush);
    return (_queued[path] = Completer<String?>()).future;
  }

  /// The link for a small picture; falls back to the full one if the resizing
  /// service is down.
  Future<String?> thumbnail(String path) async {
    final known = _fresh(_thumbs, path);
    if (known != null) return known;
    try {
      final url = await _signer.signThumbnail(
        path,
        width: thumbnailWidth,
        expiresIn: _lifetime.inSeconds,
      );
      _thumbs[path] = (url: url, until: _expiry());
      return url;
    } on Exception {
      return await large(path);
    }
  }

  /// An image ready to draw, or null if the picture may not be seen. With no
  /// connection, a picture that was downloaded before is shown from the file.
  Future<ImageProvider?> image(String path, {bool small = false}) async {
    final key = small ? '$path@small' : path;
    final String? url;
    try {
      url = await (small ? thumbnail(path) : large(path));
    } on NetworkError {
      final saved = await _saved(key) ?? (small ? await _saved(path) : null);
      if (saved == null) rethrow;
      return saved;
    }
    if (url == null) return null;
    return CachedNetworkImageProvider(url, cacheKey: key);
  }

  Future<ImageProvider?> _saved(String key) async {
    try {
      final entry = await cache?.getFileFromCache(key);
      if (entry == null) return null;
      return MemoryImage(await entry.file.readAsBytes());
    } on Exception catch (error) {
      logError('saved picture', error);
      return null;
    }
  }

  /// Drops everything about one person, after a block.
  Future<void> forget(String userId) async {
    final prefix = '$userId/';
    final paths = {
      ..._large.keys,
      ..._thumbs.keys,
    }.where((path) => path.startsWith(prefix)).toList();
    for (final path in paths) {
      _large.remove(path);
      _thumbs.remove(path);
      await cache?.removeFile(path);
      await cache?.removeFile('$path@small');
    }
  }

  /// On sign-out and account closure.
  Future<void> clear() async {
    _large.clear();
    _thumbs.clear();
    await cache?.emptyCache();
  }

  DateTime _expiry() => _now().add(_lifetime - _margin);

  String? _fresh(
    Map<String, ({String url, DateTime until})> links,
    String path,
  ) {
    final link = links[path];
    return link != null && link.until.isAfter(_now()) ? link.url : null;
  }

  Future<void> _flush() async {
    final batch = Map.of(_queued);
    _queued.clear();
    try {
      final urls = await _signer.sign(
        batch.keys.toList(),
        expiresIn: _lifetime.inSeconds,
      );
      final until = _expiry();
      for (final entry in batch.entries) {
        final url = urls[entry.key];
        if (url != null) _large[entry.key] = (url: url, until: until);
        entry.value.complete(url);
      }
    } on Object catch (error, stack) {
      for (final completer in batch.values) {
        completer.completeError(error, stack);
      }
    }
  }
}

final imageCacheProvider = Provider<BaseCacheManager?>(
  (ref) => CachedNetworkImageProvider.defaultCacheManager,
);

final photoUrlsProvider = Provider<PhotoUrls>(
  (ref) => PhotoUrls(
    ref.watch(photoSignerProvider),
    ref.watch(clockProvider),
    cache: ref.watch(imageCacheProvider),
  ),
);

/// `ref.watch(photoProvider((path: picture.path!, small: false)))`.
final FutureProviderFamily<ImageProvider?, ({String path, bool small})>
photoProvider = FutureProvider.autoDispose
    .family<ImageProvider?, ({String path, bool small})>(
      (ref, photo) =>
          ref.watch(photoUrlsProvider).image(photo.path, small: photo.small),
    );
