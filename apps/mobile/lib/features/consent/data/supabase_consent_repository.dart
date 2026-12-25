import 'package:mila/core/rpc.dart';
import 'package:mila/data/contracts/consent_repository.dart';
import 'package:mila/domain/json.dart';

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

  @override
  Future<List<ConsentRecord>> consents() => _rpc.call(
    'get_consents',
    parse: (data) => asList(data, ConsentRecord.fromJson),
  );

  @override
  Future<List<String>> noticeChanges() =>
      _rpc.call('notice_changes', parse: asStrings);

  @override
  Future<void> setConsent(ConsentPurpose purpose, {required bool granted}) =>
      _rpc.command('set_consent', {
        'purpose': purpose.wire,
        'granted': granted,
      });
}
