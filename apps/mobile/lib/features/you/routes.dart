/// Settings, privacy, invites and help.
library;

import 'package:go_router/go_router.dart';
import 'package:mila/app/links.dart';
import 'package:mila/core/placeholder.dart';

/// The fourth tab. [children] are other features' routes under `/you`.
List<RouteBase> youRoutes({required List<RouteBase> children}) => [
  GoRoute(
    path: '/you',
    builder: (context, state) =>
        PlaceholderScreen(title: (l10n) => l10n.youTitle),
    routes: [
      GoRoute(
        path: 'invites',
        parentNavigatorKey: rootNavigatorKey,
        builder: (context, state) =>
            PlaceholderScreen(title: (l10n) => l10n.youInvitesTitle),
      ),
      GoRoute(
        path: 'updates',
        parentNavigatorKey: rootNavigatorKey,
        builder: (context, state) =>
            PlaceholderScreen(title: (l10n) => l10n.youUpdatesTitle),
      ),
      GoRoute(
        path: 'notifications',
        parentNavigatorKey: rootNavigatorKey,
        builder: (context, state) =>
            PlaceholderScreen(title: (l10n) => l10n.youNotificationsTitle),
      ),
      GoRoute(
        path: 'receipts',
        parentNavigatorKey: rootNavigatorKey,
        builder: (context, state) =>
            PlaceholderScreen(title: (l10n) => l10n.youReceiptsTitle),
      ),
      GoRoute(
        path: 'privacy',
        parentNavigatorKey: rootNavigatorKey,
        builder: (context, state) =>
            PlaceholderScreen(title: (l10n) => l10n.youPrivacyTitle),
        routes: [
          GoRoute(
            path: 'blocked',
            parentNavigatorKey: rootNavigatorKey,
            builder: (context, state) =>
                PlaceholderScreen(title: (l10n) => l10n.youBlockedTitle),
          ),
          GoRoute(
            path: 'delete',
            parentNavigatorKey: rootNavigatorKey,
            builder: (context, state) =>
                PlaceholderScreen(title: (l10n) => l10n.youDeleteTitle),
          ),
        ],
      ),
      GoRoute(
        path: 'help',
        parentNavigatorKey: rootNavigatorKey,
        builder: (context, state) =>
            PlaceholderScreen(title: (l10n) => l10n.youHelpTitle),
        routes: [
          GoRoute(
            path: 'contact',
            parentNavigatorKey: rootNavigatorKey,
            builder: (context, state) =>
                PlaceholderScreen(title: (l10n) => l10n.youContactTitle),
          ),
        ],
      ),
      ...children,
    ],
  ),
];
