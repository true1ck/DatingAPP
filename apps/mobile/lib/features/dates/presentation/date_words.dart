/// How a date's times, state and places are put into words and pictures.
library;

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/painting.dart';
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

/// A time is still being chosen, held or paid for.
bool isChoosing(DateCard date) => switch (date.step) {
  DateStep.chooseSlot ||
  DateStep.waitForOther ||
  DateStep.confirmSlot ||
  DateStep.pay ||
  DateStep.waitForPayment ||
  DateStep.noSlotsYet => true,
  _ => false,
};

/// Nobody booked in time. It reads kinder than a cancellation.
bool isLapsed(DateCard date) =>
    date.step == DateStep.cancelled && date.cancelledBy == CancelledBy.lapsed;

/// On, or about to be.
bool isOn(DateCard date) =>
    date.step == DateStep.booked || date.step == DateStep.today;

/// The next thing about a date, for a row in the list.
String stepLine(DateCard date, DateTime now, AppLocalizations l10n) {
  final name = date.other.firstName;
  final start = date.slot?.startsAt;
  return switch (date.step) {
    DateStep.chooseSlot => switch (date.bookBy) {
      final by? => l10n.datesRowChooseBy(byWhen(by, now, l10n)),
      null => l10n.datesRowChoose,
    },
    DateStep.waitForOther => l10n.datesRowWaitForOther(name),
    DateStep.confirmSlot => l10n.datesRowConfirm(name),
    DateStep.pay => l10n.datesRowPay,
    DateStep.waitForPayment => l10n.datesRowWaitForPayment(name),
    DateStep.noSlotsYet => l10n.datesRowNoSlots,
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
    DateStep.noShow => l10n.datesRowNoShow,
    DateStep.cancelled =>
      isLapsed(date) ? l10n.datesRowLapsed : l10n.datesRowCancelled,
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
