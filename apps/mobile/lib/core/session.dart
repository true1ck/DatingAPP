/// Who is signed in and where onboarding says they are. `get_onboarding` is
/// the router's only source.
library;

import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:mila/core/analytics.dart';
import 'package:mila/core/cache.dart';
import 'package:mila/core/clock.dart';
import 'package:mila/core/errors.dart';
import 'package:mila/core/funnel.dart';
import 'package:mila/core/kept.dart';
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
  const new({this.ended = false, this.underAge});

  /// The session ran out or was ended elsewhere: the member did not choose
  /// this, and is told.
  final bool ended;

  /// The youngest age taken, when the account was refused as under it.
  final int? underAge;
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
  /// Long enough to read the terms and the text message, and no longer: the
  /// next person on the same phone starts afresh.
  static const _keptFor = Duration(minutes: 30);

  @override
  PendingSignup build() {
    final kept = keptEntry(
      ref.read(keptProvider),
      pendingSignupKey,
      now: ref.read(clockProvider)(),
      keep: _keptFor,
    );
    if (kept == null) return const PendingSignup();
    return PendingSignup(
      noticeVersion: kept['notice'] as String?,
      purposes: {
        for (final name in asStrings(kept['purposes']))
          ?wireOrNull(ConsentPurpose.values, name),
      },
      code: kept['code'] as String?,
    );
  }

  void agree(String noticeVersion, Set<ConsentPurpose> purposes) => _set(
    PendingSignup(
      noticeVersion: noticeVersion,
      purposes: purposes,
      code: state.code,
    ),
  );

  void code(String? code) => _set(
    PendingSignup(
      noticeVersion: state.noticeVersion,
      purposes: state.purposes,
      code: code,
    ),
  );

  void clear({bool keepCode = false}) =>
      _set(PendingSignup(code: keepCode ? state.code : null));

  void _set(PendingSignup next) {
    state = next;
    final empty = next.noticeVersion == null && next.code == null;
    keep(
      ref.read(secureStoreProvider),
      pendingSignupKey,
      empty
          ? null
          : {
              'notice': next.noticeVersion,
              'purposes': [for (final purpose in next.purposes) purpose.wire],
              'code': next.code,
            },
      now: ref.read(clockProvider)(),
    );
  }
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

extension HeldForNotice on Session {
  /// Asked to agree to the notice again: the server refuses most reads.
  bool get heldForNotice => switch (this) {
    SignedIn(:final onboarding) => onboarding.mustAgreeAgain,
    _ => false,
  };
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
  Future<void>? _leaving;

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

  /// [ended] when the server, not the member, has ended the session.
  Future<void> signOut({bool ended = false, int? underAge}) =>
      _leaving ??= _leave(ended: ended, underAge: underAge).whenComplete(() {
        _leaving = null;
      });

  Future<void> _leave({required bool ended, int? underAge}) async {
    // Asked while the sign-in still names the account, even one erased.
    final age = underAge ?? (ended ? await _underAge() : null);
    // The token must go while the session can still call the server.
    await ref.read(deviceRegistrarProvider).unregister();
    final auth = ref.read(authRepositoryProvider);
    await _forget(ended: ended, underAge: age);
    try {
      await auth.signOut();
    } on AppError catch (error) {
      // The session is removed from this device either way.
      logError('sign out', error);
    }
  }

  Future<int?> _underAge() async {
    try {
      return await ref.read(onboardingRepositoryProvider).underAgeRefusal();
    } on AppError catch (error) {
      logError('refusal', error);
      return null;
    }
  }

  void _onUser(String? userId) {
    if (userId == null) {
      // A sign-out from here has set the state already.
      if (state is! SignedOut) unawaited(_forget(ended: true));
    } else if (userId != state.userId) {
      // Signed in now, with a code; a session from before is read in build().
      if (state is SignedOut) ref.read(funnelProvider).signedIn();
      state = SessionLoading(userId);
      unawaited(_load(userId));
    }
  }

