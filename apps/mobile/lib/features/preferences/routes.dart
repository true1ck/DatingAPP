/// What matters, as musts and nice-to-haves.
library;

import 'package:go_router/go_router.dart';
import 'package:mila/app/links.dart';
import 'package:mila/core/placeholder.dart';

List<RouteBase> preferencesRoutes() => [
  GoRoute(
    path: '/onboarding/preferences',
    builder: (context, state) =>
        PlaceholderScreen(title: (l10n) => l10n.preferencesTitle),
  ),
];

/// Under `/you`.
List<RouteBase> preferencesYouRoutes() => [
  GoRoute(
    path: 'preferences',
    parentNavigatorKey: rootNavigatorKey,
    builder: (context, state) =>
        PlaceholderScreen(title: (l10n) => l10n.preferencesTitle),
  ),
];
