/// Getting a date booked. One screen, driven by the card's `step`: choose a
/// time, wait, confirm, pay, booked. Deadlines are words, never a countdown.
library;

import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:mila/app/links.dart';
import 'package:mila/core/clock.dart';
import 'package:mila/core/config.dart';
import 'package:mila/core/connectivity.dart';
import 'package:mila/core/error_text.dart';
import 'package:mila/core/formats.dart';
import 'package:mila/core/platform/platform.dart';
import 'package:mila/domain/date.dart';
import 'package:mila/features/dates/application/booking_controller.dart';
import 'package:mila/features/dates/application/dates_providers.dart';
import 'package:mila/features/dates/presentation/date_parts.dart';
import 'package:mila/features/dates/presentation/date_words.dart';
import 'package:mila/l10n/app_localizations.dart';
import 'package:mila/ui/mila_ui.dart';

class BookingView extends ConsumerWidget {
  const new({required this.card, required this.onBack, super.key});

  final DateCard card;
  final VoidCallback? onBack;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final id = card.dateId;
    final name = card.other.firstName;
    final state = ref.watch(bookingProvider(id));
    final controller = ref.read(bookingProvider(id).notifier);
    final online = ref.watch(connectivityProvider);
    final now = ref.watch(clockProvider)();
    final config = ref.watch(configProvider).value;
    final money = config?.datePassEnabled ?? false;
    final price = formatPaise(
      card.payment?.amountPaise ?? config?.datePassPricePaise ?? 0,
    );
    final busy = state.busy != null;
    final slot = card.slot;
    final held = card.heldUntil;
    final problem = state.problem;

    String? title;
    String? subtitle;
    final body = <Widget>[];
    Widget? primary;
    Widget? secondary;

    Widget button(
      String label,
      VoidCallback onPressed, {
      BookingAction? action,
      MilaButtonVariant variant = MilaButtonVariant.primary,
    }) => MilaButton(
      label: label,
      variant: variant,
      loading: action != null && state.busy == action,
      // Choosing and letting go need the server.
      onPressed: busy || !online ? null : onPressed,
    );

    Widget summary() =>
        slot == null ? const SizedBox.shrink() : SlotSummary(slot);

    Widget note(String text) => Padding(
      padding: const EdgeInsets.only(top: 14),
      child: Text(
        text,
        style: context.type.body.copyWith(color: context.colors.ink2),
      ),
    );

    Future<void> book(String slotId) async {
      final result = await controller.book(
        slotId,
        firstToPick: card.step == DateStep.chooseSlot,
      );
      if (result == null) return;
      ref.read(hapticsProvider).success();
      if (result.needsPayment && context.mounted) context.go(Paths.pay(id));
    }

    /// Asked first: the other person has already agreed to this time.
    Future<void> letGo() async {
      final sure = await showMilaSheet<bool>(
        context,
        closeLabel: l10n.coreClose,
        builder: (context) => MilaSheet(
          title: slot == null
              ? l10n.datesLetGo
              : l10n.datesLetGoTitle(dayTime(slot.startsAt, l10n)),
          primaryAction: MilaButton(
            label: l10n.datesLetGo,
            variant: MilaButtonVariant.destructive,
            onPressed: () => Navigator.of(context).pop(true),
          ),
          secondaryAction: MilaButton(
            label: l10n.datesKeepTime,
            variant: MilaButtonVariant.text,
            onPressed: () => Navigator.of(context).pop(false),
          ),
          child: Text(
            l10n.datesLetGoBody(name),
            style: context.type.body.copyWith(color: context.colors.ink2),
          ),
        ),
      );
      if (sure ?? false) await controller.release(say: true);
    }

