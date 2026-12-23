/// Waiting for, or answering, the profile review.
library;

import 'package:go_router/go_router.dart';
import 'package:mila/features/review/presentation/review_screen.dart';

List<RouteBase> reviewRoutes() => [
  GoRoute(
    path: '/onboarding/review',
    builder: (context, state) => const ReviewScreen(),
  ),
];
