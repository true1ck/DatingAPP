/// Dates to book, upcoming and past.
library;

import 'package:flutter/widgets.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart' show MaterialPage;
import 'package:mila/app/links.dart';
import 'package:mila/features/dates/presentation/cancel_sheet.dart';
import 'package:mila/features/dates/presentation/date_screens.dart';
import 'package:mila/l10n/app_localizations.dart';
import 'package:mila/ui/mila_ui.dart';

/// Beside the list there is nothing to slide in from.
Page<void> _page(BuildContext context, GoRouterState state, Widget child) =>
    MilaWindow.of(context).twoPane
    ? NoTransitionPage(key: state.pageKey, child: child)
    : MaterialPage(key: state.pageKey, child: child);

/// The second tab. [children] are other features' routes under one date.
List<RouteBase> datesRoutes({required List<RouteBase> children}) => [
  GoRoute(
    path: '/dates',
    builder: (context, state) => const DatesScreen(),
    routes: [
      GoRoute(
        path: 'book/:introId',
        pageBuilder: (context, state) =>
            _page(context, state, BookScreen(state.pathParameters['introId']!)),
      ),
      GoRoute(
        path: ':dateId',
        pageBuilder: (context, state) =>
            _page(context, state, DateScreen(state.pathParameters['dateId']!)),
        routes: [
          GoRoute(
            path: 'cancel',
            parentNavigatorKey: rootNavigatorKey,
            pageBuilder: (context, state) => SheetPage<void>(
              key: state.pageKey,
              closeLabel: AppLocalizations.of(context).coreClose,
              child: CancelSheet(state.pathParameters['dateId']!),
            ),
          ),
          ...children,
        ],
      ),
    ],
  ),
];
