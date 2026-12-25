import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:mila/core/cache.dart';
import 'package:mila/core/errors.dart';
import 'package:sembast/sembast_io.dart';

import '../support/app.dart';

void main() {
  test('records belong to the signed-in member', () async {
    final cache = memoryCache();
    await cache.put('week', 1);
    expect(await cache.get('week'), isNull);

    await cache.bindUser('a');
    await cache.put('week', 1);
    await cache.putShared('config', 2);
    expect(await cache.get('week'), 1);
    await cache.bindUser('b');
    expect(await cache.get('week'), isNull);
    expect(await cache.getShared('config'), 2);

    await cache.put('week', 3);
    await cache.wipe();
    await cache.bindUser('b');
    expect(await cache.get('week'), isNull);
    expect(await cache.getShared('config'), 2);
  });

  test('with no connection the last answer is used', () async {
    final cache = memoryCache();
    await cache.bindUser('a');
    var saved = 0;
    Future<String> read(Future<Object?> Function() fetch) => cache.readThrough(
      key: 'k',
      fetch: fetch,
      parse: (data) => data! as String,
      onSaved: () => saved++,
    );

    await expectLater(
      read(() async => throw const NetworkError()),
      throwsA(isA<NetworkError>()),
    );
    expect(await read(() async => 'fresh'), 'fresh');
    expect(saved, 0);
    expect(await read(() async => throw const NetworkError()), 'fresh');
    // And it is said that this was kept from before.
    expect(saved, 1);
    // Anything but a lost connection is not papered over.
    await expectLater(
      read(() async => throw const RuleError('not_found')),
      throwsA(isA<RuleError>()),
    );
  });

  test('the file holds nothing readable without the key', () async {
    final directory = await Directory.systemTemp.createTemp('mila-cache');
    addTearDown(() => directory.delete(recursive: true));
    final path = '${directory.path}/cache.db';
    final key = randomBytes(32);
    final store = stringMapStoreFactory.store('member');

    var db = await databaseFactoryIo.openDatabase(
      path,
      codec: encryptionCodec(key),
    );
    await store.record('k').put(db, {'v': 'see you at seven'});
    await db.close();
    expect(File(path).readAsStringSync(), isNot(contains('see you')));

    db = await databaseFactoryIo.openDatabase(
      path,
      codec: encryptionCodec(key),
    );
    expect(await store.record('k').get(db), {'v': 'see you at seven'});
    await db.close();

    await expectLater(
      databaseFactoryIo.openDatabase(
        path,
        codec: encryptionCodec(randomBytes(32)),
      ),
      throwsA(isA<Exception>()),
    );
  });
}
