/// Invite codes and the waitlist.
library;

import 'package:go_router/go_router.dart';
import 'package:mila/core/placeholder.dart';

List<RouteBase> joinRoutes() => [
  GoRoute(
    path: '/join',
    builder: (context, state) =>
        PlaceholderScreen(title: (l10n) => l10n.joinTitle),
  ),
];
