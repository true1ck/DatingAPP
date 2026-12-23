/// This week's introductions.
library;

import 'package:go_router/go_router.dart';
import 'package:mila/app/links.dart';
import 'package:mila/data/contracts/intros_repository.dart';
import 'package:mila/features/intros/presentation/intro_profile_screen.dart';
import 'package:mila/features/intros/presentation/intros_screen.dart';
import 'package:mila/features/intros/presentation/pass_sheet.dart';
import 'package:mila/features/intros/presentation/yes_sheet.dart';
import 'package:mila/l10n/app_localizations.dart';
import 'package:mila/ui/adaptive/sheet_route.dart';

/// The first tab.
List<RouteBase> introsRoutes() => [
  GoRoute(
    path: '/intros',
    builder: (context, state) => const IntrosScreen(),
    routes: [
      GoRoute(
        path: ':introId',
        parentNavigatorKey: rootNavigatorKey,
        builder: (context, state) =>
            IntroProfileScreen(introId: state.pathParameters['introId']!),
        routes: [
          GoRoute(
            path: 'yes',
            parentNavigatorKey: rootNavigatorKey,
            pageBuilder: (context, state) {
              final query = state.uri.queryParameters;
              return SheetPage<void>(
                key: state.pageKey,
                closeLabel: AppLocalizations.of(context).coreClose,
                child: YesSheet(
                  introId: state.pathParameters['introId']!,
                  type:
                      YesTargetType.values.asNameMap()[query['type']] ??
                      YesTargetType.profile,
                  targetId: query['target'],
                ),
              );
            },
          ),
          GoRoute(
            path: 'pass',
            parentNavigatorKey: rootNavigatorKey,
            pageBuilder: (context, state) => SheetPage<void>(
              key: state.pageKey,
              closeLabel: AppLocalizations.of(context).coreClose,
              child: PassSheet(
                introId: state.pathParameters['introId']!,
                leaveProfile: true,
              ),
            ),
          ),
        ],
      ),
    ],
  ),
];
