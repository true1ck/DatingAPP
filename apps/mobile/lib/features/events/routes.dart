/// Events, tickets and picks.
library;

import 'package:flutter/widgets.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart' show MaterialPage;
import 'package:mila/app/links.dart';
import 'package:mila/features/events/presentation/event_link_screen.dart';
import 'package:mila/features/events/presentation/event_screens.dart';
import 'package:mila/features/events/presentation/picks_screen.dart';
import 'package:mila/features/events/presentation/ticket_screen.dart';
import 'package:mila/ui/mila_ui.dart';

/// Beside the list there is nothing to slide in from.
Page<void> _page(BuildContext context, GoRouterState state, Widget child) =>
    MilaWindow.of(context).twoPane
    ? NoTransitionPage(key: state.pageKey, child: child)
    : MaterialPage(key: state.pageKey, child: child);

/// The third tab.
List<RouteBase> eventsRoutes() => [
  GoRoute(
    path: '/events',
    builder: (context, state) => const EventsScreen(),
    routes: [
      GoRoute(
        path: ':eventId',
        pageBuilder: (context, state) => _page(
          context,
          state,
          EventScreen(state.pathParameters['eventId']!),
        ),
        routes: [
          GoRoute(
            path: 'ticket',
            parentNavigatorKey: rootNavigatorKey,
            builder: (context, state) =>
                TicketScreen(state.pathParameters['eventId']!),
          ),
          GoRoute(
            path: 'picks',
            parentNavigatorKey: rootNavigatorKey,
            builder: (context, state) =>
                PicksScreen(state.pathParameters['eventId']!),
          ),
        ],
      ),
    ],
  ),
  // An event's link: in this tab from the start, so that the tabs are not
  // built twice on the way to the event.
  GoRoute(
    path: '/e/:code',
    builder: (context, state) => EventLinkScreen(state.pathParameters['code']!),
  ),
];
