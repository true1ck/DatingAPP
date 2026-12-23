/// The first screen when signed out.
library;

import 'package:go_router/go_router.dart';
import 'package:mila/features/welcome/presentation/welcome_screen.dart';

List<RouteBase> welcomeRoutes() => [
  GoRoute(path: '/welcome', builder: (context, state) => const WelcomeScreen()),
];
