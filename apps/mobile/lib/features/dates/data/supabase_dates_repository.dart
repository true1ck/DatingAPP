import 'package:mila/core/cache.dart';
import 'package:mila/core/rpc.dart';
import 'package:mila/core/supabase.dart';
import 'package:mila/data/contracts/dates_repository.dart';
import 'package:mila/domain/json.dart';

final class SupabaseDatesRepository implements DatesRepository {
  new(this._rpc, this._cache);

  final Rpc _rpc;
  final OfflineCache _cache;

  static DateCard _card(Object? data) => DateCard.fromJson(asJson(data));

  static DateOptions _options(Object? data) =>
      DateOptions.fromJson(asJson(data));

  @override
  Future<DateList> dates() => _cache.readThrough(
    key: 'dates',
    fetch: () => _rpc.call('get_dates', parse: (data) => data),
    parse: (data) => DateList.fromJson(asJson(data)),
  );

  @override
  Future<DateCard> date(String dateId) => _cache.readThrough(
    key: 'date:$dateId',
    fetch: () => _rpc.call(
      'get_date',
      params: {'date_id': dateId},
      parse: (data) => data,
    ),
    parse: _card,
  );

  @override
  Future<DateOptions> options(String dateId) => _rpc.call(
    'get_date_options',
    params: {'date_id': dateId},
    parse: _options,
  );

  @override
  Future<BookResult> book(String dateId, String slotId) => _rpc.call(
    'book_date',
    params: {'date_id': dateId, 'slot_id': slotId},
    parse: (data) => BookResult.fromJson(asJson(data)),
  );

  @override
  Future<DateCard> releaseSlot(String dateId) =>
      _rpc.call('release_slot', params: {'date_id': dateId}, parse: _card);

  @override
  Future<DateOptions> requestNewTimes(String dateId) => _rpc.call(
    'request_new_times',
    params: {'date_id': dateId},
    parse: _options,
  );

  @override
  Future<CancelResult> cancel(
    String dateId, {
    required RefundIfCancel expectedRefund,
    String? reason,
  }) => _rpc.call(
    'cancel_date',
    params: {
      'date_id': dateId,
      'reason': reason,
      'expected_refund': expectedRefund.wire,
    },
    parse: (data) => CancelResult.fromJson(asJson(data)),
  );

  @override
  Stream<void> changes() => watchMine(
    _rpc.client,
    'dates',
  ).where((signal) => signal is! RowsDisconnected);
}
