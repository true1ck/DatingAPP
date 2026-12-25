import 'package:mila/domain/config.dart';
import 'package:mila/domain/json.dart';

export 'package:mila/domain/config.dart' show VerificationProvider;

enum VerificationStatus implements Wire {
  none,
  pending,
  passed,
  failed,
  expired,
  unknown;

  @override
  String get wire => name;
}

enum VerificationStep implements Wire {
  start,
  selfie,
  digilocker,
  call,
  checking,
  done,
  unknown;

  @override
  String get wire => name;
}

enum VerificationFailure implements Wire {
  liveness('liveness'),
  faceMismatch('face_mismatch'),
  document('document'),
  name_('name'),
  underage('underage'),
  provider('provider'),
  other('other');

  new(this.wire);

  @override
  final String wire;
}

/// What the member shares through DigiLocker.
enum IdDocument implements Wire {
  aadhaar('aadhaar'),
  drivingLicence('driving_licence');

  new(this.wire);

  @override
  final String wire;
}

/// `verification-start`.
final class VerificationSession {
  new fromJson(Json json)
    : this._(json, asJsonOrNull(json['sdk_config']) ?? const {});

  new _(Json json, Json config)
    : provider = wire(
        VerificationProvider.values,
        json['provider'],
        VerificationProvider.unknown,
      ),
      sessionToken = json['session_token'] as String? ?? '',
      ref = config['ref'] as String? ?? '',
      steps = asStrings(config['steps']),
      callWindow = config['call_window'] as String?,
      digilockerUrl = config['digilocker_url'] as String?,
      returnUrl = config['return_url'] as String?,
      document = wireOrNull(IdDocument.values, config['document']),
      sandbox = config['sandbox'] == true;

  final VerificationProvider provider;
  final String sessionToken;
  final String ref;
  final List<String> steps;
  final String? callWindow;
  final String? digilockerUrl;
  final String? returnUrl;

  /// The record the DigiLocker link asks for.
  final IdDocument? document;
  final bool sandbox;
}

/// `get_verification`.
final class VerificationState {
  new fromJson(Json json)
    : status = wire(
        VerificationStatus.values,
        json['status'],
        VerificationStatus.unknown,
      ),
      provider = wireOrNull(VerificationProvider.values, json['provider']),
      _step = wire(
        VerificationStep.values,
        json['step'],
        VerificationStep.unknown,
      ),
      attemptsToday = asIntOrNull(json['attempts_today']) ?? 0,
      attemptsLeft = asIntOrNull(json['attempts_left']) ?? 0,
      failureReason = json['failure_reason'] == null
          ? null
          : wire(
              VerificationFailure.values,
              json['failure_reason'],
              VerificationFailure.other,
            ),
      callWindow = json['call_window'] as String?,
      startedAt = asTimeOrNull(json['started_at']);

  final VerificationStatus status;
  final VerificationProvider? provider;
  final VerificationStep _step;

  /// Whether the last check did not pass, or ran out.
  bool get didNotPass =>
      status == VerificationStatus.failed ||
      status == VerificationStatus.expired;

  /// A check that did not pass is never one that is done: another is taken.
  /// Someone under age is offered none.
  VerificationStep get step =>
      didNotPass &&
          _step == VerificationStep.done &&
          failureReason != VerificationFailure.underage
      ? VerificationStep.start
      : _step;
  final int attemptsToday;
  final int attemptsLeft;
  final VerificationFailure? failureReason;
  final String? callWindow;
  final DateTime? startedAt;
}
