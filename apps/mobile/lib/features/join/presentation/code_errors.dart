import 'package:mila/core/error_text.dart';
import 'package:mila/core/errors.dart';
import 'package:mila/l10n/app_localizations.dart';

/// What went wrong with an invite code, in the app's own words.
String codeErrorText(Object error, AppLocalizations l10n) => switch (error) {
  RuleError(code: 'code_invalid') => l10n.joinCodeUnknown,
  RuleError(code: 'code_used') => l10n.joinCodeUsed,
  RuleError(code: 'code_expired') => l10n.joinCodeExpired,
  RuleError(code: 'city_closed') => l10n.joinCodeCityClosed,
  _ => errorText(error, l10n),
};
