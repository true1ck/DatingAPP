/// Real members on a local Supabase stack, for the repository contract tests.
///
///   flutter test test_contract --dart-define-from-file=config/contract.json
///
/// with `SUPABASE_URL`, `SUPABASE_PUBLISHABLE_KEY` and `SUPABASE_SECRET_KEY`
/// (`supabase status -o env`). The secret key only makes and removes the test
/// members. Never point this at a shared project.
library;

import 'dart:math';

import 'package:mila/core/cache.dart';
import 'package:mila/core/errors.dart';
import 'package:mila/core/rpc.dart';
import 'package:sembast/sembast_memory.dart';
import 'package:supabase/supabase.dart';

const _url = String.fromEnvironment('SUPABASE_URL');
const _publishableKey = String.fromEnvironment('SUPABASE_PUBLISHABLE_KEY');
const _secretKey = String.fromEnvironment('SUPABASE_SECRET_KEY');

/// Why the tests are not running, or null when they can.
const String? noStack = _url == '' || _publishableKey == '' || _secretKey == ''
    ? 'no local stack: pass SUPABASE_URL and keys with --dart-define-from-file'
    : null;

SupabaseClient _client(String key) => SupabaseClient(
  _url,
  key,
  authOptions: const AuthClientOptions(
    autoRefreshToken: false,
    authFlowType: AuthFlowType.implicit,
  ),
);

/// Does, with the secret key, what no member can do for a test.
Future<T> asAdmin<T>(Future<T> Function(SupabaseClient admin) work) async {
  final admin = _client(_secretKey);
  try {
    return await work(admin);
  } finally {
    await admin.dispose();
  }
}

/// A cache that keeps nothing between members.
OfflineCache scratchCache() =>
    OfflineCache(() => newDatabaseFactoryMemory().openDatabase('contract'));

/// One connection to the stack, signed in or not.
final class Caller {
  new _(this.client) : rpc = Rpc(client, ErrorBus());

  /// Nobody signed in.
  new anonymous() : this._(_client(_publishableKey));

  final SupabaseClient client;
  final Rpc rpc;

  Future<void> close() => client.dispose();
}

/// A new member with a confirmed phone, signed in. Remove it afterwards.
final class Member {
  new _(this.id, this.caller, this.phone, this._password);

  static Future<Member> create() async {
    final random = Random.secure();
    String digits(int count) =>
        List.generate(count, (_) => random.nextInt(10)).join();
    // `+91 00` numbers are test accounts: India never issues them, and the
    // server keeps them apart from real members.
    final phone = '9100${digits(8)}';
    final password = 'Pw-${digits(24)}';
    final admin = _client(_secretKey);
    try {
      final created = await admin.auth.admin.createUser(
        AdminUserAttributes(
          phone: phone,
          password: password,
          phoneConfirm: true,
        ),
      );
      final caller = Caller.anonymous();
      await caller.client.auth.signInWithPassword(
        phone: phone,
        password: password,
      );
      return Member._(created.user!.id, caller, phone, password);
    } finally {
      await admin.dispose();
    }
  }

  final String id;
  final Caller caller;

  /// Without the `+`.
  final String phone;
  final String _password;

  Rpc get rpc => caller.rpc;

  /// A new session, after the server has ended the old one.
  Future<void> signInAgain() =>
      caller.client.auth.signInWithPassword(phone: phone, password: _password);

  Future<void> remove() async {
    await caller.close();
    final admin = _client(_secretKey);
    try {
      await admin.auth.admin.deleteUser(id);
    } finally {
      await admin.dispose();
    }
  }
}
