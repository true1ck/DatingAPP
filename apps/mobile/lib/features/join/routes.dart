/// Invite codes and the waitlist.
library;

import 'package:go_router/go_router.dart';
import 'package:mila/features/join/presentation/join_screen.dart';

List<RouteBase> joinRoutes() => [
  GoRoute(
    path: '/join',
    builder: (context, state) =>
        JoinScreen(code: state.uri.queryParameters['code']),
  ),
];
