import 'package:material_ui/material_ui.dart';
import 'package:mila/core/error_text.dart';
import 'package:mila/core/errors.dart';
import 'package:mila/domain/verification.dart';
import 'package:mila/l10n/app_localizations.dart';

String verificationErrorText(
  Object error,
  AppLocalizations l10n,
) => switch (error) {
  RuleError(code: 'too_many_attempts') => l10n.verificationNoTries,
  RuleError(code: 'verification_unavailable') => l10n.verificationUnavailable,
  RuleError(code: 'no_face') => l10n.verificationNoFace,
  RuleError(code: 'invalid_image' || 'too_large') => l10n.verificationBadPhoto,
  _ => errorText(error, l10n),
};

String failureText(VerificationFailure reason, AppLocalizations l10n) =>
    switch (reason) {
      VerificationFailure.liveness => l10n.verificationFailedLiveness,
      VerificationFailure.faceMismatch => l10n.verificationFailedFace,
      VerificationFailure.document => l10n.verificationFailedDocument,
      VerificationFailure.name_ => l10n.verificationFailedName,
      VerificationFailure.underage => l10n.verificationFailedAge,
      VerificationFailure.provider => l10n.verificationFailedProvider,
      VerificationFailure.other => l10n.verificationFailedOther,
    };

/// `10:00-20:00` as the device writes times, such as "10:00 AM" and
/// "8:00 PM". Null if it isn't in that shape.
(String, String)? callWindow(BuildContext context, String? window) {
  final match = RegExp(r'^(\d{1,2}):(\d{2})-(\d{1,2}):(\d{2})$')
      .firstMatch(window ?? '');
  if (match == null) return null;
  final format = MaterialLocalizations.of(context);
  String time(int from) => format.formatTimeOfDay(
    TimeOfDay(
      hour: int.parse(match.group(from)!),
      minute: int.parse(match.group(from + 1)!),
    ),
  );
  return (time(1), time(3));
}
