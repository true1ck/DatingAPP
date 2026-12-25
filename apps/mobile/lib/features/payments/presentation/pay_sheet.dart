/// The date pass: what it costs and when it comes back, before the button.
/// Nothing about money is shown unless the server says passes are on and this
/// member pays.
library;

import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart' show CircularProgressIndicator;
import 'package:mila/app/links.dart';
import 'package:mila/core/clock.dart';
import 'package:mila/core/config.dart';
import 'package:mila/core/connectivity.dart';
import 'package:mila/core/error_text.dart';
import 'package:mila/core/formats.dart';
import 'package:mila/domain/date.dart';
import 'package:mila/features/payments/application/pay_controller.dart';
import 'package:mila/l10n/app_localizations.dart';
import 'package:mila/ui/mila_ui.dart';

class PaySheet extends ConsumerWidget {
  const new(this.dateId, {super.key});

  final String dateId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final colors = context.colors;
    final type = context.type;
    final state = ref.watch(payProvider(dateId));
    final controller = ref.read(payProvider(dateId).notifier);
    final date = ref.watch(payDateProvider(dateId));
    final config = ref.watch(configProvider).value;
    final online = ref.watch(connectivityProvider);
    final now = ref.watch(clockProvider)();

    MilaButton close(String label) => MilaButton(
      label: label,
      variant: MilaButtonVariant.text,
      onPressed: () => context.pop(),
    );

    Widget message(String title, String? body) => MilaSheet(
      title: title,
      primaryAction: MilaButton(
        label: l10n.paymentsDone,
        onPressed: () => context.pop(),
      ),
      child: body == null
          ? const SizedBox.shrink()
          : Semantics(
              liveRegion: true,
              child: Text(body, style: type.body.copyWith(color: colors.ink)),
            ),
    );

    // What the server said happened wins over the card, which may lag.
    switch (state.phase) {
      case PayPhase.paid:
        return message(l10n.paymentsPaidTitle, l10n.paymentsPaidMessage);
      case PayPhase.pending:
        return message(l10n.paymentsPendingTitle, l10n.paymentsPendingMessage);
      case PayPhase.released:
        return message(
          l10n.paymentsReleasedTitle,
          l10n.paymentsReleasedMessage,
        );
      case _:
    }

    final card = date.value;
    if (card == null || config == null) {
      return MilaSheet(
        title: l10n.paymentsYourDate,
        secondaryAction: close(l10n.paymentsClose),
        child: date.hasError
            ? ErrorBlock(
                message: errorText(date.error!, l10n),
                retryLabel: l10n.coreRetry,
                onRetry: () => ref.invalidate(payDateProvider(dateId)),
              )
            : SkeletonRows(semanticLabel: l10n.paymentsLoading, count: 2),
      );
    }

    final busy =
        state.phase == PayPhase.checkout ||
        state.phase == PayPhase.confirming ||
        state.phase == PayPhase.creating;
    final owes =
        config.datePassEnabled &&
        card.payer == Payer.me &&
        card.step == DateStep.pay;
    if (!owes && !busy) {
      final problem = state.problem;
      // Opened again after paying, as when the browser reloads on the way back
      // from the UPI app: say that it went through.
      final paid = card.payment;
      if (problem == null &&
          paid?.status == PaymentStatus.captured &&
          card.status != DateStatus.cancelled &&
          !card.isBeingArranged) {
        return MilaSheet(
          title: l10n.paymentsPaidTitle,
          primaryAction: MilaButton(
            label: l10n.paymentsDone,
            onPressed: () => context.pop(),
          ),
          secondaryAction: switch ((paid!.paymentId, paid.receiptNumber)) {
            (final id?, _?) => MilaButton(
              label: l10n.paymentsReceipt,
              variant: MilaButtonVariant.text,
              onPressed: () => context.pushReplacement(Paths.receipt(id)),
            ),
            _ => null,
          },
          child: Semantics(
            liveRegion: true,
            child: Text(
              l10n.paymentsPaidMessage,
              style: type.body.copyWith(color: colors.ink),
            ),
          ),
        );
      }
      // Confirmed with nothing to pay, as when the price went to nothing
      // while the sheet was open.
      final booked =
          problem == null &&
          (card.step == DateStep.booked || card.step == DateStep.today);
      return MilaSheet(
        title: booked ? l10n.paymentsPaidTitle : l10n.paymentsYourDate,
        secondaryAction: close(l10n.paymentsClose),
        child: Semantics(
          liveRegion: booked,
          child: Text(
            booked
                ? l10n.paymentsBookedNothing
                : problem == null
                ? l10n.paymentsNothing
                : errorText(problem, l10n),
            style: type.body.copyWith(color: colors.ink),
          ),
        ),
      );
    }

