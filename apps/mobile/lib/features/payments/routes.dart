/// Paying for a date.
library;

import 'package:go_router/go_router.dart';
import 'package:mila/app/links.dart';
import 'package:mila/features/payments/presentation/pay_sheet.dart';
import 'package:mila/l10n/app_localizations.dart';
import 'package:mila/ui/adaptive/sheet_route.dart';

/// Under `/dates/:dateId`.
List<RouteBase> paymentsDateRoutes() => [
  GoRoute(
    path: 'pay',
    parentNavigatorKey: rootNavigatorKey,
    pageBuilder: (context, state) => SheetPage<void>(
      key: state.pageKey,
      closeLabel: AppLocalizations.of(context).coreClose,
      child: PaySheet(state.pathParameters['dateId']!),
    ),
  ),
];
