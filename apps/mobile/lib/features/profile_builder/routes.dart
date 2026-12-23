/// Photos and prompts, during onboarding and afterwards under `/you/edit`.
library;

import 'package:go_router/go_router.dart';
import 'package:mila/app/links.dart';
import 'package:mila/core/placeholder.dart';

List<RouteBase> profileBuilderRoutes() => [
  GoRoute(
    path: '/onboarding/profile',
    builder: (context, state) =>
        PlaceholderScreen(title: (l10n) => l10n.profileBuilderTitle),
    routes: [
      GoRoute(
        path: 'crop',
        parentNavigatorKey: rootNavigatorKey,
        builder: (context, state) =>
            PlaceholderScreen(title: (l10n) => l10n.profileBuilderCropTitle),
      ),
      GoRoute(
        path: 'prompt/:n',
        parentNavigatorKey: rootNavigatorKey,
        builder: (context, state) =>
            PlaceholderScreen(title: (l10n) => l10n.profileBuilderPromptTitle),
      ),
    ],
  ),
  GoRoute(
    path: '/onboarding/preview',
    builder: (context, state) =>
        PlaceholderScreen(title: (l10n) => l10n.profileBuilderPreviewTitle),
  ),
];

/// Under `/you`. [children] are other features' editors under `/you/edit`.
List<RouteBase> profileBuilderYouRoutes({
  required List<RouteBase> children,
}) => [
  GoRoute(
    path: 'edit',
    parentNavigatorKey: rootNavigatorKey,
    builder: (context, state) =>
        PlaceholderScreen(title: (l10n) => l10n.profileBuilderEditTitle),
    routes: [
      GoRoute(
        path: 'crop',
        parentNavigatorKey: rootNavigatorKey,
        builder: (context, state) =>
            PlaceholderScreen(title: (l10n) => l10n.profileBuilderCropTitle),
      ),
      GoRoute(
        path: 'prompt/:n',
        parentNavigatorKey: rootNavigatorKey,
        builder: (context, state) =>
            PlaceholderScreen(title: (l10n) => l10n.profileBuilderPromptTitle),
      ),
      ...children,
      // Last: it would otherwise match the paths above.
      GoRoute(
        path: ':part',
        parentNavigatorKey: rootNavigatorKey,
        builder: (context, state) =>
            PlaceholderScreen(title: (l10n) => l10n.profileBuilderEditTitle),
      ),
    ],
  ),
];
