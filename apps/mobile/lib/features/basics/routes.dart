/// The basics the server needs before the interview.
library;

import 'package:go_router/go_router.dart';
import 'package:mila/app/links.dart';
import 'package:mila/core/placeholder.dart';

List<RouteBase> basicsRoutes() => [
  GoRoute(
    path: '/onboarding/basics/:step',
    builder: (context, state) =>
        PlaceholderScreen(title: (l10n) => l10n.basicsTitle),
  ),
];

/// Under `/you/edit`.
List<RouteBase> basicsEditRoutes() => [
  GoRoute(
    path: 'basics/:step',
    parentNavigatorKey: rootNavigatorKey,
    builder: (context, state) =>
        PlaceholderScreen(title: (l10n) => l10n.basicsTitle),
  ),
];