    final price = formatPaise(
      card.payment?.amountPaise ?? config.datePassPricePaise,
    );
    final name = card.other.firstName;
    final slot = card.slot;
    final until = card.heldUntil;
    final failed = state.phase == PayPhase.failed;
    final unopened = state.phase == PayPhase.unopened;
    final problem = state.problem;

    Widget line(String label, String value, {bool total = false}) =>
        MergeSemantics(
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 8),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    label,
                    style: (total ? type.bodyStrong : type.body).copyWith(
                      color: colors.ink,
                    ),
                  ),
                ),
                const SizedBox(width: 12),
                Text(
                  value,
                  style: (total ? type.bodyStrong : type.body).copyWith(
                    color: colors.ink,
                  ),
                ),
              ],
            ),
          ),
        );

    Widget waiting(String text) => Semantics(
      liveRegion: true,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 12),
        child: Row(
          children: [
            SizedBox.square(
              dimension: 20,
              child: CircularProgressIndicator(
                strokeWidth: 2,
                color: colors.ink,
              ),
            ),
            const SizedBox(width: 14),
            Expanded(
              child: Text(
                text,
                style: type.bodyStrong.copyWith(color: colors.ink),
              ),
            ),
          ],
        ),
      ),
    );

    return MilaSheet(
      title: failed ? l10n.paymentsFailedTitle : l10n.paymentsTitle,
      primaryAction:
          state.phase == PayPhase.checkout || state.phase == PayPhase.confirming
          ? null
          : MilaButton(
              label: failed || unopened
                  ? l10n.paymentsTryAgain
                  : l10n.paymentsPay(price),
              loading: state.phase == PayPhase.creating,
              onPressed: online ? () => unawaited(controller.pay()) : null,
            ),
      secondaryAction: switch (state.phase) {
        PayPhase.checkout => MilaButton(
          label: l10n.paymentsStopWaiting,
          variant: MilaButtonVariant.text,
          onPressed: () => unawaited(controller.stopWaiting()),
        ),
        PayPhase.confirming => close(l10n.paymentsClose),
        _ => close(l10n.paymentsNotNow),
      },
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (state.phase == PayPhase.checkout) waiting(l10n.paymentsWaiting),
          if (state.phase == PayPhase.confirming)
            waiting(l10n.paymentsConfirming),
          if (failed || unopened)
            Semantics(
              liveRegion: true,
              child: Padding(
                padding: const EdgeInsets.only(bottom: 12),
                child: Text(
                  failed
                      ? l10n.paymentsFailedMessage
                      : l10n.paymentsUnopenedMessage,
                  style: type.body.copyWith(color: colors.ink),
                ),
              ),
            ),
          Text(
            l10n.paymentsSummary(name),
            style: type.bodyStrong.copyWith(color: colors.ink),
          ),
          if (slot != null)
            Text(
              l10n.paymentsPlace(
                formatDay(slot.startsAt),
                formatTime(slot.startsAt),
                slot.venue.name,
              ),
              style: type.small.copyWith(color: colors.ink2),
            ),
          const SizedBox(height: 8),
          MilaRowGroup(
            children: [
              line(l10n.paymentsLinePass, price),
              line(l10n.paymentsTotal, price, total: true),
            ],
          ),
          const SizedBox(height: 8),
          Text(
            l10n.paymentsRefundRule(name),
            style: type.small.copyWith(color: colors.ink2),
          ),
          if (until != null) ...[
            const SizedBox(height: 10),
            DeadlineText(
              toIst(until).day == toIst(now).day
                  ? l10n.paymentsPayByToday(formatTime(until))
                  : l10n.paymentsPayBy(formatDay(until), formatTime(until)),
            ),
          ],
          if (problem != null)
            Padding(
              padding: const EdgeInsets.only(top: 10),
              child: Semantics(
                liveRegion: true,
                child: Text(
                  errorText(problem, l10n),
                  style: type.bodyStrong.copyWith(color: colors.danger),
                ),
              ),
            ),
          if (!online)
            Padding(
              padding: const EdgeInsets.only(top: 10),
              child: Text(
                l10n.paymentsOffline,
                style: type.bodyStrong.copyWith(color: colors.danger),
              ),
            ),
        ],
      ),
    );
  }
}
