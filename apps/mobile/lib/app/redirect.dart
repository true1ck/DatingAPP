/// Where the router must be, given what stands in the way, who is signed in and
/// what `get_onboarding` says. Pure, with a table test.
library;

import 'package:mila/app/links.dart';
import 'package:mila/core/config.dart';
import 'package:mila/core/session.dart';
import 'package:mila/domain/onboarding.dart';

/// `to` is null to stay. `remember` is a link to open once it becomes possible;
/// null means nothing is waiting any more.
typedef Redirect = ({String? to, String? remember});

Redirect redirect({
  required AppGate gate,
  required Session session,
  required Uri uri,
  String? remembered,
}) {
  final path = uri.path;
  if (_isAlwaysOpen(path)) return (to: null, remember: remembered);
  // Something to come back to, if this location turns out not to be possible.
  final wanted = _isContent(path) ? uri.toString() : remembered;

  final blockedBy = switch (gate) {
    AppGate.open => null,
    AppGate.loading => Paths.loading,
    AppGate.maintenance => Paths.maintenance,
    AppGate.update => Paths.update,
    AppGate.offline => Paths.offline,
  };
  if (blockedBy != null) {
    // A reload part of the way through signing up comes back to that step.
    final step = session is SignedOut && _isSignUp(path);
    return (
      to: path == blockedBy ? null : blockedBy,
      remember: step ? uri.toString() : wanted,
    );
  }

  if (session is SessionLoading) {
    return (to: path == Paths.loading ? null : Paths.loading, remember: wanted);
  }

  // An event's link is for members; anyone else gets its code, to join with.
  // The list of updates is under You for a member and on its own before that.
  final member = _isMember(session);

  // Someone asked to agree again reaches their safety and their data at
  // addresses of their own, and a member at theirs: a tapped reminder, an old
  // link or a reloaded page is taken to the one that opens.
  final askedAgain = session is SignedIn && session.onboarding.mustAgreeAgain;
  String? moved(Uri at) => askedAgain
      ? _whileAskedAgain(at)
      : member
      ? _onceAgreed(at)
      : null;
  if (moved(uri) case final to?) {
    return (to: to, remember: member ? null : remembered);
  }
  final joining = _isJoining(session);
  if (!member) {
    if (_codeOfEventLink(uri) case final code?) {
      return (to: Paths.joinWith(code), remember: remembered);
    }
  }
  if (joining && path == Paths.updates) {
    return (
      to: Paths.earlyUpdates,
      remember: remembered == Paths.updates ? null : remembered,
    );
  }
  var kept = remembered;
  if (kept != null) kept = moved(Uri.parse(kept)) ?? kept;
  if (kept != null && !member) {
    if (_codeOfEventLink(Uri.parse(kept)) case final code?) {
      kept = Paths.joinWith(code);
    } else if (joining && kept == Paths.updates) {
      kept = Paths.earlyUpdates;
    }
  }

  if (kept != null && _allowed(session, Uri.parse(kept))) {
    return (to: kept == uri.toString() ? null : kept, remember: null);
  }

  // Membership is the last step: a link that is not possible now never will be.
  if (_allowed(session, uri)) {
    return (to: null, remember: member ? null : kept);
  }

  // A member's preferences live under You.
  if (path == Paths.preferences && member) {
    return (to: Paths.myPreferences, remember: null);
  }
  final home = _home(session);
  return (to: home == path ? null : home, remember: member ? null : wanted);
}

/// Legal pages, and the component gallery that only development builds have.
bool _isAlwaysOpen(String path) =>
    path.startsWith('/legal/') || path == Paths.gallery;

bool _isContent(String path) =>
    path.startsWith('/e/') ||
    const [
      Paths.join,
      Paths.intros,
      Paths.dates,
      Paths.events,
      Paths.you,
      Paths.safety,
      '/account',
    ].any((root) => path == root || path.startsWith('$root/'));

/// Where a safety screen lives for someone asked to agree again, or null.
String? _whileAskedAgain(Uri uri) => switch (uri.pathSegments) {
  ['dates', final id, 'today'] => Paths.safetyDate(id),
  ['you', 'privacy'] => Paths.earlyData,
  ['you', 'privacy', 'delete'] => Paths.earlyDelete,
  ['you', 'help'] => Paths.safety,
  // Writing to Mila and reading the answers, as before joining.
  ['you', 'help', ...final rest] => Uri(
    path: ['/account', ...rest].join('/'),
    query: uri.hasQuery ? uri.query : null,
  ).toString(),
  _ => null,
};

/// A member's own screen for an address from before they were one, or from
/// while they were asked to agree again.
String? _onceAgreed(Uri uri) => switch (uri.pathSegments) {
  ['safety'] => Paths.help,
  ['safety', 'date', final id] => Paths.today(id),
  ['account', 'data'] => Paths.privacy,
  ['account', 'delete'] => Paths.deleteAccount,
  ['updates'] => Paths.updates,
  ['account', 'contact' || 'messages', ...] => Uri(
    path: [Paths.help, ...uri.pathSegments.skip(1)].join('/'),
    query: uri.hasQuery ? uri.query : null,
  ).toString(),
  _ => null,
};

