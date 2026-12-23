/// Phone number and code.
library;

import 'package:go_router/go_router.dart';
import 'package:mila/features/auth/presentation/otp_screen.dart';
import 'package:mila/features/auth/presentation/phone_screen.dart';

List<RouteBase> authRoutes() => [
  GoRoute(
    path: '/auth/phone',
    builder: (context, state) => const PhoneScreen(),
  ),
  GoRoute(path: '/auth/otp', builder: (context, state) => const OtpScreen()),
];
