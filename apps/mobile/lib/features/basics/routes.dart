/// The basic facts: name, who to meet, area and intent.
library;

import 'package:go_router/go_router.dart';
import 'package:mila/app/links.dart';
import 'package:mila/features/basics/presentation/basics_screen.dart';

int _step(GoRouterState state) =>
    int.tryParse(state.pathParameters['step'] ?? '') ?? 1;

List<RouteBase> basicsRoutes() => [
  GoRoute(
    path: '/onboarding/basics/:step',
    builder: (context, state) => BasicsScreen(step: _step(state)),
  ),
];

/// Children of `/you/edit`.
List<RouteBase> basicsEditRoutes() => [
  GoRoute(
    path: 'basics/:step',
    parentNavigatorKey: rootNavigatorKey,
    builder: (context, state) =>
        BasicsScreen(step: _step(state), editing: true),
  ),
];
