/// One receipt, to read, share and keep.
library;

import 'dart:async';
import 'dart:convert';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart' show ScaffoldMessenger, SnackBar;
import 'package:mila/app/links.dart';
import 'package:mila/core/formats.dart';
import 'package:mila/core/platform/platform.dart';
import 'package:mila/data/providers.dart';
import 'package:mila/features/you/application/you.dart';
import 'package:mila/features/you/presentation/you_page.dart';
import 'package:mila/l10n/app_localizations.dart';
import 'package:mila/ui/mila_ui.dart';

/// What the receipt says, one fact to a line: the screen and the shared file
/// are the same.
List<(String, String)> receiptLines(Receipt receipt, AppLocalizations l10n) {
  final venue = receipt.venue;
  final starts = receipt.startsAt;
  final method = switch (receipt.method) {
    'upi' => l10n.youMethodUpi,
    'card' => l10n.youMethodCard,
    'netbanking' => l10n.youMethodNetbanking,
    'wallet' => l10n.youMethodWallet,
    final other => other,
  };
  String lines(List<String?> parts) =>
      parts.nonNulls.where((part) => part.isNotEmpty).join('\n');
  final seller = lines([receipt.sellerName, receipt.sellerAddress]);
  return [
    (l10n.youReceiptNumber, receipt.number),
    if (seller.isNotEmpty) (l10n.youReceiptSeller, seller),
    if (receipt.gstin.isNotEmpty) (l10n.youReceiptGstin, receipt.gstin),
    (
      l10n.youReceiptPaidOn,
      '${formatFullDate(receipt.paidAt)}, ${formatTime(receipt.paidAt)}',
    ),
    (l10n.youReceiptAmount, formatPaise(receipt.amountPaise)),
    if (receipt.taxablePaise case final taxable?)
      (l10n.youReceiptTaxable, formatPaise(taxable)),
    if (receipt.gstPaise case final tax?)
      (
        l10n.youReceiptGst(
          '${(receipt.gstRateBps ?? 0) / 100}'.replaceFirst(
            RegExp(r'\.0$'),
            '',
          ),
        ),
        formatPaise(tax),
      ),
    if (method != null) (l10n.youReceiptMethod, method),
    if (receipt.reference case final reference?)
      (l10n.youReceiptReference, reference),
    (
      l10n.youReceiptFor,
      lines([
        if (receipt.purpose == 'event_ticket')
          receipt.eventTitle ?? l10n.youReceiptTicket
        else
          l10n.youReceiptDatePass,
        if (starts != null) '${formatFullDate(starts)}, ${formatTime(starts)}',
        venue?.name,
        venue?.fullAddress,
      ]),
    ),
    if (receipt.refunds.isNotEmpty)
      (
        l10n.youReceiptRefunds,
        [
          for (final refund in receipt.refunds)
            switch (refund.status) {
              RefundStatus.processed => l10n.youRefundDone(
                formatPaise(refund.amountPaise),
                formatDay(refund.at),
              ),
              RefundStatus.failed => l10n.youRefundFailed(
                formatPaise(refund.amountPaise),
              ),
              _ => l10n.youRefundComing(formatPaise(refund.amountPaise)),
            },
        ].join('\n'),
      ),
  ];
}

class ReceiptScreen extends ConsumerWidget {
  const new(this.paymentId, {super.key});

  final String paymentId;

  Future<void> _share(
    BuildContext context,
    WidgetRef ref,
    Receipt receipt,
  ) async {
    final l10n = AppLocalizations.of(context);
    final messenger = ScaffoldMessenger.of(context);
    final heading = receipt.taxInvoice ? l10n.youTaxInvoice : l10n.youReceipt;
    final text = [
      '${l10n.appTitle}: $heading',
      for (final (label, value) in receiptLines(receipt, l10n))
        '$label: ${value.replaceAll('\n', ', ')}',
    ].join('\n');
    final sharer = ref.read(sharerProvider);
    var outcome = ShareOutcome.shared;
    try {
      outcome = await sharer.file(
        utf8.encode('$text\n'),
        name: 'receipt-${receipt.number.replaceAll('/', '-')}.txt',
        mimeType: 'text/plain',
      );
    } on Exception {
      // No way to hand a file over here: the words still can be.
      outcome = await sharer.text(text);
    }
    final said = switch (outcome) {
      ShareOutcome.copied => l10n.youReceiptCopied,
      ShareOutcome.failed => l10n.youReceiptNotShared,
      ShareOutcome.shared || ShareOutcome.dismissed => null,
    };
    if (said != null) {
      messenger.showSnackBar(SnackBar(content: Text(said)));
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final read = ref.watch(receiptProvider(paymentId));
    final receipt = read.value;
    return YouPage(
      title: receipt?.taxInvoice ?? false
          ? l10n.youTaxInvoice
          : l10n.youReceipt,
      backTo: Paths.receipts,
      footer: receipt == null
          ? null
          : MilaButton(
              label: l10n.youReceiptShare,
              onPressed: () => unawaited(_share(context, ref, receipt)),
            ),
      children: [
        Loaded<Receipt>(
          value: read,
          onRetry: () => ref.invalidate(receiptProvider(paymentId)),
          builder: (receipt) => MilaRowGroup(
            children: [
              for (final (label, value) in receiptLines(receipt, l10n))
                MergeSemantics(
                  child: MilaRow(kicker: label, title: value),
                ),
            ],
          ),
        ),
      ],
    );
  }
}
