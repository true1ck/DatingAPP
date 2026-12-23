import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:mila/app/links.dart';
import 'package:mila/app/router.dart';
import 'package:mila/domain/safety.dart';

const _id = '00000000-0000-4000-8000-000000000004';

String? _link(String uri, {bool member = false}) =>
    locationForLink(Uri.parse(uri), linkHost: 'site.test', member: member);

void main() {
  group('links that open the app', () {
    for (final (uri, location) in [
      ('https://site.test/i/ABC123', '/join?code=ABC123'),
      ('https://site.test/p/CAFE-1', '/join?code=CAFE-1'),
      ('https://site.test/e/MEET1', '/join?code=MEET1'),
      ('https://site.test/intro/$_id', '/intros/$_id'),
      ('https://site.test/d/$_id', '/dates/$_id'),
      ('https://site.test/verified', '/onboarding/verify'),
      ('mila://i/ABC123', '/join?code=ABC123'),
      ('mila://d/$_id', '/dates/$_id'),
      ('mila:///intro/$_id', '/intros/$_id'),
      // What the website's buttons send, with three slashes.
      ('mila:///join', '/join'),
      ('mila:///join?code=ABC123', '/join?code=ABC123'),
      ('mila:///join?code=bad%20code', '/join'),
      ('mila:///i/ABC123', '/join?code=ABC123'),
      ('mila:///p/CAFE-1', '/join?code=CAFE-1'),
      ('mila:///e/MEET1', '/join?code=MEET1'),
      ('mila:///intros', '/intros'),
      ('mila:///d/$_id', '/dates/$_id'),
      ('mila:///dates', '/dates'),
      ('mila:///verified', '/onboarding/verify'),
      ('https://site.test/s/secret-token', null),
      ('https://other.test/i/ABC123', null),
      ('http://site.test/i/ABC123', null),
      ('https://site.test/i/bad%20code', null),
      ('https://site.test/d/..', null),
      ('https://site.test/', null),
    ]) {
      test('$uri -> $location', () => expect(_link(uri), location));
    }

    test('a member opening an event link goes to events', () {
      expect(_link('https://site.test/e/MEET1', member: true), '/events');
    });

    test('nothing but the scheme without a link host', () {
      final uri = Uri.parse('https://site.test/i/ABC123');
      expect(locationForLink(uri, linkHost: '', member: false), isNull);
    });
  });

  group('a tapped notification', () {
    for (final route in [
      '/intros',
      '/intros/$_id',
      '/dates/book/$_id',
      '/dates/$_id',
      '/dates/$_id/today',
      '/dates/$_id/feedback',
      '/dates/$_id/chat',
      '/events/$_id',
      '/events/$_id/picks',
      '/you',
      '/you/edit',
      '/you/privacy',
      '/you/preferences',
      '/you/updates',
      '/onboarding/verify',
      '/onboarding/preferences',
      '/onboarding/review',
    ]) {
      test('opens $route', () {
        expect(locationForNotification(route), route);
      });
    }

    test('leaves the basics screen to the redirect', () {
      expect(locationForNotification('/onboarding/basics'), '/');
    });

    for (final route in [
      null,
      '',
      '/nowhere',
      'https://evil.test',
      '/you/privacy/delete',
      '/dates/$_id/pay',
      '/intros/$_id/yes',
    ]) {
      test('falls back to updates for $route', () {
        expect(locationForNotification(route), '/you/updates');
      });
    }
  });

  test('every path has a route', () {
    final router = GoRouter(
      navigatorKey: rootNavigatorKey,
      routes: appRoutes(dev: true),
    );
    addTearDown(router.dispose);
    final paths = [
      Paths.root,
      Paths.loading,
      Paths.offline,
      Paths.maintenance,
      Paths.update,
      Paths.blocked,
      Paths.restore,
      Paths.legal('privacy'),
      Paths.welcome,
      Paths.join,
      Paths.joinWith('ABC'),
      Paths.consent,
      Paths.phone,
      Paths.otp,
      Paths.verify,
      Paths.selfie,
      Paths.basics(1),
      Paths.interview(2),
      Paths.written(1),
      Paths.preferences,
      Paths.profile,
      Paths.crop,
      Paths.prompt(1),
      Paths.preview,
      Paths.review,
      Paths.intros,
      Paths.intro(_id),
      Paths.introYes(_id),
      Paths.introPass(_id),
      Paths.dates,
      Paths.book(_id),
      Paths.date(_id),
      Paths.pay(_id),
      Paths.cancelDate(_id),
      Paths.chat(_id),
      Paths.today(_id),
      Paths.feedback(_id),
      Paths.events,
      Paths.event(_id),
      Paths.ticket(_id),
      Paths.picks(_id),
      Paths.you,
      Paths.edit,
      Paths.editCrop,
      Paths.editPrompt(2),
      Paths.editBasics(5),
      Paths.editPart('photos'),
      Paths.myPreferences,
      Paths.answers,
      Paths.invites,
      Paths.updates,
      Paths.notificationSettings,
      Paths.receipts,
      Paths.privacy,
      Paths.blockedPeople,
      Paths.deleteAccount,
      Paths.help,
      Paths.contact,
      Paths.gallery,
      Paths.report(context: ContextType.chat, contextId: _id, userId: _id),
    ];
    for (final path in paths) {
      final match = router.configuration.findMatch(Uri.parse(path));
      expect(match.isError, isFalse, reason: path);
      expect(match.isEmpty, isFalse, reason: path);
    }
  });
}
