/// Who is signed in and where onboarding says they are. `get_onboarding` is
/// the router's only source.
library;

import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:mila/core/analytics.dart';
import 'package:mila/core/cache.dart';
import 'package:mila/core/errors.dart';
import 'package:mila/core/logger.dart';
import 'package:mila/core/notifications.dart';
import 'package:mila/core/photo_urls.dart';
import 'package:mila/core/platform/platform.dart';
import 'package:mila/core/rpc.dart';
import 'package:mila/data/providers.dart';
import 'package:mila/domain/json.dart';

sealed class Session {
  const new();

  String? get userId => null;
}

final class SignedOut extends Session {
  const new();
}

/// Signed in, but onboarding is not known yet.
final class SessionLoading extends Session {
  const new(this.userId, {this.error});

  @override
  final String userId;

  /// Set when the last attempt failed and nothing was remembered.
  final AppError? error;
}

final class SignedIn extends Session {
  const new(
    this.userId,
    this.onboarding, {
    this.basicsStep,
    this.stale = false,
  });

  @override
  final String userId;
  final Onboarding onboarding;

  /// The first empty required basics screen, while the state is `id_verified`.
  final int? basicsStep;

  /// From memory; the server has not answered this run yet.
  final bool stale;
}

/// What was agreed and typed before signing in, applied right after.
final class PendingSignup {
  const new({this.noticeVersion, this.purposes = const {}, this.code});

  final String? noticeVersion;
  final Set<ConsentPurpose> purposes;
  final String? code;
}

final pendingSignupProvider =
    NotifierProvider<PendingSignupNotifier, PendingSignup>(
      PendingSignupNotifier.new,
    );

class PendingSignupNotifier extends Notifier<PendingSignup> {
  @override
  PendingSignup build() => const PendingSignup();

  void agree(String noticeVersion, Set<ConsentPurpose> purposes) =>
      state = PendingSignup(
        noticeVersion: noticeVersion,
        purposes: purposes,
        code: state.code,
      );

  void code(String? code) => state = PendingSignup(
    noticeVersion: state.noticeVersion,
    purposes: state.purposes,
    code: code,
  );

  void clear({bool keepCode = false}) =>
      state = PendingSignup(code: keepCode ? state.code : null);
}

/// Why the consent or code from before sign-in could not be recorded, for the
/// next screen to show.
final signupErrorProvider = NotifierProvider<SignupErrorNotifier, AppError?>(
  SignupErrorNotifier.new,
);

class SignupErrorNotifier extends Notifier<AppError?> {
  @override
  AppError? build() => null;

  // ignore: use_setters_to_change_properties, reads as an event at the caller.
  void report(AppError? error) => state = error;
}

final sessionProvider = NotifierProvider<SessionNotifier, Session>(
  SessionNotifier.new,
);

class SessionNotifier extends Notifier<Session> {
  static const _cacheKey = 'onboarding';

  // Errors after which the server's idea of where we are has changed.
  static const _movedOn = {
    'account_closed',
    'consent_required',
    'notice_outdated',
    'wrong_step',
    'under_review',
    'not_admitted',
  };

  int _reads = 0;
  bool _reloading = false;

  @override
  Session build() {
    final auth = ref.watch(authRepositoryProvider);
    final users = auth.userChanges().listen(_onUser);
    final errors = ref.watch(errorBusProvider).errors.listen(_onError);
    ref.onDispose(() {
      unawaited(users.cancel());
      unawaited(errors.cancel());
    });
    final userId = auth.currentUserId;
    if (userId == null) return const SignedOut();
    scheduleMicrotask(() => _load(userId));
    return SessionLoading(userId);
  }

  /// Reads onboarding again. Call after anything that moves it on, and wait
  /// for it before navigating. Throws `AppError` if it can't be read.
  Future<void> refresh() async {
    final userId = state.userId;
    if (userId != null) await _read(userId);
  }

  /// After [SessionLoading] with an error.
  Future<void> retry() async {
    final userId = state.userId;
    if (userId == null) return;
    state = SessionLoading(userId);
    await _load(userId);
  }

