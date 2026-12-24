import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mila/core/errors.dart';
import 'package:mila/core/platform/platform.dart';
import 'package:mila/data/providers.dart';
import 'package:mila/ui/components/status_row.dart';

import '../../support/app.dart';
import '../../support/devices.dart';
import '../../support/json.dart';
import '../../support/surfaces.dart';

Onboarding _at(String state, String route) =>
    Onboarding.fromJson(onboardingJson(state, route));

TestApp _app({
  String state = 'profile_submitted',
  String? note,
  bool refused = false,
}) {
  final app = TestApp.member();
  app.onboarding.current = _at(state, '/onboarding/review');
  app.profile.profile = OwnProfile.fromJson({
    ...profileJson(state: state),
    'review_note': note,
    if (refused) 'rejected_final_at': '2026-12-22T10:00:00+00:00',
  });
  return app;
}

OwnPhoto _photo(String id, int position, String moderation, [String? reason]) =>
    OwnPhoto.fromJson({
      'id': id,
      'storage_path': '$userId/$id.jpg',
      'position': position,
      'width': 1080,
      'height': 1350,
      'has_face': true,
      'matches_selfie': true,
      'moderation': moderation,
      'created_at': '2026-12-20T10:00:00+00:00',
      'rejection_reason': reason,
    });

String _path(TestApp app) => app.router.state.uri.path;

