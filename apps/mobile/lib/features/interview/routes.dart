/// The questions, quick and written.
library;

import 'package:go_router/go_router.dart';
import 'package:mila/app/links.dart';
import 'package:mila/core/placeholder.dart';

List<RouteBase> interviewRoutes() => [
  GoRoute(
    path: '/onboarding/interview/:step',
    builder: (context, state) =>
        PlaceholderScreen(title: (l10n) => l10n.interviewTitle),
  ),
  GoRoute(
    path: '/onboarding/written/:n',
    builder: (context, state) =>
        PlaceholderScreen(title: (l10n) => l10n.interviewWrittenTitle),
  ),
];

/// Under `/you`.
List<RouteBase> interviewYouRoutes() => [
  GoRoute(
    path: 'answers',
    parentNavigatorKey: rootNavigatorKey,
    builder: (context, state) =>
        PlaceholderScreen(title: (l10n) => l10n.interviewAnswersTitle),
  ),
];
