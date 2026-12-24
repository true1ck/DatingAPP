/// What the member has paid and been refunded.
library;

import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:mila/app/links.dart';
import 'package:mila/core/formats.dart';
import 'package:mila/data/providers.dart';
import 'package:mila/features/you/application/you.dart';
import 'package:mila/features/you/presentation/you_page.dart';
import 'package:mila/l10n/app_localizations.dart';
import 'package:mila/ui/mila_ui.dart';

class ReceiptsScreen extends ConsumerWidget {
  const new({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    String status(PaymentStatus value) => switch (value) {
      PaymentStatus.captured => l10n.youPaid,
      PaymentStatus.refunded => l10n.youRefunded,
      PaymentStatus.partiallyRefunded => l10n.youPartRefunded,
      PaymentStatus.failed => l10n.youPaymentFailed,
      PaymentStatus.created ||
      PaymentStatus.authorized ||
      PaymentStatus.unknown => l10n.youPaymentPending,
    };
    String refund(RefundRecord value) => switch (value.status) {
      RefundStatus.processed => l10n.youRefundDone(
        formatPaise(value.amountPaise),
        formatDay(value.createdAt),
      ),
      RefundStatus.failed => l10n.youRefundFailed(
        formatPaise(value.amountPaise),
      ),
      RefundStatus.pending || RefundStatus.unknown => l10n.youRefundComing(
        formatPaise(value.amountPaise),
      ),
    };

    return YouPage(
      title: l10n.youReceiptsTitle,
      children: [
        Loaded<List<PaymentRecord>>(
          value: ref.watch(receiptsProvider),
          onRetry: () => ref.invalidate(receiptsProvider),
          builder: (payments) => payments.isEmpty
              ? EmptyBlock(title: l10n.youReceiptsEmpty)
              : Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    for (final payment in payments)
                      MergeSemantics(
                        child: MilaRow(
                          onTap: payment.invoiceNumber == null
                              ? null
                              : () => unawaited(
                                  context.push(Paths.receipt(payment.id)),
                                ),
                          kicker: formatDay(payment.createdAt),
                          title: l10n.youPayment(
                            formatPaise(payment.amountPaise),
                            payment.eventId != null
                                ? l10n.youForEvent
                                : l10n.youForDate,
                          ),
                          subtitle: [
                            if ((payment.place, payment.startsAt) case (
                              final place?,
                              final starts?,
                            ))
                              l10n.youReceiptWhat(
                                place,
                                formatDay(starts),
                                formatTime(starts),
                              ),
                            status(payment.status),
                            if (payment.invoiceNumber case final number?)
                              l10n.youInvoice(number),
                            for (final value in payment.refunds) refund(value),
                          ].join('\n'),
                        ),
                      ),
                  ],
                ),
        ),
      ],
    );
  }
}
