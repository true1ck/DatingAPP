/// Puts the feature route lists together. No screens live here.
library;

import 'package:flutter/scheduler.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:mila/app/history.dart';
import 'package:mila/app/links.dart';
import 'package:mila/app/redirect.dart';
import 'package:mila/app/shell.dart';
import 'package:mila/core/config.dart';
import 'package:mila/core/env.dart';
import 'package:mila/core/platform/platform.dart';
import 'package:mila/core/platform/popups.dart';
import 'package:mila/core/session.dart';
import 'package:mila/features/auth/routes.dart';
import 'package:mila/features/basics/routes.dart';
import 'package:mila/features/chat/routes.dart';
import 'package:mila/features/consent/routes.dart';
import 'package:mila/features/date_day/routes.dart';
import 'package:mila/features/dates/routes.dart';
import 'package:mila/features/events/routes.dart';
import 'package:mila/features/feedback/routes.dart';
import 'package:mila/features/interview/routes.dart';
import 'package:mila/features/intros/routes.dart';
import 'package:mila/features/join/routes.dart';
import 'package:mila/features/payments/routes.dart';
import 'package:mila/features/preferences/routes.dart';
import 'package:mila/features/profile_builder/routes.dart';
import 'package:mila/features/report/routes.dart';
import 'package:mila/features/review/routes.dart';
import 'package:mila/features/system/presentation/loading_screen.dart';
import 'package:mila/features/system/routes.dart';
import 'package:mila/features/verification/routes.dart';
import 'package:mila/features/welcome/routes.dart';
import 'package:mila/features/you/routes.dart';
import 'package:mila/ui/gallery/gallery.dart';

/// A link waiting until the member can be sent there.
final class PendingLink {
  String? location;

  /// Takes what the redirect says is still waiting. Forgetting waits for the
  /// end of the frame: until then the router still reports the old location,
  /// so a second refresh (the settings and the session arriving together) has
  /// to be sent to the link again.
  void keep(String? next) {
    if (next != null || location == null) {
      location = next;
      return;
    }
    final done = location;
    SchedulerBinding.instance
      ..addPostFrameCallback((_) {
        if (location == done) location = null;
      })
      ..ensureVisualUpdate();
  }
}

final pendingLinkProvider = Provider<PendingLink>((ref) => PendingLink());

/// A constant, so that release builds for members leave the gallery out.
const _devBuild =
    String.fromEnvironment('MILA_ENV', defaultValue: 'dev') == 'dev';

/// What the app is built on: the router, keeping Back usable in a browser.
final routerConfigProvider = Provider<RouterConfig<RouteMatchList>>(
  (ref) => historyRouterConfig(
    ref.watch(routerProvider),
    goBack: ref.watch(browserBackProvider),
  ),
);

final routerProvider = Provider<GoRouter>((ref) {
  final changes = ValueNotifier<int>(0);
  final pending = ref.watch(pendingLinkProvider);
  final router = GoRouter(
    navigatorKey: rootNavigatorKey,
    observers: [Popups()],
    refreshListenable: changes,
    redirect: (context, state) {
      final decision = redirect(
        gate: ref.read(appGateProvider),
        session: ref.read(sessionProvider),
        uri: state.uri,
        remembered: pending.location,
      );
      pending.keep(decision.remember);
      return decision.to;
    },
    onException: (context, state, router) => router.go(Paths.root),
    routes: appRoutes(dev: ref.watch(envProvider).isDev),
  );
  ref
    ..listen(appGateProvider, (_, _) => changes.value++)
    ..listen(sessionProvider, (previous, next) {
      if (next is SignedOut && previous != null && previous is! SignedOut) {
        // Signing out leaves nothing to come back to.
        pending.location = null;
        router.go(Paths.welcome);
      } else {
        changes.value++;
      }
    })
    ..onDispose(() {
      router.dispose();
      changes.dispose();
    });
  return router;
});

List<RouteBase> appRoutes({required bool dev}) => [
  // Never shown: the redirect always moves on from here.
  GoRoute(path: Paths.root, builder: (context, state) => const LoadingScreen()),
  ...systemRoutes(),
  ...welcomeRoutes(),
  ...joinRoutes(),
  ...consentRoutes(),
  ...safetyRoutes(),
  ...dateDaySafetyRoutes(),
  ...authRoutes(),
  ...verificationRoutes(),
  ...basicsRoutes(),
  ...interviewRoutes(),
  ...preferencesRoutes(),
  ...profileBuilderRoutes(children: basicsEditRoutes()),
  ...reviewRoutes(),
  ...earlyUpdatesRoutes(),
  ...earlyDeleteRoutes(),
  ...earlySupportRoutes(),
  StatefulShellRoute.indexedStack(
    builder: (context, state, shell) =>
        AppShell(shell: shell, location: state.uri.path),
    branches: [
      StatefulShellBranch(routes: introsRoutes()),
      StatefulShellBranch(
        routes: datesRoutes(
          children: [
            ...paymentsDateRoutes(),
            ...chatDateRoutes(),
            ...dateDayDateRoutes(),
            ...feedbackDateRoutes(),
          ],
        ),
      ),
      StatefulShellBranch(routes: eventsRoutes()),
      StatefulShellBranch(
        routes: youRoutes(
          children: [
            ...profileBuilderYouRoutes(children: basicsEditRoutes()),
            ...preferencesYouRoutes(),
            ...interviewYouRoutes(),
          ],
        ),
      ),
    ],
  ),
  ...reportRoutes(),
  // The component gallery, in development builds only.
  if (_devBuild && dev)
    GoRoute(
      path: Paths.gallery,
      builder: (context, state) => const MilaGallery(),
    ),
];