  Future<void> signOut() async {
    // The token must go while the session can still call the server.
    await ref.read(deviceRegistrarProvider).unregister();
    final auth = ref.read(authRepositoryProvider);
    await _forget();
    try {
      await auth.signOut();
    } on AppError catch (error) {
      // The session is removed from this device either way.
      logError('sign out', error);
    }
  }

  void _onUser(String? userId) {
    if (userId == null) {
      if (state is! SignedOut) unawaited(_forget());
    } else if (userId != state.userId) {
      state = SessionLoading(userId);
      unawaited(_load(userId));
    }
  }

  void _onError(AppError error) {
    if (state.userId == null) return;
    if (error is SignedOutError) {
      unawaited(signOut());
    } else if (error is RuleError &&
        _movedOn.contains(error.code) &&
        !_reloading) {
      _reloading = true;
      unawaited(
        refresh()
            .catchError((Object e) => logError('onboarding reload', e))
            .whenComplete(() => _reloading = false),
      );
    }
  }

  Future<void> _load(String userId) async {
    try {
      final cache = ref.read(offlineCacheProvider);
      await cache.bindUser(userId);
      final saved = await cache.get(_cacheKey);
      if (saved != null && state.userId == userId) {
        final json = asJson(saved);
        state = SignedIn(
          userId,
          Onboarding.fromJson(json),
          basicsStep: asIntOrNull(json['basics_step']),
          stale: true,
        );
      }
    } on Exception catch (error) {
      // The app works without its memory.
      logError('onboarding cache', error);
    }
    await _applyPendingSignup();
    try {
      await _read(userId);
    } on AppError catch (error) {
      if (state is SessionLoading && state.userId == userId) {
        state = SessionLoading(userId, error: error);
      }
    }
  }

  Future<void> _applyPendingSignup() async {
    final pending = ref.read(pendingSignupProvider);
    final version = pending.noticeVersion;
    final code = pending.code;
    if (version == null && code == null) return;
    try {
      if (version != null) {
        await ref
            .read(consentRepositoryProvider)
            .accept(noticeVersion: version, purposes: pending.purposes);
      }
      if (code != null) {
        await ref.read(joinRepositoryProvider).redeemCode(code);
      }
      ref.read(signupErrorProvider.notifier).report(null);
      ref.read(pendingSignupProvider.notifier).clear();
    } on AppError catch (error) {
      // `next_route` brings the member back to whatever is still missing.
      ref.read(signupErrorProvider.notifier).report(error);
      ref
          .read(pendingSignupProvider.notifier)
          .clear(keepCode: error is NetworkError);
    }
  }

  Future<void> _read(String userId) async {
    final read = ++_reads;
    final onboarding = await ref
        .read(onboardingRepositoryProvider)
        .onboarding();
    if (onboarding.state == OnboardingState.deleted &&
        onboarding.nextRoute == '/welcome') {
      await signOut();
      return;
    }
    var basicsStep = null as int?;
    if (onboarding.state == OnboardingState.idVerified) {
      final me = await ref.read(profileRepositoryProvider).me();
      basicsStep = me.firstMissingBasicsStep;
    }
    // A newer read, a sign-out or another member has overtaken this one.
    if (read != _reads || state.userId != userId) return;
    state = SignedIn(userId, onboarding, basicsStep: basicsStep);
    final cache = ref.read(offlineCacheProvider);
    // Nothing of a closed account stays on the device.
    if (onboarding.state
        case OnboardingState.banned || OnboardingState.deleted) {
      await _clearDevice();
      await cache.bindUser(userId);
    }
    await cache.put(_cacheKey, {
      ...onboarding.toJson(),
      'basics_step': basicsStep,
    });
  }

  /// Removes everything kept for the member on this device.
  Future<void> _forget() async {
    _reads++;
    state = const SignedOut();
    ref.read(pendingSignupProvider.notifier).clear();
    ref.read(analyticsProvider).stop();
    await _clearDevice();
  }

  Future<void> _clearDevice() async {
    ref.read(badgesProvider.notifier).reset();
    for (final step in [
      ref.read(offlineCacheProvider).wipe,
      ref.read(photoUrlsProvider).clear,
      () => ref.read(remindersProvider).replaceAll(const []),
    ]) {
      try {
        await step();
      } on Exception catch (error) {
        logError('clearing after sign out', error);
      }
    }
  }
}
