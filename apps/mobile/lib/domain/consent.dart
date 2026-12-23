import 'package:mila/domain/json.dart';

enum ConsentPurpose implements Wire {
  coreService('core_service'),
  analytics('analytics'),
  marketing('marketing'),
  research('research');

  new(this.wire);

  @override
  final String wire;
}

/// `get_consents`.
final class ConsentRecord {
  new fromJson(Json json)
    : purpose = wireOrNull(ConsentPurpose.values, json['purpose']),
      granted = json['granted'] == true,
      noticeVersion = json['notice_version'] as String? ?? '',
      at = asTime(json['at']);

  /// Null for a purpose this build doesn't know.
  final ConsentPurpose? purpose;
  final bool granted;
  final String noticeVersion;
  final DateTime at;
}
