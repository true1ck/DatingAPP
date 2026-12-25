/// What happens around the screens: links, pushes, reminders and coming back to
/// the app.
library;

import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mila/app/links.dart';
import 'package:mila/app/router.dart';
import 'package:mila/core/analytics.dart';
import 'package:mila/core/config.dart';
import 'package:mila/core/env.dart';
import 'package:mila/core/errors.dart';
import 'package:mila/core/logger.dart';
import 'package:mila/core/notifications.dart';
import 'package:mila/core/platform/platform.dart';
import 'package:mila/core/session.dart';
import 'package:mila/core/stale.dart';
import 'package:mila/data/providers.dart';
import 'package:mila/features/chat/application/outbox.dart';
import 'package:mila/l10n/app_localizations.dart';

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

  @override
  void initState() {
    super.initState();
    _lifecycle = AppLifecycleListener(onResume: _resumed);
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
          .init((route) => _go(locationForNotification(route)))
          .catchError(failed),
    );
    ref.listenManual(sessionProvider, _sessionChanged, fireImmediately: true);
  }

  @override
  void dispose() {
    _lifecycle.dispose();
    for (final subscription in _subscriptions) {
      unawaited(subscription.cancel());
    }
    super.dispose();
  }

  void _go(String location) => ref.read(routerProvider).go(location);

  static bool _isMember(Session? session) =>
      session is SignedIn && session.onboarding.state.isMember;

  void _sessionChanged(Session? previous, Session next) {
    // Providers can't be changed while widgets are being built.
    scheduleMicrotask(() {
      if (!mounted) return;
      if (next is SignedIn &&
          (previous is! SignedIn || previous.userId != next.userId)) {
        unawaited(ref.read(deviceRegistrarProvider).register());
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
      if (!mounted || !agreed) return;
      analytics
        ..start(userId)
        ..track(AnalyticsEvent.appOpened, {'source': 'launch'});
    } on AppError catch (error) {
      logError('analytics consent', error);
    }
  }

  Future<void> _refreshSession() async {
    try {
      await ref.read(sessionProvider.notifier).refresh();
    } on AppError catch (error) {
      logError('onboarding refresh', error);
    }
  }

  Future<void> _resumed() async {
    await ref.read(configProvider.notifier).refresh();
    if (!mounted) return;
    await _refreshSession();
    if (!mounted) return;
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
    if (location != null) _go(location);
  }

  Future<void> _openPush(PushMessage message) async {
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
