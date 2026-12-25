import 'dart:typed_data';

import 'package:mila/domain/verification.dart';

export 'package:mila/domain/verification.dart';

abstract interface class VerificationRepository {
  /// Keep [idempotencyKey] when retrying the same user action. [document] is
  /// what DigiLocker is asked for.
  Future<VerificationSession> start({
    required String idempotencyKey,
    IdDocument? document,
  });

  /// Moves a DigiLocker check to the staff video call.
  Future<void> withoutDigilocker();

  /// A JPEG of at most 5 MB, taken now with the front camera.
  Future<VerificationStep> submitSelfie({
    required String ref,
    required Uint8List jpeg,
    required String idempotencyKey,
  });

  Future<VerificationState> status();
}
