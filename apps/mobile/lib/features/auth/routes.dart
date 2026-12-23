/// Phone number and code.
library;

import 'package:go_router/go_router.dart';
import 'package:mila/core/placeholder.dart';

List<RouteBase> authRoutes() => [
  GoRoute(
    path: '/auth/phone',
    builder: (context, state) =>
        PlaceholderScreen(title: (l10n) => l10n.authPhoneTitle),
  ),
  GoRoute(
    path: '/auth/otp',
    builder: (context, state) =>
        PlaceholderScreen(title: (l10n) => l10n.authCodeTitle),
  ),
];
