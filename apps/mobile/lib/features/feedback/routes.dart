/// The private answer after a date.
library;

import 'package:go_router/go_router.dart';
import 'package:mila/app/links.dart';
import 'package:mila/features/feedback/presentation/feedback_screen.dart';

/// Under `/dates/:dateId`.
List<RouteBase> feedbackDateRoutes() => [
  GoRoute(
    path: 'feedback',
    parentNavigatorKey: rootNavigatorKey,
    builder: (context, state) =>
        FeedbackScreen(dateId: state.pathParameters['dateId']!),
  ),
];
