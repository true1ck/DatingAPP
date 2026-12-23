import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

/// Loads the bundled faces so goldens show real type.
Future<void> testExecutable(FutureOr<void> Function() testMain) async {
  TestWidgetsFlutterBinding.ensureInitialized();
  await _load('Geist', ['Geist-Variable.ttf']);
  await _load('Instrument Serif', [
    'InstrumentSerif-Regular.ttf',
    'InstrumentSerif-Italic.ttf',
  ]);
  await testMain();
}

Future<void> _load(String family, List<String> files) async {
  final loader = FontLoader(family);
  for (final file in files) {
    final bytes = File('assets/fonts/$file').readAsBytesSync();
    loader.addFont(Future.syncValue(ByteData.sublistView(bytes)));
  }
  await loader.load();
}
