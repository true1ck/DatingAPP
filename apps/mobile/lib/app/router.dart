import 'package:go_router/go_router.dart';
import 'package:mila/app/placeholder_screen.dart';

/// The route table in plan section 5 is added with the screens. Onboarding
/// redirects come from the `get_onboarding` RPC's `next_route`.
GoRouter createRouter({required bool configured}) => GoRouter(
  routes: [
    GoRoute(
      path: '/',
      builder: (context, state) => PlaceholderScreen(configured: configured),
    ),
  ],
);
