import 'package:mila/domain/account.dart';
import 'package:mila/domain/join.dart';
import 'package:mila/domain/onboarding.dart';
import 'package:mila/domain/profile.dart';

export 'package:mila/domain/account.dart';
export 'package:mila/domain/join.dart' show InviteRecord, NewInvite;
export 'package:mila/domain/onboarding.dart' show OnboardingState;
export 'package:mila/domain/profile.dart' show PrivateDetails;

abstract interface class AccountRepository {
  Future<OnboardingState> setPause({required bool paused});

  Future<NewInvite> createInvite();

  /// The member's own invites, newest first.
  Future<List<InviteRecord>> invites();

  Future<List<NotificationItem>> notifications({
    DateTime? before,
    int pageSize = 30,
  });

  /// Null marks all. Returns how many are still unread.
  Future<int> markNotificationsRead([List<String>? ids]);

  Future<NotificationSettings> notificationSettings();

  Future<void> saveNotificationSettings(NotificationSettings settings);

  Future<PrivateDetails> privateDetails();

  /// Written as it is. Only a closed account may, to say where its appeal is
  /// answered; anyone else confirms an address with [startEmail].
  Future<void> updateEmail(String? email);

  Future<MemberEmail> myEmail();

  /// Sends a code to [address]. True when it is the member's already.
  Future<bool> startEmail(String address);

  /// Throws `code_invalid`, `code_expired` or `too_many_tries`.
  Future<void> confirmEmail(String code);

  Future<void> removeEmail();

  Future<void> setPrivatePhotos({required bool private});

  Future<ExportStatus> requestExport();

  /// The latest export request, or null.
  Future<ExportStatus?> exportStatus();

  /// A link valid for ten minutes.
  Future<String> exportDownloadUrl(String requestId);

  /// Returns the date the account is erased for good. `active_date_soon` asks
  /// the member once more, then pass [evenWithDate].
  Future<String> deleteAccount({bool evenWithDate = false});

  /// Works for closed accounts too. Returns the reference.
  Future<String> contactSupport(SupportTopic topic, String message);

  /// The member's own messages and the answers, the one that moved last first.
  Future<List<SupportThread>> supportThreads();

  /// Adds to a thread, opening it again if it was closed.
  Future<SupportThread> replySupport(String reference, String body);
}
