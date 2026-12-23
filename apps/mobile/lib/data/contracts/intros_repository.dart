import 'package:mila/domain/intro.dart';

export 'package:mila/domain/intro.dart';

abstract interface class IntrosRepository {
  /// Cached; readable offline.
  Future<WeekIntros> week();

  Future<void> markDropSeen(String runId);

  /// Cached; readable offline.
  Future<PublicProfile> profile(String userId);

  Future<IntroAnswer> sayYes(String introId, YesTarget target, String? note);

  Future<IntroAnswer> pass(String introId, PassReason reason);

  /// Fires when introductions may have changed, and on every reconnect. The
  /// only meaning is "read again".
  Stream<void> changes();
}
