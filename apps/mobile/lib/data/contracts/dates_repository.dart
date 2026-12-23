import 'package:mila/domain/date.dart';

export 'package:mila/domain/date.dart';

abstract interface class DatesRepository {
  /// Cached; readable offline.
  Future<DateList> dates();

  /// Cached; readable offline.
  Future<DateCard> date(String dateId);

  Future<DateOptions> options(String dateId);

  Future<BookResult> book(String dateId, String slotId);

  Future<DateCard> releaseSlot(String dateId);

  /// "Neither time works". Only while nobody holds a time, twice per date.
  Future<DateOptions> requestNewTimes(String dateId);

  /// [expectedRefund] is what the member was shown; `refund_changed` means the
  /// rule changed meanwhile.
  Future<CancelResult> cancel(
    String dateId, {
    required RefundIfCancel expectedRefund,
    String? reason,
  });

  /// Fires when dates may have changed, and on every reconnect.
  Stream<void> changes();
}
