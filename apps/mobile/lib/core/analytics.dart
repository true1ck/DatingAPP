/// Product events. Nothing is sent before the member agrees
/// to analytics, and only listed properties with id-like values ever are, so
/// names and message text cannot get in.
///
/// Events go to PostHog's capture endpoint directly: no SDK, no autocapture,
/// no session replay.
library;

import 'dart:async';
import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:http/http.dart' as http;
import 'package:mila/core/clock.dart';
import 'package:mila/core/env.dart';
import 'package:mila/core/logger.dart';

enum AnalyticsEvent {
  appOpened('app_opened', {'source'}),
  codeRedeemed('code_redeemed', {'kind', 'partner_id'}),
  waitlistJoined('waitlist_joined', {'city', 'gender'}),
  otpVerified('otp_verified', {}),
  verificationCompleted('verification_completed', {'result', 'attempt'}),
  interviewCompleted('interview_completed', {'minutes_taken'}),
  profileSubmitted('profile_submitted', {'photo_count'}),
  profileReviewed('profile_reviewed', {'decision'}),
  dropOpened('drop_opened', {'intro_count', 'minutes_after_drop'}),
  profileViewed('profile_viewed', {'intro_id', 'scroll_depth'}),
  introAnswered('intro_answered', {
    'kind',
    'target_type',
    'has_note',
    'pass_reason',
    'hours_to_answer',
  }),
  introMutual('intro_mutual', {'intro_id', 'source'}),
  slotPicked('slot_picked', {'is_first_picker'}),
  paymentStarted('payment_started', {'amount_paise', 'method'}),
  paymentSucceeded('payment_succeeded', {'amount_paise', 'method'}),
  paymentFailed('payment_failed', {'amount_paise', 'method'}),
  dateCancelled('date_cancelled', {'by', 'hours_before', 'refund'}),
  checkinAnswered('checkin_answered', {'answer', 'minutes_late'}),
  feedbackSubmitted('feedback_submitted', {'meet_again', 'felt_safe'}),
  reportFiled('report_filed', {'category', 'context_type'}),
  eventRsvped('event_rsvped', {'event_id', 'partner_id'}),
  eventCheckedIn('event_checked_in', {'event_id', 'partner_id'}),
  eventPicksSubmitted('event_picks_submitted', {'event_id', 'partner_id'}),
  paused('paused', {'reason'}),
  unpaused('unpaused', {'reason'}),
  accountDeleted('account_deleted', {'reason'});

  new(this.wire, this.properties);

  final String wire;
  final Set<String> properties;
}

/// Ids, enum values and numbers only: nothing with a space in it.
final _plainValue = RegExp(r'^[A-Za-z0-9_.:-]{1,64}$');

Map<String, Object> allowedProperties(
  AnalyticsEvent event,
  Map<String, Object?> properties,
) => {
  for (final entry in properties.entries)
    if (event.properties.contains(entry.key))
      if (entry.value case final Object value
          when value is bool ||
              value is num ||
              (value is String && _plainValue.hasMatch(value)))
        entry.key: value,
};

typedef AnalyticsSender = Future<void> Function(Map<String, Object> payload);

final class Analytics {
  new(this._send, this._now);

  /// Null when the build has no analytics settings.
  final AnalyticsSender? _send;
  final DateTime Function() _now;
  String? _userId;

  /// Whether the member has said no; null until their answer is known.
  bool? _agreed;

  /// Steps of signing up, taken before the answer had been read.
  final _held = <(AnalyticsEvent, Map<String, Object?>)>[];

  bool get configured => _send != null;
  bool get enabled => _userId != null;

  /// Only after the member has agreed.
  void start(String userId) {
    if (!configured) return;
    _userId = userId;
    _agreed = true;
    final held = [..._held];
    _held.clear();
    for (final (event, properties) in held) {
      track(event, properties);
    }
  }

  /// The member has not agreed, or has withdrawn: nothing held is ever sent.
  void refuse() {
    _userId = null;
    _agreed = false;
    _held.clear();
  }

  /// On sign-out: nothing is known of who comes next.
  void stop() {
    _userId = null;
    _agreed = null;
    _held.clear();
  }

  /// For a step of signing up, which can come before the member's answer has
  /// been read: kept until it is, then sent or dropped.
  void hold(
    AnalyticsEvent event, [
    Map<String, Object?> properties = const {},
  ]) {
    if (_agreed != null) {
      track(event, properties);
    } else if (configured && _held.length < 20) {
      _held.add((event, properties));
    }
  }

  void track(
    AnalyticsEvent event, [
    Map<String, Object?> properties = const {},
  ]) {
    final userId = _userId;
    final send = _send;
    if (userId == null || send == null) return;
    unawaited(
      send({
        'event': event.wire,
        'distinct_id': userId,
        'timestamp': _now().toUtc().toIso8601String(),
        'properties': allowedProperties(event, properties),
      }).catchError((Object error) => logError('analytics', error)),
    );
  }
}

AnalyticsSender posthogSender(Env env, http.Client client) => (payload) async {
  await client
      .post(
        Uri.parse(env.posthogHost).resolve('/capture/'),
        headers: const {'Content-Type': 'application/json'},
        body: jsonEncode({'api_key': env.posthogKey, ...payload}),
      )
      .timeout(const Duration(seconds: 10));
};

final analyticsProvider = Provider<Analytics>((ref) {
  final env = ref.watch(envProvider);
  final client = http.Client();
  ref.onDispose(client.close);
  return Analytics(
    env.hasPosthog ? posthogSender(env, client) : null,
    ref.watch(clockProvider),
  );
});
