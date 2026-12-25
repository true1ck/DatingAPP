import 'package:mila/domain/json.dart';

enum OnboardingState implements Wire {
  newAccount('new'),
  phoneVerified('phone_verified'),
  idVerified('id_verified'),
  interviewDone('interview_done'),
  profileSubmitted('profile_submitted'),
  approved('approved'),
  rejected('rejected'),
  active('active'),
  paused('paused'),
  banned('banned'),
  deleted('deleted'),
  unknown('unknown');

  new(this.wire);

  @override
  final String wire;

  /// Approved members, whether or not matching is running for them.
  bool get isMember => this == approved || this == active || this == paused;

  /// The identity check has been passed.
  bool get isPastCheck =>
      isMember ||
      this == idVerified ||
      this == interviewDone ||
      this == profileSubmitted ||
      this == rejected;
}

/// `get_onboarding()`, the router's only source.
final class Onboarding {
  const new({
    required this.state,
    required this.nextRoute,
    this.missing = const [],
    this.hardDeleteOn,
    this.erasing = false,
  });

  factory fromJson(Json json) => Onboarding(
    state: wire(OnboardingState.values, json['state'], OnboardingState.unknown),
    nextRoute: json['next_route']! as String,
    missing: asStrings(json['missing']),
    hardDeleteOn: json['hard_delete_on'] as String?,
    erasing: json['erasing'] == true,
  );

  final OnboardingState state;
  final String nextRoute;
  final List<String> missing;

  /// `YYYY-MM-DD`, only for a deleted account inside its 30 days.
  final String? hardDeleteOn;

  /// Its erasure has been ordered: it can't be brought back.
  final bool erasing;

  /// Someone past their identity check who is asked to agree to the notice
  /// again. What keeps them safe stays open meanwhile.
  bool get mustAgreeAgain =>
      nextRoute == '/consent' &&
      state != OnboardingState.newAccount &&
      state != OnboardingState.phoneVerified;

  Json toJson() => {
    'state': state.wire,
    'next_route': nextRoute,
    'missing': missing,
    'hard_delete_on': ?hardDeleteOn,
    'erasing': erasing,
  };
}
