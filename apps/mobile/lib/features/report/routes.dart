/// Reporting and blocking, reached only by path.
library;

import 'package:go_router/go_router.dart';
import 'package:mila/app/links.dart';
import 'package:mila/core/placeholder.dart';

/// `/report?type=&id=&user=`.
List<RouteBase> reportRoutes() => [
  GoRoute(
    path: '/report',
    parentNavigatorKey: rootNavigatorKey,
    pageBuilder: (context, state) => SheetRoutePage<void>(
      key: state.pageKey,
      child: PlaceholderSheet(title: (l10n) => l10n.reportTitle),
    ),
  ),
];
