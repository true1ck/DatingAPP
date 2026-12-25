/// What happens around the screens: links, pushes, reminders and coming back to
/// the app.
library;

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mila/app/links.dart';
import 'package:mila/app/router.dart';
import 'package:mila/core/analytics.dart';
import 'package:mila/core/clock.dart';
import 'package:mila/core/config.dart';
import 'package:mila/core/env.dart';
import 'package:mila/core/errors.dart';
import 'package:mila/core/funnel.dart';
import 'package:mila/core/logger.dart';
import 'package:mila/core/notifications.dart';
import 'package:mila/core/platform/platform.dart';
import 'package:mila/core/session.dart';
import 'package:mila/core/stale.dart';
import 'package:mila/data/providers.dart';
import 'package:mila/features/chat/application/outbox.dart';
import 'package:mila/l10n/app_localizations.dart';

/// Coming back after this long counts as opening the app again.
const openedAfter = Duration(minutes: 30);

/// How often settings and flags are read again while the app stays open.
const settingsEvery = Duration(minutes: 30);

class AppLifecycle extends ConsumerStatefulWidget {
  const new({required this.messengerKey, required this.child, super.key});

  final GlobalKey<ScaffoldMessengerState> messengerKey;
  final Widget child;

  @override
  ConsumerState<AppLifecycle> createState() => _AppLifecycleState();
}

class _AppLifecycleState extends ConsumerState<AppLifecycle> {
  final _subscriptions = <StreamSubscription<Object?>>[];
  late final AppLifecycleListener _lifecycle;

  /// What brought the app to the front, until that opening is counted: a
  /// tapped notification or a link.
  String? _openedBy;
  DateTime? _hiddenAt;
  bool _counted = false;
  Timer? _settings;

  @override
  void initState() {
    super.initState();
    _lifecycle = AppLifecycleListener(onResume: _resumed, onHide: _hidden);
    _watchSettings();
    // A browser hands the app its first address, not a stream of links.
    if (kIsWeb) _keepOrigin(Uri.base);
    final push = ref.read(pushProvider);
    void failed(Object error) => logError('platform stream', error);
    _subscriptions.addAll([
      ref.read(linkSourceProvider).links.listen(_openLink, onError: failed),
      push.opened.listen(_openPush, onError: failed),
      push.received.listen(_receivedPush, onError: failed),
      push.tokenRefreshes.listen(
        ref.read(deviceRegistrarProvider).register,
        onError: failed,
      ),
    ]);
    unawaited(
      ref
          .read(remindersProvider)
          .init((route) {
            _openedBy = 'push';
            _go(locationForNotification(route));
          })
          .catchError(failed),
    );
    ref.listenManual(sessionProvider, _sessionChanged, fireImmediately: true);
  }

  @override
  void dispose() {
    _lifecycle.dispose();
    _settings?.cancel();
    for (final subscription in _subscriptions) {
      unawaited(subscription.cancel());
    }
    super.dispose();
  }

  void _go(String location) => ref.read(routerProvider).go(location);

  static bool _isMember(Session? session) =>
      session is SignedIn && session.onboarding.state.isMember;

  static bool _asksConsent(Session? session) =>
      session is SignedIn && session.onboarding.nextRoute == Paths.consent;

  void _sessionChanged(Session? previous, Session next) {
    // Providers can't be changed while widgets are being built.
    scheduleMicrotask(() {
      if (!mounted) return;
      if (next is SignedIn &&
          (previous is! SignedIn || previous.userId != next.userId)) {
        unawaited(ref.read(deviceRegistrarProvider).register());
        unawaited(_startAnalytics(next.userId));
      } else if (next is SignedIn &&
          _asksConsent(previous) &&
          !_asksConsent(next)) {
        // Just answered: analytics may be agreed to now.
        unawaited(_startAnalytics(next.userId));
      }
      // What counted as unread while asked to agree again is counted again.
      final agreedAgain =
          (previous?.heldForNotice ?? false) && !next.heldForNotice;
      if (_isMember(next) &&
          (!_isMember(previous) ||
              previous?.userId != next.userId ||
              agreedAgain)) {
        unawaited(ref.read(badgesProvider.notifier).refresh());
        unawaited(ref.read(chatOutboxProvider.notifier).resume());
      }
    });
  }

  /// Only if the member has agreed.
  Future<void> _startAnalytics(String userId) async {
    final analytics = ref.read(analyticsProvider);
    if (!analytics.configured) return;
    try {
      final consents = await ref.read(consentRepositoryProvider).consents();
      final agreed = consents.any(
        (c) => c.purpose == ConsentPurpose.analytics && c.granted,
      );
      if (!mounted) return;
      if (!agreed) {
        analytics.refuse();
        return;
      }
      analytics.start(userId);
      if (!_counted) _countOpening();
    } on AppError catch (error) {
      logError('analytics consent', error);
    }
  }