    switch (card.step) {
      case DateStep.chooseSlot:
        // A café took the agreed time back: that comes first. Then the time
        // the other person let go, which is named.
        final off = card.withdrawn;
        final gone = releasedLine(card, l10n);
        title = off == null && gone == null
            ? l10n.datesMutualTitle
            : l10n.datesWithdrawnTitle;
        subtitle = off != null
            ? l10n.datesWithdrawn(off.venue, dayTime(off.startsAt, l10n))
            : gone ?? l10n.datesMutualSubtitle(name);
        if (off != null) {
          if (card.payment?.refund case final refund?) {
            body.add(note(refundWords(refund, l10n)));
          }
        }
        final options = ref.watch(dateOptionsProvider(id));
        final slots = options.value?.options ?? const <Slot>[];
        final open = [
          for (final option in slots)
            if (option.available) option.slotId,
        ];
        final selected = open.contains(state.selectedSlot)
            ? state.selectedSlot
            : open.firstOrNull;
        if (card.bookBy case final by?) {
          body.add(DeadlineText(l10n.datesBookBy(byWhen(by, now, l10n))));
        }
        if (state.released) {
          body.add(
            Semantics(liveRegion: true, child: note(l10n.datesReleased(name))),
          );
        }
        if (state.newTimes) {
          body.add(note(l10n.datesNewTimes));
        } else if (options.value?.changedByOther ?? false) {
          body.add(note(l10n.datesTheyAsked(name)));
        }
        // Said before it is used up, not after.
        final left = options.value?.newTimesLeft;
        if (options.value == null) {
          body.add(
            options.hasError
                ? ErrorBlock(
                    message: errorText(options.error!, l10n),
                    retryLabel: l10n.coreRetry,
                    onRetry: () => ref.invalidate(dateOptionsProvider(id)),
                  )
                : SkeletonRows(semanticLabel: l10n.datesLoading, count: 2),
          );
        } else if (slots.isEmpty) {
          body.add(note(l10n.datesNoSlotsMessage));
        } else {
          body
            ..add(const SizedBox(height: 8))
            ..add(
              MilaRowGroup(
                children: [
                  for (final option in slots)
                    SlotRow(
                      start: dayTime(option.startsAt, l10n),
                      venue: venueLine(option.venue),
                      travelForMe: !option.available
                          ? (option.busy
                                ? l10n.datesSlotBusy
                                : l10n.datesSlotGone)
                          : switch (option.myTravelMinutes) {
                              final minutes? => l10n.datesTravelMine(minutes),
                              null => null,
                            },
                      selected: option.slotId == selected,
                      onTap: option.available && !busy
                          ? () => controller.select(option.slotId)
                          : null,
                    ),
                ],
              ),
            );
          final menus = {
            for (final option in slots)
              if (option.venue.firstDateMenu case final menu?
                  when menu.isNotEmpty)
                '${option.venue.name}: $menu',
          };
          for (final menu in menus) {
            body.add(note(menu));
          }
          body.add(note(l10n.datesPartnerCafes));
          if (money &&
              (card.payer == Payer.me || card.payer == Payer.firstToPick)) {
            body.add(
              note(
                card.payer == Payer.me
                    ? l10n.datesYouPay(price, name)
                    : l10n.datesFirstPickerPays(price, name),
              ),
            );
          }
        }
        primary = MilaButton(
          label: l10n.datesChooseTime,
          loading: state.busy == BookingAction.book,
          onPressed: selected == null || busy || !online
              ? null
              : () => unawaited(book(selected)),
        );
        if (left == 2 && slots.isNotEmpty) {
          body.add(note(l10n.datesChangesBoth));
        } else if (left == 1 && slots.isNotEmpty) {
          body.add(note(l10n.datesLastChange));
        } else if (left == 0 && slots.isNotEmpty) {
          body.add(note(l10n.datesNoMoreChanges));
        }
        if (!state.noMoreTimes && left != 0) {
          secondary = button(
            l10n.datesNeither,
            () => unawaited(controller.requestNewTimes()),
            action: BookingAction.newTimes,
            variant: MilaButtonVariant.text,
          );
        }

      case DateStep.waitForOther:
        title = l10n.datesWaitingTitle(name);
        if (held != null) {
          body.add(DeadlineText(l10n.datesHeldUntil(byWhen(held, now, l10n))));
        }
        body
          ..add(const SizedBox(height: 16))
          ..add(summary());
        secondary = button(
          l10n.datesChooseAnother,
          () => unawaited(controller.release()),
          action: BookingAction.release,
          variant: MilaButtonVariant.outline,
        );

      case DateStep.confirmSlot:
        title = l10n.datesConfirmTitle(name);
        if (held != null) {
          body.add(DeadlineText(l10n.datesConfirmBy(byWhen(held, now, l10n))));
        }
        body
          ..add(const SizedBox(height: 16))
          ..add(summary());
        if (money && card.payer == Payer.me) {
          body.add(note(l10n.datesPayAfterConfirm(price)));
        }
        if (slot != null) {
          primary = button(
            l10n.datesConfirm,
            () => unawaited(book(slot.slotId)),
            action: BookingAction.book,
          );
        }
        secondary = button(
          l10n.datesDoesNotWork,
          () => unawaited(controller.release()),
          action: BookingAction.release,
          variant: MilaButtonVariant.text,
        );

      case DateStep.pay:
        title = l10n.datesPayTitle;
        if (held != null) {
          body.add(DeadlineText(l10n.datesPayBy(byWhen(held, now, l10n))));
        }
        body
          ..add(const SizedBox(height: 16))
          ..add(summary());
        if (money && card.payer == Payer.me) {
          primary = button(
            l10n.datesPayAction(price),
            () => context.go(Paths.pay(id)),
          );
        }
        secondary = button(
          l10n.datesLetGo,
          () => unawaited(letGo()),
          action: BookingAction.release,
          variant: MilaButtonVariant.text,
        );

      case DateStep.waitForPayment:
        title = l10n.datesWaitPayTitle(name);
        if (held != null) {
          body.add(DeadlineText(l10n.datesWaitPayBy(byWhen(held, now, l10n))));
        }
        body
          ..add(const SizedBox(height: 16))
          ..add(summary());

      case DateStep.noSlotsYet when card.onHold:
        title = l10n.datesHeldTitle;
        subtitle = l10n.datesHeldMessage;
        if (card.payment?.refund case final refund?) {
          body.add(note(refundWords(refund, l10n)));
        }

      case DateStep.noSlotsYet:
        title = l10n.datesNoSlotsTitle;
        subtitle = switch (card.withdrawn) {
          final off? => l10n.datesWithdrawnWaiting(
            off.venue,
            dayTime(off.startsAt, l10n),
          ),
          null => [
            ?releasedLine(card, l10n),
            l10n.datesNoSlotsMessage,
          ].join(' '),
        };
        if (card.withdrawn != null) {
          if (card.payment?.refund case final refund?) {
            body.add(note(refundWords(refund, l10n)));
          }
        }

      case DateStep.booked || DateStep.today:
        title = l10n.datesBookedTitle;
        subtitle = card.chatOpen ? l10n.datesBookedChatOpen(name) : null;
        body.add(summary());
        if (card.conversationId != null) {
          primary = MilaButton(
            label: l10n.datesOpenChat,
            onPressed: () => context.go(Paths.chat(id)),
          );
        }
        secondary = MilaButton(
          label: l10n.datesSeeDate,
          variant: MilaButtonVariant.outline,
          onPressed: () => context.go(Paths.date(id)),
        );

      case DateStep.cancelled when isLapsed(card):
        title = l10n.datesLapsedTitle;
        subtitle = l10n.datesLapsedMessage;
        primary = MilaButton(
          label: l10n.datesBackToDates,
          onPressed: () => context.go(Paths.dates),
        );

      case DateStep.feedbackDue ||
          DateStep.completed ||
          DateStep.noShow ||
          DateStep.cancelled ||
          DateStep.unknown:
        title = l10n.datesUnknownTitle;
        subtitle = l10n.datesUnknownMessage;
        primary = MilaButton(
          label: l10n.datesSeeDate,
          onPressed: () => context.go(Paths.date(id)),
        );
    }

