/// Phone sign-in with a test number from `supabase/config.toml`, which gets no
/// SMS and takes a fixed code.
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:mila/core/errors.dart';
import 'package:mila/features/auth/data/supabase_auth_repository.dart';

import 'onboarding_support.dart';
import 'support/stack.dart';

const _phone = '+919999900002';

void main() {
  group('sign-in', skip: noStack, () {
    late Caller caller;
    setUp(() => caller = Caller.anonymous());
    tearDown(() async {
      await caller.close();
    });

    test('a code is asked for, refused if wrong, and signs in', () async {
      final auth = SupabaseAuthRepository(caller.rpc);
      try {
        await auth.requestCode(_phone);
      } on RuleError catch (error) {
        // Run again within half a minute: the earlier code still stands.
        expect(error.code, 'rate_limited');
      }
      await expectLater(
        auth.verifyCode(phoneE164: _phone, code: '000000'),
        rule('otp_expired'),
      );
      expect(auth.currentUserId, isNull);
      await auth.verifyCode(phoneE164: _phone, code: '123456');
      expect(auth.currentUserId, isNotNull);
      await auth.signOut();
      expect(auth.currentUserId, isNull);
    });
  });
}
