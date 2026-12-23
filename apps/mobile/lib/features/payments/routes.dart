/// Paying for a date.
library;

import 'package:go_router/go_router.dart';
import 'package:mila/app/links.dart';
import 'package:mila/core/placeholder.dart';

/// Under `/dates/:dateId`.
List<RouteBase> paymentsDateRoutes() => [
  GoRoute(
    path: 'pay',
    parentNavigatorKey: rootNavigatorKey,
    pageBuilder: (context, state) => SheetRoutePage<void>(
      key: state.pageKey,
      child: PlaceholderSheet(title: (l10n) => l10n.paymentsTitle),
    ),
  ),
];
