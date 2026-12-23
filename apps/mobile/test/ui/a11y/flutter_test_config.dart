import 'dart:async';

/// Deliberately does not load the bundled fonts, unlike the folder above. The
/// contrast guideline reads pixels, and needs the solid glyphs of the test
/// font: with real thin letters it samples their soft edges instead of the ink.
Future<void> testExecutable(FutureOr<void> Function() testMain) async {
  await testMain();
}
