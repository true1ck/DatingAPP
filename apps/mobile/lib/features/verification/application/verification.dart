import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:mila/core/errors.dart';
import 'package:mila/core/ids.dart';
import 'package:mila/core/session.dart';
import 'package:mila/data/providers.dart';

/// `get_verification`, read again on demand.
final FutureProvider<VerificationState> verificationProvider =
    FutureProvider.autoDispose<VerificationState>(
      (ref) => ref.watch(verificationRepositoryProvider).status(),
    );

/// The attempt made in this run. A selfie and DigiLocker are sent under its
/// `ref`; keeping it means a retake doesn't use up another of the day's tries.
final verificationAttemptProvider =
    NotifierProvider<VerificationAttempt, VerificationSession?>(
      VerificationAttempt.new,
    );

class VerificationAttempt extends Notifier<VerificationSession?> {
  String? _key;

  @override
  VerificationSession? build() {
    // Another member starts from nothing.
    ref.watch(sessionProvider.select((session) => session.userId));
    _key = null;
    return null;
  }

  /// The attempt in hand, or a new one. Throws `AppError`.
  Future<VerificationSession> ensure({IdDocument? document}) async {
    final current = state;
    if (current != null && (document == null || current.document == document)) {
      return current;
    }
    // The same key until the server answers, so a lost reply doesn't cost a
    // second try.
    final key = _key ??= newId();
    try {
      final session = await ref
          .read(verificationRepositoryProvider)
          .start(idempotencyKey: key, document: document);
      _key = null;
      return state = session;
    } on RuleError {
      _key = null;
      rethrow;
    }
  }

  void discard() {
    _key = null;
    state = null;
  }
}
