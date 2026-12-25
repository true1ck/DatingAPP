/// Every in-app path, and how outside links and pushes map onto them. The one
/// file in `app/` that features import.
library;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mila/core/session.dart';
import 'package:mila/domain/safety.dart';

/// For routes that cover the tab bar: `parentNavigatorKey: rootNavigatorKey`.
final rootNavigatorKey = GlobalKey<NavigatorState>(debugLabel: 'root');

abstract final class Paths {
  /// Always resolves to wherever the member should be.
  static const root = '/';

  static const loading = '/loading';
  static const offline = '/offline';
  static const maintenance = '/maintenance';
  static const update = '/update';
  static const blocked = '/blocked';
  static const restore = '/restore';

  /// `privacy`, `terms`, `community`, `refunds` or `licences`.
  static String legal(String doc) => '/legal/$doc';

  static const welcome = '/welcome';
  static const join = '/join';
  static String joinWith(String code) =>
      Uri(path: join, queryParameters: {'code': code}).toString();
  static const consent = '/consent';
  static const phone = '/auth/phone';
  static const otp = '/auth/otp';

  static const verify = '/onboarding/verify';
  static const selfie = '/onboarding/verify/selfie';
  static String basics(int step) => '/onboarding/basics/$step';
  static String interview(int step) => '/onboarding/interview/$step';
  static String written(int n) => '/onboarding/written/$n';
  static const preferences = '/onboarding/preferences';
  static const profile = '/onboarding/profile';
  static const crop = '/onboarding/profile/crop';
  static String prompt(int n) => '/onboarding/profile/prompt/$n';
  static String profileBasics(int step) => '/onboarding/profile/basics/$step';
  static const preview = '/onboarding/preview';
  static const review = '/onboarding/review';

  static const intros = '/intros';
  static String intro(String introId) => '/intros/$introId';
  static String introYes(String introId) => '/intros/$introId/yes';
  static String introPass(String introId) => '/intros/$introId/pass';

  static const dates = '/dates';

  /// By introduction id: the screen reads `date_id` from the introduction.
  static String book(String introId) => '/dates/book/$introId';
  static String date(String dateId) => '/dates/$dateId';
  static String pay(String dateId) => '/dates/$dateId/pay';
  static String cancelDate(String dateId) => '/dates/$dateId/cancel';
  static String chat(String dateId) => '/dates/$dateId/chat';
  static String today(String dateId) => '/dates/$dateId/today';
  static String feedback(String dateId) => '/dates/$dateId/feedback';

  static const events = '/events';
  static String eventLink(String code) => '/e/$code';
  static String event(String eventId) => '/events/$eventId';
  static String ticket(String eventId) => '/events/$eventId/ticket';
  static String picks(String eventId) => '/events/$eventId/picks';

  static const you = '/you';
  static const edit = '/you/edit';
  static const editCrop = '/you/edit/crop';
  static String editPrompt(int n) => '/you/edit/prompt/$n';
  static String editBasics(int step) => '/you/edit/basics/$step';
  static String editPart(String part) => '/you/edit/$part';
  static const myPreferences = '/you/preferences';
  static const answers = '/you/answers';
  static const invites = '/you/invites';
  static const updates = '/you/updates';

  /// A new selfie, asked of a member.
  static const newSelfie = '/you/selfie';

  /// The same list for someone signed in and still joining, who has no You tab.
  static const earlyUpdates = '/updates';

  /// Deleting the account, for the same person.
  static const earlyDelete = '/account/delete';

  /// Taking a copy of one's data, for the same person.
  static const earlyData = '/account/data';

  /// Writing to Mila and reading the answers, for the same person.
  static const earlyContact = '/account/contact';
  static const earlyMessages = '/account/messages';
  static String earlyMessage(String reference) => '$earlyMessages/$reference';
  static const notificationSettings = '/you/notifications';
  static const email = '/you/email';
  static const receipts = '/you/receipts';
  static String receipt(String paymentId) => '$receipts/$paymentId';
  static const privacy = '/you/privacy';
  static const blockedPeople = '/you/privacy/blocked';
  static const deleteAccount = '/you/privacy/delete';
  static const help = '/you/help';
  static const contact = '/you/help/contact';

