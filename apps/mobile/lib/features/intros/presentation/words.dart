/// Words and pictures shared by the introduction screens.
library;

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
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

String passReasonLabel(PassReason reason, AppLocalizations l10n) =>
    switch (reason) {
      PassReason.attraction => l10n.introsReasonAttraction,
      PassReason.distance => l10n.introsReasonDistance,
      PassReason.values_ => l10n.introsReasonValues,
      PassReason.timing => l10n.introsReasonTiming,
      PassReason.other => l10n.introsReasonOther,
      PassReason.preferNot => l10n.introsReasonPreferNot,
    };
