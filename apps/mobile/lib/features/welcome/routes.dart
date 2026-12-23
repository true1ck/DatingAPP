/// The first screen when signed out.
library;

import 'package:go_router/go_router.dart';
import 'package:mila/core/placeholder.dart';

List<RouteBase> welcomeRoutes() => [
  GoRoute(
    path: '/welcome',
    builder: (context, state) =>
        PlaceholderScreen(title: (l10n) => l10n.welcomeTitle),
  ),
];
