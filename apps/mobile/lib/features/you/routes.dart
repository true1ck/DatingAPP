/// Settings, privacy, invites and help.
library;

import 'package:go_router/go_router.dart';
import 'package:mila/app/links.dart';
import 'package:mila/domain/account.dart';
import 'package:mila/domain/json.dart';
import 'package:mila/features/you/presentation/blocked_screen.dart';
import 'package:mila/features/you/presentation/contact_screen.dart';
import 'package:mila/features/you/presentation/data_screen.dart';
import 'package:mila/features/you/presentation/delete_screen.dart';
import 'package:mila/features/you/presentation/email_screen.dart';
import 'package:mila/features/you/presentation/help_screen.dart';
import 'package:mila/features/you/presentation/invites_screen.dart';
import 'package:mila/features/you/presentation/messages_screen.dart';
import 'package:mila/features/you/presentation/notification_settings_screen.dart';
import 'package:mila/features/you/presentation/privacy_screen.dart';
import 'package:mila/features/you/presentation/receipt_screen.dart';
import 'package:mila/features/you/presentation/receipts_screen.dart';
import 'package:mila/features/you/presentation/updates_screen.dart';
import 'package:mila/features/you/presentation/you_screen.dart';

/// The fourth tab. [children] are other features' routes under `/you`.
List<RouteBase> youRoutes({required List<RouteBase> children}) => [
  GoRoute(
    path: '/you',
    builder: (context, state) => const YouScreen(),
    routes: [
      GoRoute(
        path: 'invites',
        parentNavigatorKey: rootNavigatorKey,
        builder: (context, state) => const InvitesScreen(),
      ),
      GoRoute(
        path: 'updates',
        parentNavigatorKey: rootNavigatorKey,
        builder: (context, state) => const UpdatesScreen(),
      ),
      GoRoute(
        path: 'notifications',
        parentNavigatorKey: rootNavigatorKey,
        builder: (context, state) => const NotificationSettingsScreen(),
      ),
      GoRoute(
        path: 'email',
        parentNavigatorKey: rootNavigatorKey,
        builder: (context, state) => const EmailScreen(),
      ),
      GoRoute(
        path: 'receipts',
        parentNavigatorKey: rootNavigatorKey,
        builder: (context, state) => const ReceiptsScreen(),
        routes: [
          GoRoute(
            path: ':paymentId',
            parentNavigatorKey: rootNavigatorKey,
            builder: (context, state) =>
                ReceiptScreen(state.pathParameters['paymentId']!),
          ),
        ],
      ),
      GoRoute(
        path: 'privacy',
        parentNavigatorKey: rootNavigatorKey,
        builder: (context, state) => const PrivacyScreen(),
        routes: [
          GoRoute(
            path: 'blocked',
            parentNavigatorKey: rootNavigatorKey,
            builder: (context, state) => const BlockedPeopleScreen(),
          ),
          GoRoute(
            path: 'delete',
            parentNavigatorKey: rootNavigatorKey,
            builder: (context, state) => const DeleteAccountScreen(),
          ),
        ],
      ),
      GoRoute(
        path: 'help',
        parentNavigatorKey: rootNavigatorKey,
        builder: (context, state) => const HelpScreen(),
        routes: [
          GoRoute(
            path: 'contact',
            parentNavigatorKey: rootNavigatorKey,
            builder: (context, state) => ContactScreen(about: _about(state)),
          ),
          GoRoute(
            path: 'messages',
            parentNavigatorKey: rootNavigatorKey,
            builder: (context, state) => const MessagesScreen(),
            routes: [
              GoRoute(
                path: ':reference',
                parentNavigatorKey: rootNavigatorKey,
                builder: (context, state) =>
                    ThreadScreen(reference: state.pathParameters['reference']!),
              ),
            ],
          ),
        ],
      ),
      ...children,
    ],
  ),
];

/// Help, dates and reporting for someone asked to agree to the notice again.
List<RouteBase> safetyRoutes() => [
  GoRoute(
    path: Paths.safety,
    builder: (context, state) => const HelpScreen(hub: true),
  ),
];

/// The updates of someone who has not joined yet: outside the tabs.
List<RouteBase> earlyUpdatesRoutes() => [
  GoRoute(
    path: Paths.earlyUpdates,
    builder: (context, state) => const UpdatesScreen(backTo: Paths.root),
  ),
];

/// Writing to Mila for someone still joining, and reading the answers.
List<RouteBase> earlySupportRoutes() => [
  GoRoute(
    path: Paths.earlyContact,
    builder: (context, state) =>
        ContactScreen(early: true, about: _about(state)),
  ),
  GoRoute(
    path: Paths.earlyMessages,
    builder: (context, state) => const MessagesScreen(early: true),
    routes: [
      GoRoute(
        path: ':reference',
        builder: (context, state) => ThreadScreen(
          reference: state.pathParameters['reference']!,
          early: true,
        ),
      ),
    ],
  ),
];

/// Deleting the account of someone still joining, and taking their data with
/// them.
List<RouteBase> earlyDeleteRoutes() => [
  GoRoute(
    path: Paths.earlyDelete,
    builder: (context, state) => const DeleteAccountScreen(backTo: Paths.root),
  ),
  GoRoute(
    path: Paths.earlyData,
    builder: (context, state) => const DataScreen(),
  ),
];

SupportTopic? _about(GoRouterState state) =>
    wireOrNull(SupportTopic.values, state.uri.queryParameters['topic']);