void main() {
  testWidgets('thanks the member and shows where things stand', (tester) async {
    final app = _app();
    await app.pump(tester);

    expect(_path(app), '/onboarding/review');
    expect(find.text('Thank you, Asha.'), findsOneWidget);
    expect(find.textContaining('usually within a day'), findsOneWidget);
    expect(
      find.byWidgetPredicate(
        (w) => w is StatusRow && w.tone == StatusTone.done,
      ),
      findsNWidgets(3),
    );
    expect(find.text('In review'), findsOneWidget);
    expect(find.text("Notifications are on. We'll tell you."), findsOneWidget);
  });

  testWidgets('asks for notifications once, then registers', (tester) async {
    final app = _app();
    app.push.status = PushPermission.notAsked;
    await app.pump(tester);
    expect(find.text('Allow notifications'), findsOneWidget);
    app.push.status = PushPermission.granted;

    await tester.ensureVisible(find.text('Allow notifications'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Allow notifications'));
    await tester.pumpAndSettle();

    expect(find.text('Allow notifications'), findsNothing);
    expect(
      app.device.calls,
      contains('register push-token-0123456789 android 1.0.0'),
    );
  });

  testWidgets('without push it says to look back', (tester) async {
    final app = _app();
    app.push.available = false;
    await app.pump(tester);
    expect(
      find.text('Check back here to see where your review stands.'),
      findsOneWidget,
    );
  });

  testWidgets('checking again says it is still waiting, then moves on', (
    tester,
  ) async {
    final app = _app();
    await app.pump(tester);

    await tester.ensureVisible(find.text('Check again'));
    await tester.tap(find.text('Check again'));
    await tester.pumpAndSettle();
    expect(find.text('Still in review.'), findsOneWidget);

    app.onboarding.current = _at('approved', '/intros');
    app.profile.profile = OwnProfile.fromJson(profileJson(state: 'approved'));
    await tester.tap(find.text('Check again'));
    await tester.pumpAndSettle();
    expect(_path(app), '/intros');
  });

  testWidgets('one thing to change shows the note and what was marked', (
    tester,
  ) async {
    final app = _app(
      state: 'rejected',
      note: 'Please use a photo where your face is clear.',
    );
    app.profile
      ..photoList = [
        _photo('a', 0, 'approved'),
        _photo('b', 1, 'rejected', 'Too dark to see.'),
      ]
      ..myPromptList = [
        ProfilePrompt.fromJson(const {
          'id': 'answer-0',
          'prompt_id': 'p0',
          'answer': 'Call me on this number.',
          'position': 0,
          'moderation': 'rejected',
          'rejection_reason': 'No numbers, please.',
          'created_at': '2026-12-20T10:00:00+00:00',
          'updated_at': '2026-12-20T10:00:00+00:00',
        }),
      ]
      ..promptList = [
        Prompt.fromJson(const {
          'id': 'p0',
          'question': 'A small joy',
          'category': 'life',
          'sort': 1,
        }),
      ];
    await app.pump(tester);

    expect(find.text('One thing to change.'), findsOneWidget);
    expect(
      find.text('Please use a photo where your face is clear.'),
      findsOneWidget,
    );
    expect(find.text('Photo 2'), findsOneWidget);
    expect(find.text('Too dark to see.'), findsOneWidget);
    expect(find.text('A small joy'), findsOneWidget);
    expect(find.text('No numbers, please.'), findsOneWidget);

    await tester.tap(find.text('Edit and send again'));
    await tester.pumpAndSettle();
    expect(_path(app), '/onboarding/profile');
    expect(find.text('Send again'), findsOneWidget);

    await tester.tap(find.byTooltip('Back'));
    await tester.pumpAndSettle();
    expect(_path(app), '/onboarding/review');
  });

  testWidgets('a rejected profile is fixed and sent again', (tester) async {
    final app = _app(state: 'rejected', note: 'Add one more photo.');
    app.profile
      ..photoList = [
        _photo('a', 0, 'approved'),
        _photo('b', 1, 'approved'),
        _photo('c', 2, 'pending'),
      ]
      ..myPromptList = [
        for (var i = 0; i < 3; i++)
          ProfilePrompt.fromJson({
            'id': 'answer-$i',
            'prompt_id': 'p$i',
            'answer': 'A long enough answer number $i.',
            'position': i,
            'moderation': 'approved',
            'rejection_reason': null,
            'created_at': '2026-12-20T10:00:00+00:00',
            'updated_at': '2026-12-20T10:00:00+00:00',
          }),
      ];
    await app.pump(tester);
    await tester.tap(find.text('Edit and send again'));
    await tester.pumpAndSettle();

    app.onboarding.current = _at('profile_submitted', '/onboarding/review');
    app.profile.profile = OwnProfile.fromJson(
      profileJson(state: 'profile_submitted'),
    );
    await tester.tap(find.text('Send again'));
    await tester.pumpAndSettle();

    expect(app.profile.calls, contains('submitProfile'));
    expect(_path(app), '/onboarding/review');
    expect(find.text('Thank you, Asha.'), findsOneWidget);
  });

  testWidgets('a final refusal offers no resend, only a way to write', (
    tester,
  ) async {
    final app = _app(
      state: 'rejected',
      note: 'We could not verify this account.',
      refused: true,
    );
    await app.pump(tester);
    expect(find.text("We can't accept your profile."), findsOneWidget);
    expect(find.text('We could not verify this account.'), findsOneWidget);
    expect(find.text('Edit and send again'), findsNothing);
    expect(find.text('See your profile'), findsNothing);
    expect(find.text('Delete my account'), findsOneWidget);

    await tester.tap(find.text('Write to us'));
    await tester.pumpAndSettle();
    expect(_path(app), '/account/contact');
    await tester.tap(find.text('Help with the app'));
    await tester.enterText(find.byType(TextField), 'Please look again.');
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Send message'));
    await tester.tap(find.text('Send message'));
    await tester.pumpAndSettle();
    expect(
      app.account.calls.where((c) => c.startsWith('contactSupport')),
      isNotEmpty,
    );
    await tester.ensureVisible(find.text('Your messages'));
    await tester.tap(find.text('Your messages'));
    await tester.pumpAndSettle();
    expect(_path(app), '/account/messages');
  });

  testWidgets('while it waits there is a way to write and to delete', (
    tester,
  ) async {
    final app = _app();
    await app.pump(tester);
    for (final row in ['Contact us', 'Your messages', 'Delete my account']) {
      expect(find.text(row), findsOneWidget);
    }
    await tester.ensureVisible(find.text('Contact us'));
    await tester.tap(find.text('Contact us'));
    await tester.pumpAndSettle();
    expect(_path(app), '/account/contact');
  });

  testWidgets('sign out leaves', (tester) async {
    final app = _app();
    await app.pump(tester);
    await tester.ensureVisible(find.text('Sign out'));
    await tester.tap(find.text('Sign out'));
    await tester.pumpAndSettle();
    expect(_path(app), '/welcome');
  });

  testWidgets('a failure to load can be tried again', (tester) async {
    final app = _app();
    app.profile.failWith = const ServerError(retryable: false, code: 'oops');
    await app.pump(tester);
    expect(find.text('Try again'), findsOneWidget);
    app.profile.failWith = null;
    await tester.tap(find.text('Try again'));
    await tester.pumpAndSettle();
    expect(find.text('Thank you, Asha.'), findsOneWidget);
  });

  group('fits every window', () {
    for (final device in [
      Devices.small,
      Devices.phone,
      Devices.foldFlat,
      Devices.landscape,
    ]) {
      for (final scale in [1.0, 2.0]) {
        for (final state in ['profile_submitted', 'rejected']) {
          testWidgets('$state on $device at $scale', (tester) async {
            tester.platformDispatcher.textScaleFactorTestValue = scale;
            addTearDown(tester.platformDispatcher.clearAllTestValues);
            final semantics = tester.ensureSemantics();
            final app = _app(state: state, note: 'Change one photo. ' * 4);
            app.push.status = PushPermission.notAsked;
            app.profile.photoList = [_photo('a', 0, 'rejected', 'Too dark.')];
            await app.pump(tester, on: device);
            expectNoBareText(tester);
            await expectLater(
              tester,
              meetsGuideline(androidTapTargetGuideline),
            );
            await expectLater(
              tester,
              meetsGuideline(labeledTapTargetGuideline),
            );
            semantics.dispose();
          });
        }
      }
    }
  });
}
