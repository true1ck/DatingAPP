import 'dart:typed_data';

// The cache manager's files are of this package's type.
// ignore: depend_on_referenced_packages
import 'package:file/memory.dart';
import 'package:flutter/painting.dart';
import 'package:flutter_cache_manager/flutter_cache_manager.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mila/core/errors.dart';
import 'package:mila/core/photo_urls.dart';

class _Offline implements PhotoSigner {
  @override
  Future<Map<String, String>> sign(
    List<String> paths, {
    required int expiresIn,
  }) async => throw const NetworkError();

  @override
  dynamic noSuchMethod(Invocation invocation) => throw const NetworkError();
}

class _Saved implements BaseCacheManager {
  new(this.entries);

  final Map<String, List<int>> entries;

  @override
  Future<FileInfo?> getFileFromCache(
    String key, {
    bool ignoreMemCache = false,
  }) async {
    final bytes = entries[key];
    if (bytes == null) return null;
    final file = MemoryFileSystem().file('saved')..writeAsBytesSync(bytes);
    return FileInfo(file, FileSource.Cache, DateTime.utc(2027), 'url');
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => throw UnimplementedError();
}

void main() {
  PhotoUrls urls(Map<String, List<int>> saved) => PhotoUrls(
    _Offline(),
    () => DateTime.utc(2026, 12, 25),
    cache: _Saved(saved),
  );

  test(
    'with no connection, a photo seen before is read from the phone',
    () async {
      final image = await urls({
        'a/1.jpg': [1, 2, 3],
      }).image('a/1.jpg');
      expect(image, isA<MemoryImage>());
      expect((image! as MemoryImage).bytes, Uint8List.fromList([1, 2, 3]));
    },
  );

  test('a small picture falls back to the large one', () async {
    final image = await urls({
      'a/1.jpg': [4],
    }).image('a/1.jpg', small: true);
    expect(image, isA<MemoryImage>());
  });

  test('a photo never seen is an error, not an empty picture', () async {
    await expectLater(urls({}).image('a/1.jpg'), throwsA(isA<NetworkError>()));
  });
}
