/// Waiting for, or answering, the profile review.
library;

import 'package:go_router/go_router.dart';
import 'package:mila/core/placeholder.dart';

List<RouteBase> reviewRoutes() => [
  GoRoute(
    path: '/onboarding/review',
    builder: (context, state) =>
        PlaceholderScreen(title: (l10n) => l10n.reviewTitle),
  ),
];