  void _onError(AppError error) {
    // What a session on its way out can no longer do is no news.
    if (state.userId == null || _leaving != null) return;
    if (error is SignedOutError) {
      unawaited(signOut(ended: true));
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
    // The code was used: there is nothing left to come back to.
    keep(
      ref.read(secureStoreProvider),
      sentCodeKey,
      null,
      now: ref.read(clockProvider)(),
    );
    await _applyPendingSignup();
    try {
      await _read(userId);
    } on AppError catch (error) {
      if (state is SessionLoading && state.userId == userId) {
        state = SessionLoading(userId, error: error);
      }
    }
  }

  /// Records what was agreed and typed before signing in. A code entered by
  /// someone who has not agreed yet waits for [redeemPendingCode].
  Future<void> _applyPendingSignup() async {
    final pending = ref.read(pendingSignupProvider);
    final version = pending.noticeVersion;
    if (version == null) {
      await redeemPendingCode();
      return;
    }
    try {
      await ref
          .read(consentRepositoryProvider)
          .accept(noticeVersion: version, purposes: pending.purposes);
    } on AppError catch (error) {
      // `next_route` brings the member back to whatever is still missing.
      ref.read(signupErrorProvider.notifier).report(error);
      ref
          .read(pendingSignupProvider.notifier)
          .clear(keepCode: error is NetworkError);
      return;
    }
    ref.read(pendingSignupProvider.notifier).clear(keepCode: true);
    await redeemPendingCode();
  }

  /// Also after agreeing on a later screen.
  Future<void> redeemPendingCode() async {
    final code = ref.read(pendingSignupProvider).code;
    if (code == null) return;
    final funnel = ref.read(funnelProvider);
    unawaited(funnel.cameFrom(code: code));
    try {
      final redeemed = await ref.read(joinRepositoryProvider).redeemCode(code);
      funnel.codeRedeemed(redeemed);
      ref.read(signupErrorProvider.notifier).report(null);
      ref.read(pendingSignupProvider.notifier).clear();
    } on AppError catch (error) {
      final waits = error is RuleError && error.code == 'consent_required';
      if (!waits) ref.read(signupErrorProvider.notifier).report(error);
      ref
          .read(pendingSignupProvider.notifier)
          .clear(keepCode: waits || error is NetworkError);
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
    // Nothing of the account is left, or it is closed: it may have been
    // refused as under age, which is then what there is to say.
    if (onboarding.state == OnboardingState.deleted ||
        onboarding.nextRoute == '/auth/phone') {
      final age = await _underAge();
      if (age != null) {
        await signOut(ended: true, underAge: age);
        return;
      }
    }
    var basicsStep = null as int?;
    if (onboarding.state == OnboardingState.idVerified) {
      final me = await ref.read(profileRepositoryProvider).me();
      basicsStep = me.firstMissingBasicsStep;
    }
    // A newer read, a sign-out or another member has overtaken this one.
    if (read != _reads || state.userId != userId) return;
    state = SignedIn(userId, onboarding, basicsStep: basicsStep);
    if (onboarding.state.isPastCheck) {
      unawaited(ref.read(funnelProvider).pastCheck(userId));
    }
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
  Future<void> _forget({required bool ended, int? underAge}) async {
    _reads++;
    // The first word on why stands, unless there is more to say.
    if (state is! SignedOut || underAge != null) {
      state = SignedOut(ended: ended, underAge: underAge);
    }
    ref.read(pendingSignupProvider.notifier).clear();
    ref.read(analyticsProvider).stop();
    await _clearDevice();
  }

  Future<void> _clearDevice() async {
    ref.read(badgesProvider.notifier).reset();
    for (final step in [
      ref.read(offlineCacheProvider).wipe,
      ref.read(photoUrlsProvider).clear,
      ref.read(funnelProvider).forget,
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
