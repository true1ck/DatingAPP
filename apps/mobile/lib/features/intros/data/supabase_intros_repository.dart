import 'package:mila/core/cache.dart';
import 'package:mila/core/rpc.dart';
import 'package:mila/core/supabase.dart';
import 'package:mila/data/contracts/intros_repository.dart';
import 'package:mila/domain/json.dart';

final class SupabaseIntrosRepository implements IntrosRepository {
  new(this._rpc, this._cache);

  final Rpc _rpc;
  final OfflineCache _cache;

  @override
  Future<WeekIntros> week() {
    var saved = false;
    return _cache.readThrough(
      key: 'week',
      fetch: () => _rpc.call('get_week_intros', parse: (data) => data),
      parse: (data) => WeekIntros.fromJson(asJson(data), saved: saved),
      onSaved: () => saved = true,
    );
  }

  @override
  Future<void> markDropSeen(String runId) =>
      _rpc.command('mark_drop_seen', {'run_id': runId});

  @override
  Future<PublicProfile> profile(String userId) => _cache.readThrough(
    key: 'profile:$userId',
    fetch: () => _rpc.call(
      'get_profile',
      params: {'user_id': userId},
      parse: (data) => data,
    ),
    parse: (data) => PublicProfile.fromJson(asJson(data)),
  );

  @override
  Future<IntroAnswer> sayYes(String introId, YesTarget target, String? note) =>
      _respond({
        'intro_id': introId,
        'kind': ResponseKind.yes.wire,
        'target_type': target.type.wire,
        'target_id': target.id,
        'note': note,
      });

  @override
  Future<IntroAnswer> pass(String introId, PassReason reason) => _respond({
    'intro_id': introId,
    'kind': ResponseKind.pass.wire,
    'pass_reason': reason.wire,
  });

  Future<IntroAnswer> _respond(Map<String, Object?> params) => _rpc.call(
    'respond_to_intro',
    params: params,
    parse: (data) => IntroAnswer.fromJson(asJson(data)),
  );

  @override
  Stream<void> changes() => watchRows(
    _rpc.client,
    'introductions',
  ).where((signal) => signal is! RowsDisconnected);
}
