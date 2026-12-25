/// Identity verification.
library;

import 'package:go_router/go_router.dart';
import 'package:mila/app/links.dart';
import 'package:mila/features/verification/presentation/selfie_screen.dart';
import 'package:mila/features/verification/presentation/verify_screen.dart';

List<RouteBase> verificationRoutes() => [
  // A later selfie, asked of a member; ahead of the You tab's own pages.
  GoRoute(
    path: Paths.newSelfie,
    parentNavigatorKey: rootNavigatorKey,
    builder: (context, state) => const NewSelfieScreen(),
  ),
  GoRoute(
    path: '/onboarding/verify',
    builder: (context, state) => const VerifyScreen(),
    routes: [
      GoRoute(
        path: 'selfie',
        parentNavigatorKey: rootNavigatorKey,
        builder: (context, state) => const SelfieScreen(),
      ),
    ],
  ),
];
