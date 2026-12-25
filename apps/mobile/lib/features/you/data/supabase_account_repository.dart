import 'package:mila/core/cache.dart';
import 'package:mila/core/rpc.dart';
import 'package:mila/data/contracts/account_repository.dart';
import 'package:mila/domain/json.dart';

final class SupabaseAccountRepository implements AccountRepository {
  new(this._rpc, this._cache);

  final Rpc _rpc;
  final OfflineCache _cache;

  @override
  Future<OnboardingState> setPause({required bool paused}) async {
    final state = await _rpc.call(
      'set_pause',
      params: {'paused': paused},
      parse: (data) => wire(
        OnboardingState.values,
        asJson(data)['state'],
        OnboardingState.unknown,
      ),
    );
    await _cache.remove('me');
    return state;
  }

  @override
  Future<NewInvite> createInvite() => _rpc.call(
    'create_invite',
    parse: (data) => NewInvite.fromJson(asJson(data)),
  );

  @override
  Future<List<InviteRecord>> invites() => _rpc.run(
    'own_invites',
    () async => asList(
      await _rpc.client
          .from('invites')
          .select('code,inviter_id,redeemed_at,expires_at,created_at')
          .eq('inviter_id', _rpc.userId)
          .order('created_at'),
      InviteRecord.fromJson,
    ),
  );

  @override
  Future<List<NotificationItem>> notifications({
    DateTime? before,
    int pageSize = 30,
  }) => _rpc.call(
    'get_notifications',
    params: {
      'before': before?.toUtc().toIso8601String(),
      'page_size': pageSize,
    },
    parse: (data) => asList(data, NotificationItem.fromJson),
  );

  @override
  Future<int> markNotificationsRead([List<String>? ids]) => _rpc.call(
    'mark_notifications_read',
    params: {'ids': ids},
    parse: (data) => asInt(asJson(data)['unread']),
  );

  @override
  Future<NotificationSettings> notificationSettings() =>
      _rpc.run('notification_settings', () async {
        final row = await _rpc.client
            .from('notification_settings')
            .select('reminders,events')
            .eq('user_id', _rpc.userId)
            .maybeSingle();
        return row == null
            ? const NotificationSettings()
            : NotificationSettings.fromJson(row);
      });

  @override
  Future<void> saveNotificationSettings(NotificationSettings settings) =>
      _rpc.run(
        'save_notification_settings',
        () => _rpc.client
            .from('notification_settings')
            .update({
              'reminders': settings.reminders,
              'events': settings.events,
            })
            .eq('user_id', _rpc.userId),
      );

  @override
  Future<PrivateDetails> privateDetails() => _rpc.run(
    'private_details',
    () async => PrivateDetails.fromJson(
      await _rpc.client
          .from('private_details')
          .select(PrivateDetails.columns)
          .eq('user_id', _rpc.userId)
          .single(),
    ),
  );

  @override
  Future<void> updateEmail(String? email) => _rpc.run(
    'update_email',
    () => _rpc.client
        .from('private_details')
        .update({'email': email})
        .eq('user_id', _rpc.userId),
  );

  @override
  Future<MemberEmail> myEmail() => _rpc.call(
    'my_email',
    parse: (data) => MemberEmail.fromJson(asJson(data)),
    optional: true,
  );

  @override
  Future<bool> startEmail(String address) => _rpc.call(
    'start_email',
    params: {'email': address},
    parse: (data) => asJson(data)['confirmed'] == true,
  );

  @override
  Future<void> confirmEmail(String code) =>
      _rpc.command('confirm_email', {'code': code});

  @override
  Future<void> removeEmail() => _rpc.command('remove_email');

  @override
  Future<void> setPrivatePhotos({required bool private}) async {
    await _rpc.run(
      'private_photos',
      () => _rpc.client
          .from('profiles')
          .update({'private_photos': private})
          .eq('id', _rpc.userId),
    );
    await _cache.remove('me');
  }

  @override
  Future<ExportStatus> requestExport() => _rpc.invoke(
    'export-my-data',
    parse: (data) => ExportStatus.fromJson(asJson(data)),
  );

  @override
  Future<ExportStatus?> exportStatus() => _rpc.call(
    'get_export',
    parse: (data) => data == null ? null : ExportStatus.fromJson(asJson(data)),
    optional: true,
  );

  @override
  Future<String> exportDownloadUrl(String requestId) => _rpc.invoke(
    'export-download',
    body: {'request_id': requestId},
    parse: (data) => asJson(data)['url']! as String,
  );

  @override
  Future<String> deleteAccount({bool evenWithDate = false}) => _rpc.invoke(
    'delete-my-account',
    body: {'confirm': 'DELETE', 'even_with_date': evenWithDate},
    parse: (data) => asJson(data)['hard_delete_on']! as String,
  );

  @override
  Future<String> contactSupport(SupportTopic topic, String message) =>
      _rpc.call(
        'contact_support',
        params: {'topic': topic.wire, 'message': message},
        parse: (data) => asJson(data)['reference']! as String,
        optional: true,
      );

  @override
  Future<List<SupportThread>> supportThreads() => _rpc.call(
    'get_support_threads',
    parse: (data) => asList(data, SupportThread.fromJson),
    optional: true,
  );

  @override
  Future<SupportThread> replySupport(String reference, String body) =>
      _rpc.call(
        'reply_support',
        params: {'reference': reference, 'body': body},
        parse: (data) => SupportThread.fromJson(asJson(data)),
        optional: true,
      );
}
