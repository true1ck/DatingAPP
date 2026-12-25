/// How a date's times, state and places are put into words and pictures.
library;

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/painting.dart';
import 'package:intl/intl.dart';
import 'package:mila/core/formats.dart';
import 'package:mila/domain/date.dart';
import 'package:mila/l10n/app_localizations.dart';

/// "Sat, 27 Dec, 5:00 PM".
String dayTime(DateTime instant, AppLocalizations l10n) =>
    l10n.datesDayTime(formatDay(instant), formatTime(instant));

/// A deadline as the member reads it: "today, 8:00 PM", "tomorrow, 8:00 PM"
/// or the day and time. It is written once and does not count down.
String byWhen(DateTime instant, DateTime now, AppLocalizations l10n) {
  final day = toIst(instant);
  final today = toIst(now);
  final days = DateTime.utc(
    day.year,
    day.month,
    day.day,
  ).difference(DateTime.utc(today.year, today.month, today.day)).inDays;
  return switch (days) {
    0 => l10n.datesAtToday(formatTime(instant)),
    1 => l10n.datesAtTomorrow(formatTime(instant)),
    _ => dayTime(instant, l10n),
  };
}

/// Why another time has to be picked, or null when nothing fell through.
String? releasedLine(DateCard date, AppLocalizations l10n) {
  final released = date.released;
  if (released == null) return null;
  final name = date.other.firstName;
  final at = dayTime(released.startsAt, l10n);
  return switch (released.how) {
    ReleasedHow.declined => l10n.datesTurnedDown(name, at),
    ReleasedHow.tookBack => l10n.datesTookBack(name, at),
    _ => l10n.datesHoldRanOut(at),
  };
}

/// The same in a row of the list, with what to do about it.
String? _releasedRow(DateCard date, AppLocalizations l10n) {
  final released = date.released;
  if (released == null) return null;
  final name = date.other.firstName;
  final at = dayTime(released.startsAt, l10n);
  return switch (released.how) {
    ReleasedHow.declined => l10n.datesRowTurnedDown(name, at),
    ReleasedHow.tookBack => l10n.datesRowTookBack(name, at),
    _ => null,
  };
}

/// A time is still being chosen, held or paid for.
bool isChoosing(DateCard date) => date.isBeingArranged;

/// Nobody booked in time. It reads kinder than a cancellation.
bool isLapsed(DateCard date) =>
    date.step == DateStep.cancelled && date.cancelledBy == CancelledBy.lapsed;

/// On, or about to be.
bool isOn(DateCard date) =>
    date.step == DateStep.booked || date.step == DateStep.today;

/// "Coffee with Ravi". Someone who can no longer be shown has no name to put
/// there.
String dateTitle(DateCard date, AppLocalizations l10n) => date.other.isBlank
    ? l10n.datesCoffeeBlank
    : l10n.datesWith(date.other.firstName);

/// What a refund of the member's own money is doing.
String refundWords(RefundSummary refund, AppLocalizations l10n) {
  final amount = formatPaise(refund.amountPaise);
  return switch (refund.status) {
    RefundStatus.processed => l10n.datesRefunded(amount),
    RefundStatus.failed => l10n.datesRefundFailed(amount),
    _ => l10n.datesRefundPending(amount),
  };
}

/// "Thursday 7 January", for how long introductions are paused.
String _pausedDay(DateTime until, AppLocalizations l10n) =>
    DateFormat('EEEE d MMMM', l10n.localeName).format(toIst(until));

/// What happened to a date that did not go ahead as planned.
String missedStatus(DateCard date, DateTime now, AppLocalizations l10n) {
  final other = date.other;
  final missed = date.missed;
  final paused = missed?.pausedUntil;
  return switch ((missed?.by, missed?.state)) {
    (MissedBy.them, MissedState.checking) =>
      other.isBlank
          ? l10n.datesMissedCheckingThem
          : switch (missed?.answerBy) {
              final by? => l10n.datesMissedAskedThem(
                other.firstName,
                byWhen(by, now, l10n),
              ),
              null => l10n.datesMissedChecking(other.firstName),
            },
    (MissedBy.them, MissedState.confirmed) =>
      other.isBlank
          ? l10n.datesMissedConfirmedThem
          : l10n.datesMissedConfirmed(other.firstName),
    (MissedBy.them, MissedState.closed) => l10n.datesMissedClosed,
    // "We've got your side" only once they have given it.
    (MissedBy.me, MissedState.checking) when !(missed?.answered ?? false) =>
      l10n.datesMissedCheckingUnanswered,
    (MissedBy.me, MissedState.checking) =>
      paused == null
          ? l10n.datesMissedCheckingMine
          : l10n.datesMissedCheckingPaused(_pausedDay(paused, l10n)),
    _ =>
      paused == null
          ? l10n.datesStatusNoShow
          : [
              l10n.datesStatusNoShow,
              l10n.datesMissedPausedUntil(_pausedDay(paused, l10n)),
            ].join(' '),
  };
}

