/// Dates to book, upcoming and past.
library;

import 'package:go_router/go_router.dart';
import 'package:mila/app/links.dart';
import 'package:mila/core/placeholder.dart';

/// The second tab. [children] are other features' routes under one date.
List<RouteBase> datesRoutes({required List<RouteBase> children}) => [
  GoRoute(
    path: '/dates',
    builder: (context, state) =>
        PlaceholderScreen(title: (l10n) => l10n.datesTitle),
    routes: [
      GoRoute(
        path: 'book/:introId',
        builder: (context, state) =>
            PlaceholderScreen(title: (l10n) => l10n.datesBookTitle),
      ),
      GoRoute(
        path: ':dateId',
        builder: (context, state) =>
            PlaceholderScreen(title: (l10n) => l10n.datesDetailTitle),
        routes: [
          GoRoute(
            path: 'cancel',
            parentNavigatorKey: rootNavigatorKey,
            pageBuilder: (context, state) => SheetRoutePage<void>(
              key: state.pageKey,
              child: PlaceholderSheet(title: (l10n) => l10n.datesCancelTitle),
            ),
          ),
          ...children,
        ],
      ),
    ],
  ),
];
