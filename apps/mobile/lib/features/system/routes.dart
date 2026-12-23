import 'package:go_router/go_router.dart';
import 'package:mila/app/links.dart';
import 'package:mila/features/system/presentation/account_screens.dart';
import 'package:mila/features/system/presentation/legal_screen.dart';
import 'package:mila/features/system/presentation/loading_screen.dart';
import 'package:mila/features/system/presentation/status_screens.dart';

List<RouteBase> systemRoutes() => [
  GoRoute(
    path: Paths.loading,
    builder: (context, state) => const LoadingScreen(),
  ),
  GoRoute(
    path: Paths.offline,
    builder: (context, state) => const OfflineScreen(),
  ),
  GoRoute(
    path: Paths.maintenance,
    builder: (context, state) => const MaintenanceScreen(),
  ),
  GoRoute(
    path: Paths.update,
    builder: (context, state) => const UpdateScreen(),
  ),
  GoRoute(
    path: Paths.blocked,
    builder: (context, state) => const BlockedScreen(),
  ),
  GoRoute(
    path: Paths.restore,
    builder: (context, state) => const RestoreScreen(),
  ),
  GoRoute(
    path: '/legal/:doc',
    builder: (context, state) =>
        LegalScreen(document: state.pathParameters['doc']!),
  ),
];
