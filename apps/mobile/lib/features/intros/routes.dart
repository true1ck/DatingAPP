/// This week's introductions.
library;

import 'package:go_router/go_router.dart';
import 'package:mila/app/links.dart';
import 'package:mila/core/placeholder.dart';
import 'package:mila/l10n/app_localizations.dart';
import 'package:mila/ui/adaptive/sheet_route.dart';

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
            pageBuilder: (context, state) => SheetPage<void>(
              key: state.pageKey,
              closeLabel: AppLocalizations.of(context).coreClose,
              child: PlaceholderSheet(title: (l10n) => l10n.introsYesTitle),
            ),
          ),
          GoRoute(
            path: 'pass',
            parentNavigatorKey: rootNavigatorKey,
            pageBuilder: (context, state) => SheetPage<void>(
              key: state.pageKey,
              closeLabel: AppLocalizations.of(context).coreClose,
              child: PlaceholderSheet(title: (l10n) => l10n.introsPassTitle),
            ),
          ),
        ],
      ),
    ],
  ),
];
