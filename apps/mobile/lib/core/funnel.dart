/// Signing up, as it is counted and remembered: the steps, for those who agree
/// to analytics, and where someone came from, for the waiting list. What has
/// to last over a restart is kept on the device.
library;

import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:mila/core/analytics.dart';
import 'package:mila/core/clock.dart';
import 'package:mila/core/kept.dart';
import 'package:mila/core/logger.dart';
import 'package:mila/core/platform/platform.dart';
import 'package:mila/domain/enums.dart';
import 'package:mila/domain/join.dart';
import 'package:mila/domain/json.dart';
import 'package:mila/domain/verification.dart';

/// The same rules as `sign_up_source` in the database.
final _tag = RegExp(r'^[a-z0-9_.-]{1,32}$');
final _code = RegExp(r'^[A-Za-z0-9-]{3,32}$');

/// What a link says of where someone came from: its tag (`?src=`), and the
/// invite or partner code it carries.
({String? source, String? code}) originOfLink(Uri uri) {
  final query = uri.queryParameters;
  final tag = (query['src'] ?? query['utm_source'])?.trim().toLowerCase();
  // In `mila://p/CODE` the first part is parsed as the host.
  final path = [
    if (uri.scheme == 'mila' && uri.host.isNotEmpty) uri.host,
    ...uri.pathSegments,
  ];
  final code = switch (path) {
    [..., 'i' || 'p' || 'e', final code] => code,
    _ => query['code'],
  };
  return (
    source: tag != null && _tag.hasMatch(tag) ? tag : null,
    code: code != null && _code.hasMatch(code) ? code : null,
  );
}

final funnelProvider = Provider<Funnel>(
  (ref) => Funnel(
    ref.watch(analyticsProvider),
    ref.watch(secureStoreProvider),
    ref.watch(clockProvider),
  ),
);

final class Funnel {
  new(this._analytics, this._store, this._now);

  static const _originKey = 'signup_origin';
  static const _interviewKey = 'funnel_interview';
  static const _checkKey = 'funnel_check';

  final Analytics _analytics;
  final SecureStore _store;
  final DateTime Function() _now;

  Future<void> _last = Future.value();

  /// One at a time, so that two reads of the same thing count it once.
  Future<void> _next(Future<void> Function() step) => _last = _last
      .then((_) => step())
      .catchError((Object error) => logError('funnel', error));

  /// A sign-in code was accepted.
  void signedIn() => _analytics.hold(AnalyticsEvent.otpVerified);

  void codeRedeemed(RedeemResult result) {
    if (result.alreadyMember) return;
    _analytics.hold(AnalyticsEvent.codeRedeemed, {
      'kind': result.kind?.wire,
      'partner_id': result.partnerId,
    });
  }

  void waitlistJoined(String city, Gender gender) {
    _analytics.hold(AnalyticsEvent.waitlistJoined, {
      'city': city,
      'gender': gender.wire,
    });
    // It has been said where this place came from.
    unawaited(_next(() => _store.delete(_originKey)));
  }

  /// Keeps what a link or a typed code says, over signing in.
  Future<void> cameFrom({String? source, String? code}) => _next(() async {
    if (source == null && code == null) return;
    final kept = await _read(_originKey, const Duration(days: 7));
    _write(_originKey, {
      'source': source ?? kept?['source'],
      'code': code ?? kept?['code'],
    });
  });

  Future<({String? source, String? code})> origin() async {
    await _last;
    final kept = await _read(_originKey, const Duration(days: 7));
    return (source: kept?['source'] as String?, code: kept?['code'] as String?);
  }

  /// The first answer of the interview starts its clock.
  Future<void> interviewAnswered(String userId) => _next(() async {
    final kept = await _read(_interviewKey);
    if (kept?['user'] == userId) return;
    _write(_interviewKey, {
      'user': userId,
      'started': _now().toUtc().toIso8601String(),
    });
  });

  Future<void> interviewCompleted(String userId) => _next(() async {
    final kept = await _read(_interviewKey);
    final started = kept?['user'] == userId
        ? asTimeOrNull(kept?['started'])
        : null;
    // Not known on a phone the interview was not begun on.
    _analytics.hold(AnalyticsEvent.interviewCompleted, {
      'minutes_taken': started == null
          ? null
          : _now().difference(started).inMinutes,
    });
    await _store.delete(_interviewKey);
  });

  /// What the identity check screen reads. Each check is counted once, when its
  /// result is first seen. Nothing is said of one refused for age: that
  /// account is removed.
  Future<void> checkRead(String userId, VerificationState state) => _next(
    () async {
      final result = switch (state.status) {
        VerificationStatus.passed => 'passed',
        VerificationStatus.failed => 'failed',
        _ => null,
      };
      if (result == null && state.status != VerificationStatus.pending) return;
      if (state.failureReason == VerificationFailure.underage) return;
      final check = state.startedAt?.toUtc().toIso8601String();
      final kept = await _read(_checkKey);
      final same = kept?['user'] == userId && kept?['check'] == check;
      if (same && (result == null || kept?['counted'] == true)) return;
      if (result != null) {
        _analytics.hold(AnalyticsEvent.verificationCompleted, {
          'result': result,
          'attempt': state.attemptsToday,
        });
      }
      _write(_checkKey, {
        'user': userId,
        'check': check,
        'attempt': state.attemptsToday,
        'counted': result != null,
      });
    },
  );

  /// The member is past the check: counted now if it passed while the check
  /// screen was not there to see, as after a call with the app closed.
  Future<void> pastCheck(String userId) => _next(() async {
    final kept = await _read(_checkKey);
    if (kept == null || kept['user'] != userId || kept['counted'] == true) {
      return;
    }
    _analytics.hold(AnalyticsEvent.verificationCompleted, {
      'result': 'passed',
      'attempt': kept['attempt'],
    });
    _write(_checkKey, {...kept, 'counted': true});
  });

  /// Nothing of a member stays on the device once they are signed out.
  Future<void> forget() => _next(() async {
    for (final key in const [_originKey, _interviewKey, _checkKey]) {
      await _store.delete(key);
    }
  });

  Future<Json?> _read(
    String key, [
    Duration keepFor = const Duration(days: 30),
  ]) async {
    final value = await _store.read(key);
    return keptEntry({key: ?value}, key, now: _now(), keep: keepFor);
  }

  void _write(String key, Json value) => keep(_store, key, value, now: _now());
}
