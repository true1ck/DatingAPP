/// The private answer after a date.
library;

import 'package:go_router/go_router.dart';
import 'package:mila/app/links.dart';
import 'package:mila/core/placeholder.dart';

/// Under `/dates/:dateId`.
List<RouteBase> feedbackDateRoutes() => [
  GoRoute(
    path: 'feedback',
    parentNavigatorKey: rootNavigatorKey,
    builder: (context, state) =>
        PlaceholderScreen(title: (l10n) => l10n.feedbackTitle),
  ),
];
