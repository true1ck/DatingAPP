/// What the introduction and profile contract tests need from staff and from
/// the server's own side. Local stack only: it uses the secret key.
library;

import 'dart:math';

import 'package:mila/core/errors.dart';
import 'package:mila/core/rpc.dart';
import 'package:supabase/supabase.dart';

const _url = String.fromEnvironment('SUPABASE_URL');
const _publishableKey = String.fromEnvironment('SUPABASE_PUBLISHABLE_KEY');
const _secretKey = String.fromEnvironment('SUPABASE_SECRET_KEY');

/// The server's own connection, which row rules don't bind.
SupabaseClient serviceClient() => SupabaseClient(
  _url,
  _secretKey,
  authOptions: const AuthClientOptions(
    autoRefreshToken: false,
    authFlowType: AuthFlowType.implicit,
  ),
);

/// Fills in the profile the earlier steps of onboarding would have, and puts
/// the member in [state].
Future<void> prepare(
  SupabaseClient service,
  String id, {
  required String name,
  required String gender,
  String state = 'active',
}) async {
  await service
      .from('cities')
      .update({'is_open': true, 'weekly_matching_open': true})
      .eq('code', 'blr');
  final area = await service
      .from('areas')
      .select('id')
      .eq('city_code', 'blr')
      .order('name')
      .limit(1)
      .single();
  await service
      .from('profiles')
      .update({
        'first_name': name,
        'gender': gender,
        'interested_in': [if (gender == 'woman') 'man' else 'woman'],
        'birth_date': '1996-02-03',
        'city_code': 'blr',
        'area_id': area['id'],
        'intent': 'serious',
        'height_cm': 170,
        'languages': ['English', 'Kannada'],
        'onboarding_state': state,
      })
      .eq('id', id);
  final version = await service.rpc<dynamic>(
    'cfg',
    params: {'p_key': 'consent_notice_version'},
  );
  await service.from('consents').insert({
    'user_id': id,
    'purpose': 'core_service',
    'notice_version': version,
    'granted': true,
  });
}

/// A reviewer, signed in.
final class Reviewer {
  new _(this.id, this.client) : rpc = Rpc(client, ErrorBus());

  static Future<Reviewer> create(SupabaseClient service) async {
    final random = Random.secure();
    String part() =>
        List.generate(12, (_) => random.nextInt(16).toRadixString(16)).join();
    final email = 'reviewer-${part()}@contract.test';
    final password = 'Pw-${part()}${part()}';
    final created = await service.auth.admin.createUser(
      AdminUserAttributes(email: email, password: password, emailConfirm: true),
    );
    final id = created.user!.id;
    await service.from('staff_roles').insert({
      'user_id': id,
      'role': 'reviewer',
    });
    final client = SupabaseClient(
      _url,
      _publishableKey,
      authOptions: const AuthClientOptions(
        autoRefreshToken: false,
        authFlowType: AuthFlowType.implicit,
      ),
    );
    await client.auth.signInWithPassword(email: email, password: password);
    return Reviewer._(id, client);
  }

  final String id;
  final SupabaseClient client;
  final Rpc rpc;

  Future<void> remove(SupabaseClient service) async {
    await client.dispose();
    await service.auth.admin.deleteUser(id);
  }
}
