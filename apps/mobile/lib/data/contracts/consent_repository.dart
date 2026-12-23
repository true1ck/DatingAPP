import 'package:mila/domain/consent.dart';

export 'package:mila/domain/consent.dart';

abstract interface class ConsentRepository {
  Future<void> accept({
    required String noticeVersion,
    required Set<ConsentPurpose> purposes,
  });

  Future<List<ConsentRecord>> consents();

  /// For analytics, marketing and research. Core service is withdrawn by
  /// deleting the account.
  Future<void> setConsent(ConsentPurpose purpose, {required bool granted});
}