    final canCancel = card.cancelPolicy.canCancel && isChoosing(card);
    return MilaScaffold(
      onBack: onBack,
      backLabel: l10n.datesBack,
      onRefresh: () async {
        ref
          ..invalidate(dateProvider(id))
          ..invalidate(dateOptionsProvider(id));
      },
      footer: primary == null && secondary == null
          ? null
          : Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                ?primary,
                if (primary != null && secondary != null)
                  const SizedBox(height: 4),
                ?secondary,
              ],
            ),
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (!MilaWindow.of(context).short) ...[
            Align(
              alignment: AlignmentDirectional.centerStart,
              child: PersonThumb(card.other, size: 64),
            ),
            const SizedBox(height: 16),
          ],
          MilaHeading(title: title, subtitle: subtitle),
          const SizedBox(height: 14),
          if (problem != null) ProblemLine(errorText(problem, l10n)),
          if (!online && (primary != null || secondary != null))
            ProblemLine(l10n.datesNeedConnection),
          ...body,
          if (canCancel) ...[
            const SizedBox(height: 16),
            Align(
              alignment: AlignmentDirectional.centerStart,
              child: MilaButton(
                label: l10n.datesCancelLink,
                variant: MilaButtonVariant.destructiveText,
                expand: false,
                onPressed: () => context.go(Paths.cancelDate(id)),
              ),
            ),
          ],
        ],
      ),
    );
  }
}
