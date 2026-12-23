/// Two members with a mutual yes and a café with free times, made on the local
/// stack for the date and chat contract tests. Staff does the matching and the
/// café through the same functions the admin site uses.
library;

import 'dart:math';

import 'package:mila/core/errors.dart';
import 'package:mila/features/system/data/supabase_config_repository.dart';
import 'package:supabase/supabase.dart';

import 'support/stack.dart';

const _url = String.fromEnvironment('SUPABASE_URL');
const _secretKey = String.fromEnvironment('SUPABASE_SECRET_KEY');

String _digits(int count) {
  final random = Random.secure();
  return List.generate(count, (_) => random.nextInt(10)).join();
}

final class Pair {
  new _(this._admin);

  final SupabaseClient _admin;

  Member? _asha;
  Member? _ravi;
  Member get asha => _asha!;
  Member get ravi => _ravi!;
  late final String introId;
  late final String dateId;

  final _staff = <(String, Caller)>[];
  String? _venueId;

  static Future<Pair> create() async {
    final admin = SupabaseClient(
      _url,
      _secretKey,
      authOptions: const AuthClientOptions(
        autoRefreshToken: false,
        authFlowType: AuthFlowType.implicit,
      ),
    );
    final pair = Pair._(admin);
    try {
      await pair._make();
    } on Object {
      await pair.remove();
      rethrow;
    }
    return pair;
  }

  Future<Caller> _staffMember(String role) async {
    final email = '$role-${_digits(10)}@contract.test';
    final password = 'Pw-${_digits(24)}';
    final created = await _admin.auth.admin.createUser(
      AdminUserAttributes(email: email, password: password, emailConfirm: true),
    );
    await _admin.from('staff_roles').insert({
      'user_id': created.user!.id,
      'role': role,
    });
    final caller = Caller.anonymous();
    _staff.add((created.user!.id, caller));
    await caller.client.auth.signInWithPassword(
      email: email,
      password: password,
    );
    return caller;
  }

  /// A member past onboarding.
  Future<void> _activate(
    Member member,
    String name,
    String gender,
    String area,
  ) async {
    await _admin
        .from('profiles')
        .update({
          'first_name': name,
          'gender': gender,
          'interested_in': [if (gender == 'woman') 'man' else 'woman'],
          'birth_date': '1996-02-03',
          'city_code': 'blr',
          'area_id': area,
          'onboarding_state': 'active',
        })
        .eq('id', member.id);
    final settings = await SupabaseConfigRepository(member.rpc).publicConfig();
    await _admin.from('consents').insert({
      'user_id': member.id,
      'purpose': 'core_service',
      'notice_version': settings.consentNoticeVersion,
      'granted': true,
    });
  }

  Future<void> _make() async {
    final area =
        (await _admin
                .from('areas')
                .select('id')
                .eq('city_code', 'blr')
                .eq('name', 'Indiranagar')
                .single())['id']
            as String;

    final owner = await _staffMember('owner');
    final venue = await owner.rpc.call(
      'admin_venue_save',
      params: {
        'venue': {
          'name': 'Contract Cafe ${_digits(6)}',
          'address': '12 80 Feet Road',
          'city_code': 'blr',
          'area_id': area,
          'lat': 12.9719,
          'lng': 77.6412,
          'first_date_menu': 'Two coffees and a slice',
        },
      },
      parse: (data) => data! as Map<String, Object?>,
    );
    _venueId = venue['id']! as String;
    // Test members are only offered test cafés.
    await _admin.from('venues').update({'is_test': true}).eq('id', _venueId!);
    final tomorrow = DateTime.now().toUtc().add(
      const Duration(days: 1, hours: 5, minutes: 30),
    );
    await owner.rpc.call(
      'admin_venue_slots_bulk',
      params: {
        'venue_id': _venueId,
        'weekdays': [1, 2, 3, 4, 5, 6, 7],
        'times': ['11:00', '19:00'],
        'from_date': tomorrow.toIso8601String().substring(0, 10),
        'weeks': 1,
        'capacity': 4,
      },
      parse: (data) => data,
    );

    _asha = await Member.create();
    _ravi = await Member.create();
    await _activate(asha, 'Asha', 'woman', area);
    await _activate(ravi, 'Ravi', 'man', area);

    final reviewer = await _staffMember('reviewer');
    final intro = await reviewer.rpc.call(
      'admin_create_intro',
      params: {
        'a_id': asha.id,
        'b_id': ravi.id,
        'note_for_a': 'You both like long walks.',
        'note_for_b': 'You both cook on Sundays.',
      },
      parse: (data) => data! as Map<String, Object?>,
    );
    introId = intro['intro_id']! as String;
    await ravi.rpc.call(
      'respond_to_intro',
      params: {'intro_id': introId, 'kind': 'yes'},
      parse: (data) => data,
    );
    final mutual = await asha.rpc.call(
      'respond_to_intro',
      params: {'intro_id': introId, 'kind': 'yes'},
      parse: (data) => data! as Map<String, Object?>,
    );
    final date = mutual['date_id'] as String?;
    if (date == null) throw const RuleError('no_mutual_date');
    dateId = date;
  }

  Future<void> remove() async {
    try {
      // The introduction takes its date and chat with it.
      final ids = [?_asha?.id, ?_ravi?.id];
      await _admin.from('introductions').delete().inFilter('a_id', ids);
      await _admin.from('introductions').delete().inFilter('b_id', ids);
      if (_venueId case final id?) {
        await _admin.from('venues').delete().eq('id', id);
      }
      for (final member in [?_asha, ?_ravi]) {
        await member.remove();
      }
      for (final (id, caller) in _staff) {
        await caller.close();
        await _admin.auth.admin.deleteUser(id);
      }
    } finally {
      await _admin.dispose();
    }
  }
}
