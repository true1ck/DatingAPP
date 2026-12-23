/// This week's introductions.
library;

import 'package:go_router/go_router.dart';
import 'package:mila/app/links.dart';
import 'package:mila/core/placeholder.dart';

/// The first tab.
List<RouteBase> introsRoutes() => [
  GoRoute(
    path: '/intros',
    builder: (context, state) =>
        PlaceholderScreen(title: (l10n) => l10n.introsTitle),
    routes: [
      GoRoute(
        path: ':introId',
        parentNavigatorKey: rootNavigatorKey,
        builder: (context, state) =>
            PlaceholderScreen(title: (l10n) => l10n.introsProfileTitle),
        routes: [
          GoRoute(
            path: 'yes',
            parentNavigatorKey: rootNavigatorKey,
            pageBuilder: (context, state) => SheetRoutePage<void>(
              key: state.pageKey,
              child: PlaceholderSheet(title: (l10n) => l10n.introsYesTitle),
            ),
          ),
          GoRoute(
            path: 'pass',
            parentNavigatorKey: rootNavigatorKey,
            pageBuilder: (context, state) => SheetRoutePage<void>(
              key: state.pageKey,
              child: PlaceholderSheet(title: (l10n) => l10n.introsPassTitle),
            ),
          ),
        ],
      ),
    ],
  ),
];
