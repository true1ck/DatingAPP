/// The notice and its switches.
library;

import 'package:go_router/go_router.dart';
import 'package:mila/core/placeholder.dart';

List<RouteBase> consentRoutes() => [
  GoRoute(
    path: '/consent',
    builder: (context, state) =>
        PlaceholderScreen(title: (l10n) => l10n.consentTitle),
  ),
];
