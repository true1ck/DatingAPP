/// Reporting and blocking, reached only by path.
library;

import 'package:go_router/go_router.dart';
import 'package:mila/app/links.dart';
import 'package:mila/data/contracts/safety_repository.dart';
import 'package:mila/features/report/presentation/report_sheet.dart';
import 'package:mila/l10n/app_localizations.dart';
import 'package:mila/ui/adaptive/sheet_route.dart';

/// `/report?type=&id=&user=`. Pass the person's first name as `extra` to have
/// it in the title.
List<RouteBase> reportRoutes() => [
  GoRoute(
    path: '/report',
    parentNavigatorKey: rootNavigatorKey,
    pageBuilder: (context, state) {
      final query = state.uri.queryParameters;
      final name = state.extra;
      return SheetPage<void>(
        key: state.pageKey,
        closeLabel: AppLocalizations.of(context).coreClose,
        child: ReportSheet(
          type: ContextType.values.asNameMap()[query['type']],
          contextId: query['id'] ?? '',
          userId: query['user'] ?? '',
          name: name is String ? name : null,
          more: query['more'] == '1',
        ),
      );
    },
  ),
];
