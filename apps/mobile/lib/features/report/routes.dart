/// Reporting and blocking, reached only by path.
library;

import 'package:go_router/go_router.dart';
import 'package:mila/app/links.dart';
import 'package:mila/core/placeholder.dart';
import 'package:mila/l10n/app_localizations.dart';
import 'package:mila/ui/adaptive/sheet_route.dart';

/// `/report?type=&id=&user=`.
List<RouteBase> reportRoutes() => [
  GoRoute(
    path: '/report',
    parentNavigatorKey: rootNavigatorKey,
    pageBuilder: (context, state) => SheetPage<void>(
      key: state.pageKey,
      closeLabel: AppLocalizations.of(context).coreClose,
      child: PlaceholderSheet(title: (l10n) => l10n.reportTitle),
    ),
  ),
];
