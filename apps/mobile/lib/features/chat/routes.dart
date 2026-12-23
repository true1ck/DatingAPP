/// The chat of one date.
library;

import 'package:go_router/go_router.dart';
import 'package:mila/app/links.dart';
import 'package:mila/core/placeholder.dart';

/// Under `/dates/:dateId`.
List<RouteBase> chatDateRoutes() => [
  GoRoute(
    path: 'chat',
    parentNavigatorKey: rootNavigatorKey,
    builder: (context, state) =>
        PlaceholderScreen(title: (l10n) => l10n.chatTitle),
  ),
];
