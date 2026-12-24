import 'package:mila/core/errors.dart';
import 'package:mila/l10n/app_localizations.dart';

/// The sentence to show for [error]. A rule's own sentence comes from the
/// server and is safe to show; nothing else the server says ever is.
String errorText(Object error, AppLocalizations l10n) => switch (error) {
  NetworkError() => l10n.coreErrorNetwork,
  SignedOutError() => l10n.coreErrorSignedOut,
  ServerError() => l10n.coreErrorServer,
  RuleError(:final code, :final message) => switch (code) {
    'otp_expired' => l10n.coreErrorWrongCode,
    'sms_failed' => l10n.coreErrorSmsFailed,
    'invalid_value' || 'protected_field' => l10n.coreErrorInvalidValue,
    'not_allowed' || 'not_found' || 'duplicate' => l10n.coreErrorNotAllowed,
    'too_large' => l10n.coreErrorTooLarge,
    _ when message.isNotEmpty => message,
    'rate_limited' => l10n.coreErrorRateLimited,
    'code_cooldown' => l10n.coreErrorCodeCooldown,
    _ => l10n.coreErrorGeneric,
  },
  _ => l10n.coreErrorGeneric,
};
