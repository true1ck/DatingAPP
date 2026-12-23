import 'package:mila/core/rpc.dart';
import 'package:mila/data/contracts/auth_repository.dart';
import 'package:supabase/supabase.dart';

final class SupabaseAuthRepository implements AuthRepository {
  new(this._rpc);

  final Rpc _rpc;

  GoTrueClient get _auth => _rpc.client.auth;

  @override
  String? get currentUserId => _auth.currentUser?.id;

  @override
  Stream<String?> userChanges() => _auth.onAuthStateChange
      // A failed refresh is reported here as an error; the session stays.
      .handleError((Object _) {})
      .map((state) => state.session?.user.id);

  @override
  Future<void> requestCode(String phoneE164) =>
      _rpc.run('request_code', () => _auth.signInWithOtp(phone: phoneE164));

  @override
  Future<void> verifyCode({required String phoneE164, required String code}) =>
      _rpc.run(
        'verify_code',
        () => _auth.verifyOTP(phone: phoneE164, token: code, type: OtpType.sms),
      );

  @override
  Future<void> signOut() => _rpc.run('sign_out', _auth.signOut);
}
