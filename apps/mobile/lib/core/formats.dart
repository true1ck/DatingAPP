/// Times are shown in India time, whatever the phone's zone says. India has no
/// daylight saving, so a fixed offset is enough.
///
/// `en_US` is the default locale because its date data is built into `intl`;
/// others are loaded with the app's localisations.
library;

import 'package:intl/intl.dart';

const _istOffset = Duration(hours: 5, minutes: 30);

/// The wall-clock time in India, as a UTC [DateTime] whose fields read in IST.
DateTime toIst(DateTime instant) => instant.toUtc().add(_istOffset);

/// The instant at which it is this time in India.
DateTime istToUtc(int year, int month, int day, [int hour = 0, int min = 0]) =>
    DateTime.utc(year, month, day, hour, min).subtract(_istOffset);

/// "Thu, 24 Dec".
String formatDay(DateTime instant, [String locale = 'en_US']) =>
    DateFormat('EEE, d MMM', locale).format(toIst(instant));

/// "24 December 2026", for something that is kept.
String formatFullDate(DateTime instant, [String locale = 'en_US']) =>
    DateFormat('d MMMM y', locale).format(toIst(instant));

/// "24 December".
String formatDate(DateTime instant, [String locale = 'en_US']) =>
    DateFormat('d MMMM', locale).format(toIst(instant));

/// "8:00 PM".
String formatTime(DateTime instant, [String locale = 'en_US']) =>
    DateFormat('h:mm a', locale).format(toIst(instant));

/// A `YYYY-MM-DD` value, such as the erase date: "22 January".
String formatPlainDate(String value, [String locale = 'en_US']) =>
    DateFormat('d MMMM', locale).format(DateTime.parse(value));

/// "₹399" or "₹399.50".
String formatPaise(int paise) => NumberFormat.currency(
  locale: 'en_IN',
  symbol: '₹',
  decimalDigits: paise % 100 == 0 ? 0 : 2,
).format(paise / 100);
