/// Selfie and ID check.
library;

import 'package:go_router/go_router.dart';
import 'package:mila/app/links.dart';
import 'package:mila/core/placeholder.dart';

List<RouteBase> verificationRoutes() => [
  GoRoute(
    path: '/onboarding/verify',
    builder: (context, state) =>
        PlaceholderScreen(title: (l10n) => l10n.verificationTitle),
    routes: [
      GoRoute(
        path: 'selfie',
        parentNavigatorKey: rootNavigatorKey,
        builder: (context, state) =>
            PlaceholderScreen(title: (l10n) => l10n.verificationSelfieTitle),
      ),
    ],
  ),
];
