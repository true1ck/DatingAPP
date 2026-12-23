import 'package:mila/domain/safety.dart';

export 'package:mila/domain/safety.dart';

abstract interface class SafetyRepository {
  Future<CheckinResult> checkin(String dateId, CheckinAnswer answer);

  Future<ShareLink> createShareLink(String dateId);

  Future<void> revokeShareLink(String dateId);

  /// When the date's live share link stops working, or null if there is none.
  /// Cached; readable offline.
  Future<DateTime?> sharedUntil(String dateId);

  Future<FeedbackResult> submitFeedback(String dateId, DateFeedback feedback);

  /// Blocking and reporting also drop the person from the local cache.
  Future<ReportReceipt> report({
    required String reportedId,
    required ContextType contextType,
    required String contextId,
    required ReportCategory category,
    String? details,
    bool alsoBlock = true,
  });

  Future<void> block(String userId);

  Future<List<BlockedMember>> blocks();

  Future<void> unblock(String userId);

  Future<List<MyReport>> myReports();
}
