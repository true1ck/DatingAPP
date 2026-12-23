/// The notice and consent choices.
library;

import 'package:go_router/go_router.dart';
import 'package:mila/features/consent/presentation/consent_screen.dart';

List<RouteBase> consentRoutes() => [
  GoRoute(path: '/consent', builder: (context, state) => const ConsentScreen()),
];
