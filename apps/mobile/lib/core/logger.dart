import 'dart:developer' as developer;

// UUIDs are left alone: a digit run touching a letter or hyphen is not a phone.
final _phone = RegExp(r'(?<![\w-])\+?\d(?:[ -]?\d){9,14}(?![\w-])');
// Covers email addresses and UPI ids.
final _address = RegExp(r'[\w.+-]+@[\w-]+(?:\.[\w-]+)*');

/// Removes phone numbers, email addresses and UPI ids from [input].
///
/// Names and message text can't be recognised by pattern, so never pass them to
/// the logger in the first place; log ids instead.
String redact(String input) =>
    input.replaceAll(_address, '[address]').replaceAll(_phone, '[phone]');

void logInfo(String message) =>
    developer.log(redact(message), name: 'mila', level: 800);

void logError(String message, Object error, [StackTrace? stackTrace]) =>
    developer.log(
      redact(message),
      name: 'mila',
      level: 1000,
      error: redact(error.toString()),
      stackTrace: stackTrace,
    );