  void _countOpening() {
    final analytics = ref.read(analyticsProvider);
    // Until someone is counted, what brought the app up is kept: a new member
    // leaves to read their sign-in code before they can be.
    if (!analytics.enabled) return;
    analytics.track(AnalyticsEvent.appOpened, {
      'source': _openedBy ?? 'organic',
    });
    _counted = true;
    _openedBy = null;
  }

  void _watchSettings() {
    _settings ??= Timer.periodic(
      settingsEvery,
      (_) => unawaited(ref.read(configProvider.notifier).refresh()),
    );
  }

  void _hidden() {
    // Nothing is read for an app nobody is looking at; coming back reads.
    _settings?.cancel();
    _settings = null;
    _hiddenAt = ref.read(clockProvider)();
    // What opened it before says nothing about the next time.
    if (_counted) _openedBy = null;
  }

  /// A link's tag and code, for the waiting list.
  void _keepOrigin(Uri uri) {
    final origin = originOfLink(uri);
    if (origin.source != null || origin.code != null) _openedBy = 'link';
    unawaited(
      ref
          .read(funnelProvider)
          .cameFrom(source: origin.source, code: origin.code),
    );
  }

  Future<void> _refreshSession() async {
    try {
      await ref.read(sessionProvider.notifier).refresh();
    } on AppError catch (error) {
      logError('onboarding refresh', error);
    }
  }

  Future<void> _resumed() async {
    _watchSettings();
    final hidden = _hiddenAt;
    _hiddenAt = null;
    await ref.read(configProvider.notifier).refresh();
    if (!mounted) return;
    await _refreshSession();
    if (!mounted) return;
    // By now a tapped notification or a link that brought it back has arrived.
    if (hidden != null &&
        (_openedBy != null ||
            ref.read(clockProvider)().difference(hidden) >= openedAfter)) {
      _countOpening();
    }
    if (_isMember(ref.read(sessionProvider))) {
      unawaited(ref.read(chatOutboxProvider.notifier).resume());
      await ref.read(badgesProvider.notifier).refresh();
    }
  }

  void _openLink(Uri uri) {
    final location = locationForLink(
      uri,
      linkHost: ref.read(envProvider).linkHost,
    );
    if (location == null) return;
    // Coming back from the ID check is a step of signing up, not an opening.
    if (location != Paths.verify) _openedBy = 'link';
    _keepOrigin(uri);
    _go(location);
  }

  Future<void> _openPush(PushMessage message) async {
    _openedBy = 'push';
    final id = message.notificationId;
    if (id != null) unawaited(_markRead(id));
    if (onboardingPushKinds.contains(message.kind)) {
      // Onboarding has moved; let the redirect decide where that is.
      await _refreshSession();
      if (mounted) _go(Paths.root);
      return;
    }
    _readAgain(message);
    _go(locationForNotification(message.route));
  }

  /// Events and the account's standing have no live feed: a push about one is
  /// how a screen already open learns that it changed.
  void _readAgain(PushMessage message) {
    if (accountPushKinds.contains(message.kind) ||
        (message.route?.startsWith('${Paths.events}/') ?? false)) {
      ref.read(listsStaleProvider.notifier).mark();
    }
  }

  Future<void> _markRead(String id) async {
    try {
      await ref.read(accountRepositoryProvider).markNotificationsRead([id]);
    } on AppError catch (error) {
      logError('mark notification read', error);
    }
  }

  Future<void> _receivedPush(PushMessage message) async {
    if (onboardingPushKinds.contains(message.kind)) await _refreshSession();
    if (!mounted) return;
    _readAgain(message);
    if (_isMember(ref.read(sessionProvider))) {
      unawaited(ref.read(badgesProvider.notifier).refresh());
    }
    final location = locationForNotification(message.route);
    final current = ref
        .read(routerProvider)
        .routerDelegate
        .currentConfiguration
        .uri
        .path;
    // The screen it is about is already open.
    if (current == location || message.title.isEmpty) return;
    final messenger = widget.messengerKey.currentState;
    final context = widget.messengerKey.currentContext;
    if (messenger == null || context == null || !context.mounted) return;
    messenger.showSnackBar(
      SnackBar(
        content: Text(
          message.body.isEmpty
              ? message.title
              : '${message.title}\n${message.body}',
        ),
        action: SnackBarAction(
          label: AppLocalizations.of(context).appOpen,
          onPressed: () => _go(location),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
