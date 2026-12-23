/// Events, tickets and picks.
library;

import 'package:go_router/go_router.dart';
import 'package:mila/app/links.dart';
import 'package:mila/core/placeholder.dart';

/// The third tab.
List<RouteBase> eventsRoutes() => [
  GoRoute(
    path: '/events',
    builder: (context, state) =>
        PlaceholderScreen(title: (l10n) => l10n.eventsTitle),
    routes: [
      GoRoute(
        path: ':eventId',
        builder: (context, state) =>
            PlaceholderScreen(title: (l10n) => l10n.eventsDetailTitle),
        routes: [
          GoRoute(
            path: 'ticket',
            parentNavigatorKey: rootNavigatorKey,
            builder: (context, state) =>
                PlaceholderScreen(title: (l10n) => l10n.eventsTicketTitle),
          ),
          GoRoute(
            path: 'picks',
            parentNavigatorKey: rootNavigatorKey,
            builder: (context, state) =>
                PlaceholderScreen(title: (l10n) => l10n.eventsPicksTitle),
          ),
        ],
      ),
    ],
  ),
];
