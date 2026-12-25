import 'package:mila/core/cache.dart';
import 'package:mila/core/photo_urls.dart';
import 'package:mila/core/rpc.dart';
import 'package:mila/data/contracts/safety_repository.dart';
import 'package:mila/domain/date.dart';
import 'package:mila/domain/json.dart';

final class SupabaseSafetyRepository implements SafetyRepository {
  new(this._rpc, this._cache, this._photos);

  final Rpc _rpc;
  final OfflineCache _cache;
  final PhotoUrls _photos;

  @override
  Future<CheckinResult> checkin(String dateId, CheckinAnswer answer) =>
      _rpc.call(
        'checkin',
        params: {'date_id': dateId, 'answer': answer.wire},
        parse: (data) => CheckinResult.fromJson(asJson(data)),
      );

  @override
  Future<ShareLink> createShareLink(String dateId) async {
    final link = await _rpc.call(
      'create_share_link',
      params: {'date_id': dateId},
      parse: (data) => ShareLink.fromJson(asJson(data)),
    );
    await _cache.put('share:$dateId', {
      'until': link.expiresAt.toIso8601String(),
    });
    return link;
  }

  @override
  Future<void> revokeShareLink(String dateId) async {
    await _rpc.command('revoke_share_link', {'date_id': dateId});
    await _cache.put('share:$dateId', {'until': null});
  }

  @override
  Future<DateTime?> sharedUntil(String dateId) => _cache.readThrough(
    key: 'share:$dateId',
    fetch: () => _rpc.run('share_links', () async {
      final row = await _rpc.client
          .from('share_links')
          .select('expires_at')
          .eq('date_id', dateId)
          .isFilter('revoked_at', null)
          .order('expires_at')
          .limit(1)
          .maybeSingle();
      return {'until': row?['expires_at']};
    }),
    parse: (data) => asTimeOrNull(asJson(data)['until']),
  );

  @override
  Future<FeedbackResult> submitFeedback(String dateId, DateFeedback feedback) =>
      _rpc.call(
        'submit_feedback',
        params: {
          'date_id': dateId,
          'other_showed_up': feedback.otherShowedUp,
          'meet_again': feedback.meetAgain?.wire,
          'matched_profile': feedback.matchedProfile?.wire,
          'felt_safe': feedback.feltSafe,
          'comment': feedback.comment,
        },
        parse: (data) => FeedbackResult.fromJson(asJson(data)),
      );

  @override
  Future<DateCard> answerNoShow(
    String dateId, {
    required bool wasThere,
    String? note,
  }) async {
    final card = await _rpc.call(
      'answer_no_show',
      params: {'date_id': dateId, 'was_there': wasThere, 'note': note},
      parse: (data) => DateCard.fromJson(asJson(data)),
    );
    await _cache.remove('date:$dateId');
    return card;
  }

  @override
  Future<ReportReceipt> report({
    required String reportedId,
    required ContextType contextType,
    required String contextId,
    required ReportCategory category,
    String? details,
    bool alsoBlock = true,
  }) async {
    final receipt = await _rpc.call(
      'report_user',
      params: {
        'reported_id': reportedId,
        'context_type': contextType.wire,
        'context_id': contextId,
        'category': category.wire,
        'details': details,
        'also_block': alsoBlock,
      },
      parse: (data) => ReportReceipt.fromJson(asJson(data)),
    );
    // Serious reports end contact even without a block, so always.
    await _forget(reportedId);
    if (contextType == ContextType.date ||
        contextType == ContextType.feedback) {
      await _cache.remove('date:$contextId');
    }
    return receipt;
  }

  @override
  Future<void> block(String userId) async {
    await _rpc.command('block_user', {'blocked_id': userId});
    await _forget(userId);
  }

  @override
  Future<List<SafetyPerson>> reportable() => _rpc.call(
    'safety_people',
    parse: (data) => asList(data, SafetyPerson.fromJson),
  );

  @override
  Future<List<BlockedMember>> blocks() => _rpc.call(
    'list_blocks',
    parse: (data) => asList(data, BlockedMember.fromJson),
  );

  @override
  Future<void> unblock(String userId) =>
      _rpc.command('unblock_user', {'blocked_id': userId});

  @override
  Future<List<MyReport>> myReports() => _rpc.run(
    'own_reports',
    () async => asList(
      await _rpc.client
          .from('reports')
          .select(MyReport.columns)
          .eq('reporter_id', _rpc.userId)
          .order('created_at'),
      MyReport.fromJson,
    ),
  );

  /// Nothing about a blocked person stays on the device.
  Future<void> _forget(String userId) async {
    for (final key in ['profile:$userId', 'week', 'dates']) {
      await _cache.remove(key);
    }
    await _photos.forget(userId);
  }
}
