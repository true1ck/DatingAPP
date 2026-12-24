/// Photos and prompts, during onboarding and afterwards under `/you/edit`.
library;

import 'package:go_router/go_router.dart';
import 'package:mila/app/links.dart';
import 'package:mila/features/profile_builder/presentation/builder_screen.dart';
import 'package:mila/features/profile_builder/presentation/crop_screen.dart';
import 'package:mila/features/profile_builder/presentation/preview_screen.dart';
import 'package:mila/features/profile_builder/presentation/prompt_screen.dart';

/// [children] are other features' editors under `/onboarding/profile`.
List<RouteBase> profileBuilderRoutes({required List<RouteBase> children}) => [
  GoRoute(
    path: '/onboarding/profile',
    builder: (context, state) => const BuilderScreen(),
    routes: [
      GoRoute(
        path: 'crop',
        parentNavigatorKey: rootNavigatorKey,
        builder: (context, state) => const CropScreen(),
      ),
      GoRoute(
        path: 'prompt/:n',
        parentNavigatorKey: rootNavigatorKey,
        builder: (context, state) => PromptScreen(position: _position(state)),
      ),
      ...children,
    ],
  ),
  GoRoute(
    path: '/onboarding/preview',
    builder: (context, state) => const PreviewScreen(),
  ),
];

/// Under `/you`. [children] are other features' editors under `/you/edit`.
List<RouteBase> profileBuilderYouRoutes({required List<RouteBase> children}) =>
    [
      GoRoute(
        path: 'edit',
        parentNavigatorKey: rootNavigatorKey,
        builder: (context, state) => const BuilderScreen(editing: true),
        routes: [
          GoRoute(
            path: 'crop',
            parentNavigatorKey: rootNavigatorKey,
            builder: (context, state) => const CropScreen(editing: true),
          ),
          GoRoute(
            path: 'prompt/:n',
            parentNavigatorKey: rootNavigatorKey,
            builder: (context, state) =>
                PromptScreen(position: _position(state), editing: true),
          ),
          GoRoute(
            path: 'preview',
            parentNavigatorKey: rootNavigatorKey,
            builder: (context, state) => const PreviewScreen(editing: true),
          ),
          ...children,
          // Last: it would otherwise match the paths above. Every other part is
          // on the one editing screen.
          GoRoute(
            path: ':part',
            parentNavigatorKey: rootNavigatorKey,
            builder: (context, state) => const BuilderScreen(editing: true),
          ),
        ],
      ),
    ];

/// The number in the path is 1 to 3; anything else is the first.
int _position(GoRouterState state) {
  final n = int.tryParse(state.pathParameters['n'] ?? '') ?? 1;
  return n >= 1 && n <= 3 ? n - 1 : 0;
}
