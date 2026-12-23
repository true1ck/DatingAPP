/// Who the member would like to meet.
library;

import 'package:go_router/go_router.dart';
import 'package:mila/app/links.dart';
import 'package:mila/features/preferences/presentation/preferences_screen.dart';

List<RouteBase> preferencesRoutes() => [
  GoRoute(
    path: '/onboarding/preferences',
    builder: (context, state) => const PreferencesScreen(),
  ),
];

/// Children of `/you`.
List<RouteBase> preferencesYouRoutes() => [
  GoRoute(
    path: 'preferences',
    parentNavigatorKey: rootNavigatorKey,
    builder: (context, state) => const PreferencesScreen(editing: true),
  ),
];
