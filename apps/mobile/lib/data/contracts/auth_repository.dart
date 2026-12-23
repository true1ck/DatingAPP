/// Phone sign-in. Every method throws only `AppError`.
abstract interface class AuthRepository {
  /// The signed-in member's id, or null.
  String? get currentUserId;

  /// The member id after each sign-in or restored session, and null after
  /// sign-out, including one forced by a revoked refresh token.
  Stream<String?> userChanges();

  /// Sends a code to `+91XXXXXXXXXX`.
  Future<void> requestCode(String phoneE164);

  Future<void> verifyCode({required String phoneE164, required String code});

  /// Ends the session on this device. Call `unregisterDevice` first.
  Future<void> signOut();
}
