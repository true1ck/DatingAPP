import 'package:mila/domain/date.dart';
import 'package:mila/domain/json.dart';

export 'package:mila/domain/date.dart' show PaymentStatus, RefundStatus;

/// `payments-create-order`, passed to the payment sheet as it is.
final class PaymentOrder {
  new fromJson(Json json)
    : paymentId = json['payment_id']! as String,
      orderId = json['order_id']! as String,
      amountPaise = asInt(json['amount_paise']),
      currency = json['currency'] as String? ?? 'INR',
      keyId = json['key_id']! as String,
      name = json['name'] as String? ?? '',
      description = json['description'] as String? ?? '',
      prefillContact =
          asJsonOrNull(json['prefill'])?['contact'] as String? ?? '',
      prefillEmail = asJsonOrNull(json['prefill'])?['email'] as String?,
      payBy = asTime(json['pay_by']);

  final String paymentId;
  final String orderId;
  final int amountPaise;
  final String currency;
  final String keyId;
  final String name;
  final String description;
  final String prefillContact;
  final String? prefillEmail;
  final DateTime payBy;
}

/// A refund of the member's own payment.
final class RefundRecord {
  new fromJson(Json json)
    : id = json['id']! as String,
      paymentId = json['payment_id']! as String,
      amountPaise = asInt(json['amount_paise']),
      reason = json['reason'] as String? ?? '',
      status = wire(RefundStatus.values, json['status'], RefundStatus.unknown),
      createdAt = asTime(json['created_at']);

  final String id;
  final String paymentId;
  final int amountPaise;
  final String reason;
  final RefundStatus status;
  final DateTime createdAt;
}

/// The member's own payment history, with its refunds.
final class PaymentRecord {
  new fromJson(Json json, {this.refunds = const []})
    : id = json['id']! as String,
      dateId = json['date_id'] as String?,
      eventId = json['event_id'] as String?,
      purpose = json['purpose'] as String? ?? '',
      amountPaise = asInt(json['amount_paise']),
      status = wire(
        PaymentStatus.values,
        json['status'],
        PaymentStatus.unknown,
      ),
      invoiceNumber = json['invoice_number'] as String?,
      createdAt = asTime(json['created_at']),
      updatedAt = asTime(json['updated_at']);

  static const columns =
      'id,user_id,date_id,event_id,purpose,amount_paise,status,'
      'invoice_number,created_at,updated_at';

  final String id;
  final String? dateId;
  final String? eventId;
  final String purpose;
  final int amountPaise;
  final PaymentStatus status;
  final String? invoiceNumber;
  final DateTime createdAt;
  final DateTime updatedAt;
  final List<RefundRecord> refunds;
}
