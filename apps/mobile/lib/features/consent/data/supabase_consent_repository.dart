import 'package:mila/core/rpc.dart';
import 'package:mila/data/contracts/consent_repository.dart';

/// The server has no `get_consents` or `set_consent`, so the member's own
/// records are read from the table and a change is sent with `accept_consents`.
/// Asking for a function that isn't there would put the whole app out of use.
final class SupabaseConsentRepository implements ConsentRepository {
  new(this._rpc);

  final Rpc _rpc;

  @override
  Future<void> accept({
    required String noticeVersion,
    required Set<ConsentPurpose> purposes,
  }) => _rpc.command('accept_consents', {
    'notice_version': noticeVersion,
    'purposes': [for (final purpose in purposes) purpose.wire],
  });

  /// Each purpose as it stands now: the newest record of it.
  @override
  Future<List<ConsentRecord>> consents() => _rpc.run('consents', () async {
    final rows = await _rpc.client
        .from('consents')
        .select('purpose,granted,notice_version,at:created_at')
        .eq('user_id', _rpc.userId)
        .order('created_at', ascending: true)
        .order('id', ascending: true);
    final newest = {for (final row in rows) row['purpose']: row};
    return [for (final row in newest.values) ConsentRecord.fromJson(row)];
  });

  /// `accept_consents` takes every choice at once, so the others are sent as
  /// they are. Without the core service among them the server refuses.
  @override
  Future<void> setConsent(
    ConsentPurpose purpose, {
    required bool granted,
  }) async {
    final now = await consents();
    final core = now
        .where((record) => record.purpose == ConsentPurpose.coreService)
        .firstOrNull;
    await accept(
      noticeVersion: core?.noticeVersion ?? '',
      purposes: {
        for (final record in now)
          if (record.granted && record.purpose != purpose) ?record.purpose,
        if (granted) purpose,
      },
    );
  }
}
