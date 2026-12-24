import 'package:mila/core/errors.dart';
import 'package:mila/core/logger.dart';
import 'package:mila/core/rpc.dart';
import 'package:mila/data/contracts/payments_repository.dart';
import 'package:mila/domain/json.dart';

final class SupabasePaymentsRepository implements PaymentsRepository {
  new(this._rpc);

  final Rpc _rpc;

  @override
  Future<PaymentOrder> createOrder(
    String dateId, {
    required String idempotencyKey,
  }) => _rpc.invoke(
    'payments-create-order',
    body: {'date_id': dateId},
    idempotencyKey: idempotencyKey,
    parse: (data) => PaymentOrder.fromJson(asJson(data)),
  );

  @override
  Future<Receipt> receipt(String paymentId) => _rpc.call(
    'get_receipt',
    params: {'payment_id': paymentId},
    parse: (data) => Receipt.fromJson(asJson(data)),
  );

  @override
  Future<List<PaymentRecord>> history() => _rpc.run('payments', () async {
    final payments = await _rpc.client
        .from('payments')
        .select(PaymentRecord.columns)
        .eq('user_id', _rpc.userId)
        .order('created_at');
    if (payments.isEmpty) return const <PaymentRecord>[];
    final refunds = asList(
      await _rpc.client
          .from('refunds')
          .select('id,payment_id,amount_paise,reason,status,created_at')
          .inFilter('payment_id', [for (final row in payments) row['id']])
          .order('created_at'),
      RefundRecord.fromJson,
    );
    // What each was for. The history is worth showing without it.
    var bought = const <String, dynamic>{};
    try {
      bought = await _rpc.call(
        'get_receipt_summaries',
        parse: asJson,
        optional: true,
      );
    } on AppError catch (error) {
      logError('receipt summaries', error.code);
    }
    return [
      for (final row in payments)
        PaymentRecord.fromJson(
          row,
          place: asJsonOrNull(bought[row['id']])?['place'] as String?,
          startsAt: asTimeOrNull(asJsonOrNull(bought[row['id']])?['starts_at']),
          refunds: [
            for (final refund in refunds)
              if (refund.paymentId == row['id']) refund,
          ],
        ),
    ];
  });
}
