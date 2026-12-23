/// The day itself: place, sharing, check-in, help.
library;

import 'package:go_router/go_router.dart';
import 'package:mila/app/links.dart';
import 'package:mila/features/date_day/presentation/date_day_screen.dart';

/// Under `/dates/:dateId`.
List<RouteBase> dateDayDateRoutes() => [
  GoRoute(
    path: 'today',
    parentNavigatorKey: rootNavigatorKey,
    builder: (context, state) =>
        DateDayScreen(dateId: state.pathParameters['dateId']!),
  ),
];