/// What a member said not to have come is asked, with the time they have.
String? askedLine(DateCard date, DateTime now, AppLocalizations l10n) {
  final missed = date.missed;
  if (missed == null || missed.state != MissedState.asked) return null;
  final name = date.other.firstName;
  return switch (missed.answerBy) {
    final by? => l10n.datesMissedAsked(name, byWhen(by, now, l10n)),
    null => l10n.datesMissedAskedNow(name),
  };
}

String _missedLine(DateCard date, AppLocalizations l10n) {
  final other = date.other;
  return switch ((date.missed?.by, date.missed?.state)) {
    (MissedBy.them, MissedState.checking) => l10n.datesRowMissedChecking,
    (MissedBy.them, MissedState.confirmed) =>
      other.isBlank
          ? l10n.datesRowMissedThem
          : l10n.datesRowMissed(other.firstName),
    (MissedBy.them, MissedState.closed) => l10n.datesRowMissedClosed,
    (MissedBy.me, MissedState.checking) => l10n.datesRowMissedChecking,
    _ => l10n.datesRowNoShow,
  };
}

/// The next thing about a date, for a row in the list.
String stepLine(DateCard date, DateTime now, AppLocalizations l10n) {
  final name = date.other.firstName;
  final start = date.slot?.startsAt;
  final off = switch (date.withdrawn) {
    final time? => dayTime(time.startsAt, l10n),
    null => null,
  };
  return switch (date.step) {
    DateStep.feedbackDue when date.missed?.state == MissedState.asked =>
      l10n.datesRowAsked,
    DateStep.feedbackDue ||
    DateStep.completed when date.meetAgain => l10n.datesRowMeetAgain,
    DateStep.chooseSlot when off != null => l10n.datesRowWithdrawn(off),
    DateStep.chooseSlot when _releasedRow(date, l10n) != null => _releasedRow(
      date,
      l10n,
    )!,
    DateStep.noSlotsYet when off != null && !date.onHold =>
      l10n.datesRowWithdrawnWaiting(off),
    DateStep.chooseSlot => switch (date.bookBy) {
      final by? => l10n.datesRowChooseBy(byWhen(by, now, l10n)),
      null => l10n.datesRowChoose,
    },
    DateStep.waitForOther => l10n.datesRowWaitForOther(name),
    DateStep.confirmSlot => l10n.datesRowConfirm(name),
    DateStep.pay => l10n.datesRowPay,
    DateStep.waitForPayment => l10n.datesRowWaitForPayment(name),
    DateStep.noSlotsYet =>
      date.onHold ? l10n.datesRowHeld : l10n.datesRowNoSlots,
    DateStep.booked =>
      start == null ? l10n.datesRowBooked : dayTime(start, l10n),
    DateStep.today =>
      start == null
          ? l10n.datesRowToday
          : l10n.datesRowTodayAt(formatTime(start)),
    DateStep.feedbackDue => l10n.datesRowFeedback,
    DateStep.completed =>
      start == null
          ? l10n.datesRowCompleted
          : l10n.datesRowMetOn(formatDate(start)),
    DateStep.noShow => _missedLine(date, l10n),
    DateStep.cancelled => switch (date.cancelledBy) {
      CancelledBy.lapsed => l10n.datesRowLapsed,
      CancelledBy.closed => l10n.datesRowClosed,
      _ => l10n.datesRowCancelled,
    },
    DateStep.unknown => l10n.datesRowUnknown,
  };
}

/// The café's picture, or null to show its name instead.
ImageProvider? venueImage(Venue venue) => switch (venue.photoUrl) {
  final url? when url.isNotEmpty => CachedNetworkImageProvider(url),
  _ => null,
};

/// "Corner Cafe, Kothrud".
String venueLine(Venue venue) =>
    venue.area.isEmpty ? venue.name : '${venue.name}, ${venue.area}';
