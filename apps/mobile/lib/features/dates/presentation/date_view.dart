/// A booked, finished or cancelled date: where, when, with whom, the money and
/// what can still be done.
library;

import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:mila/app/links.dart';
import 'package:mila/core/clock.dart';
import 'package:mila/core/connectivity.dart';
import 'package:mila/core/formats.dart';
import 'package:mila/domain/date.dart';
import 'package:mila/domain/safety.dart';
import 'package:mila/features/dates/application/dates_providers.dart';
import 'package:mila/features/dates/presentation/date_actions.dart';
import 'package:mila/features/dates/presentation/date_parts.dart';
import 'package:mila/features/dates/presentation/date_words.dart';
import 'package:mila/l10n/app_localizations.dart';
import 'package:mila/ui/mila_ui.dart';

class DateView extends ConsumerWidget {
  const new({required this.card, required this.onBack, super.key});

  final DateCard card;
  final VoidCallback? onBack;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final colors = context.colors;
    final type = context.type;
    final window = MilaWindow.of(context);
    final online = ref.watch(connectivityProvider);
    final now = ref.watch(clockProvider)();
    final id = card.dateId;
    final other = card.other;
    final name = other.firstName;
    final slot = card.slot;
    final venue = slot?.venue;
    final payment = card.payment;

    final status = switch (card.step) {
      DateStep.today => l10n.datesStatusToday,
      DateStep.feedbackDue when card.missed != null => askedLine(
        card,
        now,
        l10n,
      ),
      DateStep.feedbackDue ||
      DateStep.completed when card.meetAgain => l10n.datesMeetAgain,
      DateStep.completed when other.isBlank => l10n.datesOtherGone,
      DateStep.completed => l10n.datesStatusCompleted,
      DateStep.noShow => missedStatus(card, now, l10n),
      DateStep.cancelled => switch (card.cancelledBy) {
        CancelledBy.me => l10n.datesCancelledByMe,
        CancelledBy.other => l10n.datesCancelledByOther(name),
        CancelledBy.venue => l10n.datesCancelledByVenue,
        CancelledBy.mila => l10n.datesCancelledByMila,
        CancelledBy.myAccount => l10n.datesCancelledByMyAccount,
        CancelledBy.closed => l10n.datesCancelledClosed,
        _ => l10n.datesCancelledPlain,
      },
      _ => null,
    };

    // Money appears only when money actually moved.
    final paid = switch (payment?.status) {
      PaymentStatus.captured ||
      PaymentStatus.refunded ||
      PaymentStatus.partiallyRefunded => payment,
      _ => null,
    };
    final refund = paid?.refund;

    final policy = card.cancelPolicy;
    final cancelNote = switch (policy.refundIfICancelNow) {
      RefundIfCancel.full => switch (policy.freeUntil) {
        final until? => l10n.datesCancelFreeUntil(byWhen(until, now, l10n)),
        null => l10n.datesCancelRefunded,
      },
      RefundIfCancel.none => l10n.datesCancelNoRefund,
      _ => l10n.datesCancelPlain,
    };

    Widget gap(double height) => SizedBox(height: height);

    return MilaScaffold(
      onBack: onBack,
      backLabel: l10n.datesBack,
      title: dateTitle(card, l10n),
      onRefresh: () async => ref.invalidate(dateProvider(id)),
      picture: venue == null
          ? null
          : PlacePhoto(
              name: venue.name,
              image: venueImage(venue),
              height: window.short || window.small ? 170 : 260,
              radius: 0,
              retryLabel: l10n.coreRetry,
            ),
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          gap(18),
          if (slot != null)
            Text(
              dayTime(slot.startsAt, l10n),
              style: type.label.copyWith(color: colors.ink2),
            ),
          gap(4),
          Semantics(
            header: true,
            child: Text(
              dateTitle(card, l10n),
              style: type.headline.copyWith(color: colors.ink),
            ),
          ),
          if (status != null) ...[
            gap(8),
            Text(status, style: type.bodyStrong.copyWith(color: colors.ink)),
          ],
          // A late cancel keeps the money: said here too, not only beforehand.
          if (card.step == DateStep.cancelled &&
              card.cancelledBy == CancelledBy.me &&
              paid?.status == PaymentStatus.captured &&
              refund == null) ...[
            gap(8),
            Text(
              l10n.datesPassKept,
              style: type.body.copyWith(color: colors.ink2),
            ),
          ],
          gap(16),
          DateActions(date: card),
          gap(16),
          MilaRowGroup(
            children: [
              if (card.step == DateStep.feedbackDue)
                MilaRow(
                  title: card.missed?.state == MissedState.asked
                      ? l10n.datesSideTitle
                      : l10n.datesFeedbackTitle(name),
                  subtitle: card.missed?.state == MissedState.asked
                      ? l10n.datesSideHint
                      : l10n.datesFeedbackHint,
                  onTap: () => context.go(Paths.feedback(id)),
                ),
              // Marked as not having come: they may say they were there. One
              // still asked has the row above.
              if (card.step != DateStep.feedbackDue &&
                  (card.missed?.canContest ?? false))
                MilaRow(
                  title: l10n.datesContest,
                  subtitle: l10n.datesContestHint,
                  onTap: () => context.go(Paths.feedback(id)),
                ),
              if (isOn(card))
                MilaRow(
                  title: l10n.datesSafety,
                  subtitle: l10n.datesSafetyHint,
                  onTap: () => context.go(Paths.today(id)),
                ),
              if (venue != null)
                MilaRow(
                  title: venue.name,
                  subtitle: venue.fullAddress,
                  onTap: () => unawaited(openDirections(context, ref, venue)),
                ),
              if (venue?.firstDateMenu case final menu? when menu.isNotEmpty)
                MilaRow(
                  kicker: l10n.datesMenuLabel,
                  title: menu,
                  titleStyle: type.body,
                ),
              if (!other.isBlank)
                MilaRow(
                  title: l10n.datesWho(name, other.age),
                  subtitle: other.area,
                  leading: PersonThumb(other, size: 40),
                ),
              if (paid != null)
                MilaRow(
                  onTap: switch ((paid.paymentId, paid.receiptNumber)) {
                    (final payment?, _?) => () => unawaited(
                      context.push(Paths.receipt(payment)),
                    ),
                    _ => null,
                  },
                  title: l10n.datesReceipt(formatPaise(paid.amountPaise)),
                  subtitle: [
                    if (paid.receiptNumber case final number?)
                      l10n.datesReceiptNumber(number),
                    if (refund != null) refundWords(refund, l10n),
                  ].join('\n'),
                ),
              MilaRow(
                title: other.isBlank
                    ? l10n.datesReportPerson
                    : l10n.datesReport(name),
                onTap: () => unawaited(
                  context.push(
                    Paths.report(
                      context: ContextType.date,
                      contextId: id,
                      userId: other.id,
                    ),
                    extra: other.isBlank ? null : name,
                  ),
                ),
              ),
            ],
          ),
          if (policy.canCancel) ...[
            gap(20),
            Text(cancelNote, style: type.body.copyWith(color: colors.ink2)),
            Align(
              alignment: AlignmentDirectional.centerStart,
              child: MilaButton(
                label: l10n.datesCancelLink,
                variant: MilaButtonVariant.destructiveText,
                expand: false,
                onPressed: online
                    ? () => context.go(Paths.cancelDate(id))
                    : null,
              ),
            ),
          ],
          gap(12),
        ],
      ),
    );
  }
}
