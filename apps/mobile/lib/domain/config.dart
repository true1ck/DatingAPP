import 'package:mila/domain/json.dart';

enum VerificationProvider implements Wire {
  manual,
  cashfree,
  sandbox,
  unknown;

  @override
  String get wire => name;
}

final class Contact {
  const new({required this.name, required this.email});

  factory fromJson(Object? value) {
    final json = asJsonOrNull(value) ?? const {};
    return Contact(
      name: json['name'] as String? ?? '',
      email: json['email'] as String? ?? '',
    );
  }

  final String name;
  final String email;
}

/// What the privacy notice says that the host and the settings decide, so that
/// no build states where the data is or who handles it in words of its own.
final class DataHandling {
  new fromJson(Json json)
    : hosting = json['hosting'] as String? ?? '',
      identity = json['identity'] as String? ?? '',
      photo = json['photo'] as String? ?? '',
      others = asStrings(json['others']),
      deleteDays = asInt(json['delete_days']),
      inactiveMonths = asInt(json['inactive_months']);

  /// Where the data is kept and who checks identities and photos, as the host
  /// names them. Empty until it does.
  final String hosting;
  final String identity;
  final String photo;

  /// Whole sentences about everyone else the server is set up to use.
  final List<String> others;
  final int deleteDays;
  final int inactiveMonths;
}

/// `get_public_config()`.
final class PublicConfig {
  new fromJson(Json json)
    : raw = json,
      maintenance = json['maintenance'] == true,
      maintenanceMessage = json['maintenance_message'] as String?,
      minAppVersionIos = _platform(json['min_app_version'], 'ios'),
      minAppVersionAndroid = _platform(json['min_app_version'], 'android'),
      storeUrlIos = _platform(json['store_url'], 'ios'),
      storeUrlAndroid = _platform(json['store_url'], 'android'),
      minJoinAge = asIntOrNull(json['min_join_age']) ?? 21,
      consentNoticeVersion = json['consent_notice_version'] as String? ?? '',
      noticeWordsVersion =
          json['notice_words_version'] as String? ??
          json['consent_notice_version'] as String? ??
          '',
      dataHandling = switch (asJsonOrNull(json['data_handling'])) {
        final data? => DataHandling.fromJson(data),
        null => null,
      },
      dropWeekday = asIntOrNull(json['drop_weekday']) ?? 4,
      dropTime = json['drop_time'] as String? ?? '20:00',
      introWindowHours = asIntOrNull(json['intro_window_hours']) ?? 48,
      noteMaxChars = asIntOrNull(json['note_max_chars']) ?? 140,
      datePassEnabled = asJsonOrNull(json['date_pass'])?['enabled'] == true,
      datePassPricePaise =
          asIntOrNull(asJsonOrNull(json['date_pass'])?['price_paise']) ?? 0,
      verificationMode = wire(
        VerificationProvider.values,
        json['verification_mode'],
        VerificationProvider.unknown,
      ),
      siteUrl = json['site_url'] as String? ?? '',
      supportEmail = json['support_email'] as String? ?? '',
      privacyContact = Contact.fromJson(json['privacy_contact']),
      grievanceOfficer = Contact.fromJson(json['grievance_officer']),
      emergencyNumber = json['emergency_number'] as String? ?? '112',
      safetyPhone = switch (json['safety_phone']) {
        final String phone when phone.isNotEmpty => phone,
        _ => null,
      };

  static String? _platform(Object? value, String platform) =>
      asJsonOrNull(value)?[platform] as String?;

  /// Kept so the last answer can be cached as it arrived.
  final Json raw;

  final bool maintenance;
  final String? maintenanceMessage;
  final String? minAppVersionIos;
  final String? minAppVersionAndroid;
  final String? storeUrlIos;
  final String? storeUrlAndroid;
  final int minJoinAge;

  /// What is recorded as agreed to. It moves whenever members are asked again.
  final String consentNoticeVersion;

  /// The words a build must have to show the notice.
  final String noticeWordsVersion;

  /// Null only for a server that does not say.
  final DataHandling? dataHandling;

  /// ISO weekday, 1 = Monday.
  final int dropWeekday;

  /// `HH:mm`, India time.
  final String dropTime;
  final int introWindowHours;
  final int noteMaxChars;
  final bool datePassEnabled;
  final int datePassPricePaise;
  final VerificationProvider verificationMode;
  final String siteUrl;
  final String supportEmail;
  final Contact privacyContact;
  final Contact grievanceOfficer;
  final String emergencyNumber;

  /// Our own safety line, once there is one.
  final String? safetyPhone;
}

final class City {
  new fromJson(Json json)
    : code = json['code']! as String,
      name = json['name']! as String,
      timezone = json['timezone'] as String? ?? 'Asia/Kolkata',
      isOpen = json['is_open'] == true,
      weeklyMatchingOpen = json['weekly_matching_open'] == true;

  final String code;
  final String name;
  final String timezone;
  final bool isOpen;
  final bool weeklyMatchingOpen;
}
