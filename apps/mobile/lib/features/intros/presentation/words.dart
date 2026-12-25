/// Words and pictures shared by the introduction screens.
library;

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:mila/app/links.dart';
import 'package:mila/core/formats.dart';
import 'package:mila/core/photo_urls.dart';
import 'package:mila/data/providers.dart';
import 'package:mila/l10n/app_localizations.dart';

/// A picture the member may see, once it can be shown.
ImageProvider? pictureOf(WidgetRef ref, Picture? picture) {
  final path = picture?.path;
  if (path == null || picture!.locked) return null;
  return ref.watch(photoProvider((path: path, small: false))).value;
}

/// "Sat, 8:00 PM", in India time.
String dayAndTime(DateTime instant, AppLocalizations l10n) => l10n.introsWhen(
  DateFormat('EEE', l10n.localeName).format(toIst(instant)),
  formatTime(instant),
);

/// "Thursday, 8 PM." for the next drop.
String nextDropDate(DateTime instant, AppLocalizations l10n) {
  final ist = toIst(instant);
  return l10n.introsNextDate(
    DateFormat('EEEE', l10n.localeName).format(ist),
    DateFormat(ist.minute == 0 ? 'h a' : 'h:mm a', l10n.localeName).format(ist),
  );
}

/// Whole calendar days in India from [now] to [then].
int daysUntil(DateTime then, DateTime now) {
  DateTime day(DateTime instant) {
    final ist = toIst(instant);
    return DateTime.utc(ist.year, ist.month, ist.day);
  }

  final days = day(then).difference(day(now)).inDays;
  return days < 0 ? 0 : days;
}

/// Where a mutual yes stands. [date] is null until it has been read.
String matchLine(DateCard? date, AppLocalizations l10n) => switch (date?.step) {
  DateStep.booked || DateStep.today => l10n.introsStatusBooked,
  // It has happened: no longer "booked".
  DateStep.feedbackDue when date?.missed?.state == MissedState.asked =>
    l10n.introsStatusAsked(date!.other.firstName),
  DateStep.feedbackDue => l10n.introsStatusFeedback,
  DateStep.cancelled => l10n.introsStatusCancelled,
  DateStep.completed ||
  DateStep.noShow when date?.meetAgain ?? false => l10n.introsStatusMeetAgain,
  DateStep.completed || DateStep.noShow => l10n.introsStatusMet,
  DateStep.confirmSlot => l10n.introsStatusConfirm,
  DateStep.waitForOther => l10n.introsStatusWaitForOther,
  DateStep.pay => l10n.introsStatusPay,
  DateStep.waitForPayment => l10n.introsStatusWaitForPayment,
  DateStep.chooseSlot when date?.released != null =>
    l10n.introsStatusPickAnother,
  _ => l10n.introsStatusMutual,
};

/// What to do about a mutual yes.
String matchAction(DateCard? date, AppLocalizations l10n) =>
    switch (date?.step) {
      null || DateStep.chooseSlot => l10n.introsPickTime,
      DateStep.confirmSlot => l10n.introsConfirmTime,
      DateStep.pay => l10n.introsPay,
      DateStep.feedbackDue when date?.missed?.state == MissedState.asked =>
        l10n.introsGiveSide,
      DateStep.feedbackDue => l10n.introsGiveFeedback,
      _ => l10n.introsSeeDate,
    };

/// Where that leads: arranging by introduction, the rest by date.
String matchPath(String introId, DateCard? date) => switch (date) {
  null => Paths.book(introId),
  _ when date.isBeingArranged => Paths.book(introId),
  _ when date.step == DateStep.feedbackDue => Paths.feedback(date.dateId),
  _ => Paths.date(date.dateId),
};

/// A name as a button can carry it: its first word, and null when even that
/// is long enough to be broken across lines there.
String? buttonName(String firstName) {
  final first = firstName.trim().split(RegExp(r'\s+')).first;
  return first.isEmpty || first.length > 12 ? null : first;
}

String passReasonLabel(PassReason reason, AppLocalizations l10n) =>
    switch (reason) {
      PassReason.attraction => l10n.introsReasonAttraction,
      PassReason.distance => l10n.introsReasonDistance,
      PassReason.values_ => l10n.introsReasonValues,
      PassReason.timing => l10n.introsReasonTiming,
      PassReason.other => l10n.introsReasonOther,
      PassReason.preferNot => l10n.introsReasonPreferNot,
    };