  /// The same, about a decision the member wants looked at again.
  static const appeal = '$contact?topic=appeal';

  /// What the member has written to Mila, and one thread of it.
  static const messages = '/you/help/messages';
  static String message(String reference) => '$messages/$reference';

  static const gallery = '/gallery';

  /// Help, dates and reporting for someone asked to agree to the notice again,
  /// outside the tabs.
  static const safety = '/safety';

  /// The day of one date, for the same person.
  static String safetyDate(String dateId) => '$safety/date/$dateId';

  /// The report sheet about [userId], met in [context] with id [contextId].
  /// [more] adds to the report that feedback about a date has already made.
  static String report({
    required ContextType context,
    required String contextId,
    required String userId,
    bool more = false,
  }) => Uri(
    path: '/report',
    queryParameters: {
      'type': context.wire,
      'id': contextId,
      'user': userId,
      if (more) 'more': '1',
    },
  ).toString();
}

/// After a step of onboarding is done: reads onboarding again and goes where
/// the server says. Throws `AppError` if it can't be read.
///
/// A screen that moves on inside one section (the next question, the next
/// basics screen) awaits `sessionProvider.notifier.refresh()` and then `go`es
/// to its own path: the router never lets a path run ahead of `next_route`.
Future<void> goToNextStep(BuildContext context, WidgetRef ref) async {
  await ref.read(sessionProvider.notifier).refresh();
  if (context.mounted) context.go(Paths.root);
}

final _code = RegExp(r'^[A-Za-z0-9-]{3,32}$');
final _id = RegExp(r'^[0-9a-fA-F-]{8,64}$');

/// The in-app path for a link that opened the app, or null to ignore it. Only
/// [linkHost] and the `mila` scheme are accepted.
String? locationForLink(Uri uri, {required String linkHost}) {
  final List<String> segments;
  if (uri.scheme == 'mila') {
    // In `mila://intro/x` the first part is parsed as the host.
    segments = [
      if (uri.host.isNotEmpty) uri.host,
      ...uri.pathSegments.where((part) => part.isNotEmpty),
    ];
  } else if (uri.scheme == 'https' &&
      linkHost.isNotEmpty &&
      uri.host == linkHost) {
    segments = uri.pathSegments.where((part) => part.isNotEmpty).toList();
  } else {
    return null;
  }
  return switch (segments) {
    // The website's "open the app" button, on an invite page without a code and
    // on its other pages.
    ['join'] => switch (uri.queryParameters['code']) {
      final code? when _code.hasMatch(code) => Paths.joinWith(code),
      _ => Paths.join,
    },
    ['intros'] => Paths.intros,
    ['dates'] => Paths.dates,
    ['i' || 'p', final code] when _code.hasMatch(code) => Paths.joinWith(code),
    // The redirect sends anyone who isn't a member yet to the code instead.
    ['e', final code] when _code.hasMatch(code) => Paths.eventLink(code),
    ['intro', final id] when _id.hasMatch(id) => Paths.intro(id),
    ['d', final id] when _id.hasMatch(id) => Paths.date(id),
    // Coming back from the ID check proves nothing; the screen reads it.
    ['verified'] => Paths.verify,
    // `/s/{token}` is for friends in a browser, never for the app.
    _ => null,
  };
}

final List<RegExp> _pushable = [
  r'/intros(/[\w-]+)?',
  r'/dates(/[\w-]+(/(chat|today|feedback))?)?',
  r'/dates/book/[\w-]+',
  r'/events(/[\w-]+(/(ticket|picks))?)?',
  '/you(/(edit|preferences|answers|invites|updates|notifications|selfie))?',
  '/you/(receipts|privacy|help(/messages)?)',
  '/onboarding/(verify|profile|preferences|review)',
  // Where the notice that the privacy notice changed leads.
  '/consent',
].map((pattern) => RegExp('^$pattern\$')).toList();

/// Where a tapped push or notification goes: its own route if the app has it,
/// else the list of updates.
String locationForNotification(String? route) {
  // It names no screen; the redirect knows which one the member is on.
  if (route == '/onboarding/basics') return Paths.root;
  return route != null && _pushable.any((pattern) => pattern.hasMatch(route))
      ? route
      : Paths.updates;
}
