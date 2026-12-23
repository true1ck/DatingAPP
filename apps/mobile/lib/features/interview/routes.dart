/// The compatibility interview.
library;

import 'package:go_router/go_router.dart';
import 'package:mila/app/links.dart';
import 'package:mila/features/interview/presentation/answers_screen.dart';
import 'package:mila/features/interview/presentation/question_screen.dart';
import 'package:mila/features/interview/presentation/written_screen.dart';

int _number(GoRouterState state, String name) =>
    int.tryParse(state.pathParameters[name] ?? '') ?? 1;

List<RouteBase> interviewRoutes() => [
  GoRoute(
    path: '/onboarding/interview/:step',
    builder: (context, state) => QuestionScreen(step: _number(state, 'step')),
  ),
  GoRoute(
    path: '/onboarding/written/:n',
    builder: (context, state) => WrittenScreen(number: _number(state, 'n')),
  ),
];

/// Children of `/you`.
List<RouteBase> interviewYouRoutes() => [
  GoRoute(
    path: 'answers',
    parentNavigatorKey: rootNavigatorKey,
    builder: (context, state) => const AnswersScreen(),
  ),
];
