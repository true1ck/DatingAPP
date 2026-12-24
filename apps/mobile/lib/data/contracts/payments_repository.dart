import 'package:mila/domain/payment.dart';

export 'package:mila/domain/payment.dart';

abstract interface class PaymentsRepository {
  /// Keep [idempotencyKey] when retrying. Nothing the checkout sheet says
  /// proves payment: read the date afterwards.
  Future<PaymentOrder> createOrder(
    String dateId, {
    required String idempotencyKey,
  });

  /// The member's payments with their refunds, newest first.
  Future<List<PaymentRecord>> history();

  /// One of them written out, once it has a receipt number.
  Future<Receipt> receipt(String paymentId);
}