/// The safety screens, and the report sheet they open.
bool _isSafety(String path) =>
    path == Paths.safety ||
    path.startsWith('${Paths.safety}/') ||
    path == '/report';

/// Writing to Mila before membership.
bool _isEarlySupport(String path) =>
    path == Paths.earlyContact ||
    path == Paths.earlyMessages ||
    path.startsWith('${Paths.earlyMessages}/');

bool _isSignUp(String path) =>
    path == Paths.consent || path == Paths.phone || path == Paths.otp;

String? _codeOfEventLink(Uri uri) => switch (uri.pathSegments) {
  ['e', final code] => code,
  _ => null,
};

bool _isMember(Session session) =>
    session is SignedIn && session.onboarding.nextRoute == Paths.intros;

/// Signed in and on the way to joining: there can be news (a missed call, a
/// decision), and the server answers. Not for a closed or outdated session.
bool _isJoining(Session session) =>
    session is SignedIn &&
    !_isMember(session) &&
    !const {
      Paths.blocked,
      Paths.restore,
      Paths.update,
    }.contains(_target(session));

/// Where the member belongs when the current path is not possible.
String _home(Session session) => switch (session) {
  SignedOut() => Paths.welcome,
  SessionLoading() => Paths.loading,
  SignedIn() => _target(session),
};

/// `next_route`, with the basics screen filled in.
String _target(SignedIn session) {
  final onboarding = session.onboarding;
  final next = onboarding.nextRoute;
  if (onboarding.state == OnboardingState.banned) return Paths.blocked;
  // `get_onboarding` may not name the basics screens; the profile row does.
  if (onboarding.state == OnboardingState.idVerified &&
      session.basicsStep != null) {
    return Paths.basics(session.basicsStep!);
  }
  if (next == '/onboarding/basics') return Paths.basics(1);
  // A route this build does not know: the app is out of date.
  return _rank(next) == null && !_resting.contains(next) ? Paths.update : next;
}

const Set<String> _resting = {Paths.intros, Paths.blocked, Paths.restore};

/// The order of the steps to membership. Null for any other path.
int? _rank(String path) {
  final segments = Uri.parse(path).pathSegments;
  return switch (segments) {
    ['welcome'] || ['auth', 'phone' || 'otp'] => 0,
    ['consent'] => 1,
    ['join'] => 2,
    ['onboarding', 'verify', ...] => 3,
    ['onboarding', 'basics', _] => 4,
    ['onboarding', 'interview', _] => 5,
    ['onboarding', 'written', _] => 6,
    ['onboarding', 'preferences'] => 7,
    ['onboarding', 'profile', ...] || ['onboarding', 'preview'] => 8,
    ['onboarding', 'review'] => 9,
    _ => null,
  };
}

/// Steps from this rank on can be gone back to; the ones before are done with.
const _firstRevisitable = 4;

/// Ranks whose screens are numbered, where a later number is ahead.
const _numbered = {4, 5, 6};

int _step(String path) => int.tryParse(Uri.parse(path).pathSegments.last) ?? 0;

bool _allowed(Session session, Uri uri) {
  final path = uri.path;
  switch (session) {
    case SessionLoading():
      return path == Paths.loading;
    case SignedOut():
      return path == Paths.welcome ||
          path == Paths.join ||
          path == Paths.consent ||
          path == Paths.phone ||
          path == Paths.otp;
    case SignedIn(:final onboarding):
      if (onboarding.mustAgreeAgain && _isSafety(path)) return true;
      final target = _target(session);
      if (target == Paths.intros) {
        return path == '/report' ||
            _codeOfEventLink(uri) != null ||
            const [
              Paths.intros,
              Paths.dates,
              Paths.events,
              Paths.you,
            ].any((root) => path == root || path.startsWith('$root/'));
      }
      if (path == target) return true;
      if (path == Paths.earlyUpdates ||
          path == Paths.earlyDelete ||
          path == Paths.earlyData ||
          _isEarlySupport(path)) {
        return _isJoining(session);
      }
      // While a profile is being reviewed the server refuses edits.
      if (onboarding.state == OnboardingState.profileSubmitted) {
        return path == Paths.preview;
      }
      final rank = _rank(path);
      final targetRank = _rank(target);
      if (rank == null || targetRank == null) return false;
      if (rank == targetRank) {
        // Every screen of the current section, but no running ahead in it.
        return _numbered.contains(rank)
            ? _step(path) <= _step(target)
            : rank > 0;
      }
      return rank >= _firstRevisitable && rank < targetRank;
  }
}
