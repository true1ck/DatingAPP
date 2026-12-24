/// What is kept over a restart of the app or a reload of the browser tab: a
/// phone may drop either while its owner reads the text message or the terms.
library;

import 'dart:async';
import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:mila/core/logger.dart';
import 'package:mila/core/platform/platform.dart';
import 'package:mila/domain/json.dart';

/// What was chosen and typed before signing in.
const pendingSignupKey = 'pending_signup';

/// The number a code was last sent to.
const sentCodeKey = 'sent_code';

/// What was in the store when the app started, read before the first screen.
final keptProvider = Provider<Map<String, String>>((ref) => const {});

Future<Map<String, String>> readKept(SecureStore store) async {
  final kept = <String, String>{};
  for (final key in const [pendingSignupKey, sentCodeKey]) {
    try {
      final value = await store.read(key);
      if (value != null) kept[key] = value;
    } on Exception catch (error) {
      // The member types it again.
      logError('reading what was kept', error);
    }
  }
  return kept;
}

/// The entry under [key], unless it was saved more than [keep] before [now] or
/// cannot be read. It carries the time in `at`.
Json? keptEntry(
  Map<String, String> kept,
  String key, {
  required DateTime now,
  required Duration keep,
}) {
  final value = kept[key];
  if (value == null) return null;
  try {
    final json = asJson(jsonDecode(value));
    return now.difference(asTime(json['at'])) > keep ? null : json;
  } on Object catch (error) {
    logError('reading what was kept', error);
    return null;
  }
}

/// Saves [value] under [key] as of [now], or removes it for null.
void keep(SecureStore store, String key, Json? value, {required DateTime now}) {
  final done = value == null
      ? store.delete(key)
      : store.write(
          key,
          jsonEncode({...value, 'at': now.toUtc().toIso8601String()}),
        );
  unawaited(done.catchError((Object error) => logError('keeping $key', error)));
}
