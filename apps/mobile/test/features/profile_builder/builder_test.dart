import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:material_ui/material_ui.dart';
import 'package:mila/core/errors.dart';
import 'package:mila/data/providers.dart';
import 'package:mila/ui/components/button.dart';

import '../../support/app.dart';
import '../../support/devices.dart';
import '../../support/json.dart';
import '../../support/surfaces.dart';
import '../onboarding_support.dart' show goTo;

OwnPhoto _photo(
  String id,
  int position, {
  String moderation = 'pending',
  String? reason,
}) => OwnPhoto.fromJson({
  'id': id,
  'storage_path': '$userId/$id.jpg',
  'position': position,
  'width': 1080,
  'height': 1350,
  'has_face': null,
  'matches_selfie': null,
  'moderation': moderation,
  'created_at': '2026-12-20T10:00:00+00:00',
  'rejection_reason': reason,
});

ProfilePrompt _answer(int position, {String moderation = 'pending'}) =>
    ProfilePrompt.fromJson({
      'id': 'answer-$position',
      'prompt_id': 'p$position',
      'answer': 'A long enough answer number $position.',
      'position': position,
      'moderation': moderation,
      'rejection_reason': null,
      'created_at': '2026-12-20T10:00:00+00:00',
      'updated_at': '2026-12-20T10:00:00+00:00',
    });

final List<Prompt> _prompts = [
  for (var i = 0; i < 5; i++)
    Prompt.fromJson({
      'id': 'p$i',
      'question': 'Question number $i',
      'category': 'life',
      'sort': i,
    }),
];

Uint8List _jpeg(int width, int height) =>
    img.encodeJpg(img.Image(width: width, height: height));

TestApp _app({
  String state = 'interview_done',
  List<OwnPhoto> photos = const [],
  List<ProfilePrompt> answers = const [],
}) {
  final app = TestApp.member();
  app.onboarding.current = Onboarding.fromJson(
    onboardingJson(state, switch (state) {
      'interview_done' => '/onboarding/profile',
      'rejected' => '/onboarding/review',
      _ => '/intros',
    }),
  );
  app.profile
    ..profile = OwnProfile.fromJson(profileJson(state: state))
    ..photoList = [...photos]
    ..promptList = _prompts
    ..myPromptList = [...answers];
  return app;
}

List<OwnPhoto> _three() => [_photo('a', 0), _photo('b', 1), _photo('c', 2)];

List<ProfilePrompt> _allAnswers() => [_answer(0), _answer(1), _answer(2)];

/// Lets work done off the test's clock (the crop) finish.
Future<void> _settleReal(WidgetTester tester, bool Function() done) async {
  for (var i = 0; i < 200 && !done(); i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 20)),
    );
    await tester.pump(const Duration(milliseconds: 100));
  }
  expect(done(), isTrue);
}

/// Waits for the picture to be read, which is when it can be used.
Future<void> _cropReady(WidgetTester tester) => _settleReal(
  tester,
  () => tester
      .widgetList<MilaButton>(find.byType(MilaButton))
      .any((b) => b.label == 'Use photo' && b.onPressed != null),
);

/// Where the screen on top is, including one opened over another.
String _at(TestApp app) => app.router.state.uri.path;

Future<void> _tap(WidgetTester tester, Finder finder) async {
  await tester.ensureVisible(finder);
  await tester.pumpAndSettle();
  await tester.tap(finder);
  await tester.pumpAndSettle();
}

Future<void> _choosePhoto(WidgetTester tester) async {
  await _tap(tester, find.bySemanticsLabel('Add a photo').first);
  await tester.tap(find.text('Choose from library'));
  // The crop screen is never at rest while it reads the picture.
  await tester.pump(const Duration(milliseconds: 400));
  await tester.pump(const Duration(milliseconds: 400));
}

void main() {
  testWidgets('an empty profile says what is needed', (tester) async {
    final app = _app();
    await app.pump(tester);

    expect(app.location, '/onboarding/profile');
    expect(find.text('Show them who you are.'), findsOneWidget);
    expect(find.text('Prompt 1'), findsOneWidget);
    expect(find.text('To do'), findsNWidgets(3));
    final send = tester.widget<Text>(find.text('Send for review'));
    expect(send, isNotNull);

    await tester.tap(find.text('Send for review'), warnIfMissed: false);
    await tester.pumpAndSettle();
    expect(app.profile.calls, isNot(contains('submitProfile')));
  });

  testWidgets('has a way back, help, and a way out', (tester) async {
    final app = _app();
    await app.pump(tester);
    await _tap(tester, find.text('Help'));
    for (final way in [
      'Email us',
      'Updates',
      'Sign out',
      'Delete my account',
    ]) {
      expect(find.text(way), findsOneWidget);
    }
    await _tap(tester, find.text('Delete my account'));
    expect(_at(app), '/account/delete');
    expect(find.text('Type DELETE to confirm'), findsWidgets);
    await _tap(tester, find.byTooltip('Back'));

    await _tap(tester, find.byTooltip('Back'));
    expect(_at(app), '/onboarding/preferences');
  });

  testWidgets('a photo is chosen, cropped to 4:5 and uploaded', (tester) async {
    final app = _app();
    app.picker.photo = _jpeg(900, 1200);
    await app.pump(tester);

    await _choosePhoto(tester);
    expect(_at(app), '/onboarding/profile/crop');
    final use = find.text('Use photo');
    expect(use, findsOneWidget);
    await _cropReady(tester);
    await tester.tap(use);
    await _settleReal(
      tester,
      () => app.profile.calls.contains('uploadPhoto 0'),
    );
    await tester.pumpAndSettle();
    expect(_at(app), '/onboarding/profile');
  });

  testWidgets('a picture too small for a sharp crop is refused kindly', (
    tester,
  ) async {
    final app = _app();
    app.picker.photo = _jpeg(600, 800);
    await app.pump(tester);
    await _choosePhoto(tester);
    await tester.pumpAndSettle();

    expect(app.location, '/onboarding/profile');
    expect(
      find.text('That photo is too small. Choose a larger, sharper one.'),
      findsOneWidget,
    );
  });

  testWidgets('while changes are asked for, nothing says it is in review', (
    tester,
  ) async {
    final app = _app(
      state: 'rejected',
      photos: [_photo('a', 0), _photo('b', 1), _photo('c', 2)],
      answers: _allAnswers(),
    );
    await app.pump(tester);
    await goTo(tester, app, '/onboarding/profile');
    expect(find.textContaining('In review'), findsNothing);
    expect(find.textContaining('Not reviewed yet'), findsWidgets);
  });

  testWidgets('why a photo was not added is scrolled into view', (
    tester,
  ) async {
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    final app = _app();
    app.picker.photo = _jpeg(600, 800);
    await app.pump(tester, on: Devices.compact);
    await _choosePhoto(tester);
    await tester.pumpAndSettle();

    final said = find.text(
      'That photo is too small. Choose a larger, sharper one.',
    );
    // Above the button that stays at the foot of the screen.
    final button = find.widgetWithText(MilaButton, 'Send for review');
    expect(
      tester.getRect(said).bottom,
      lessThanOrEqualTo(tester.getRect(button).top),
    );
  });

  testWidgets('a file that is not a picture is said to be so', (tester) async {
    final app = _app();
    app.picker.photo = Uint8List.fromList([1, 2, 3, 4]);
    await app.pump(tester);
    await _choosePhoto(tester);
    await tester.pumpAndSettle();

    expect(
      find.text("We can't read that file. Choose a JPEG or PNG photo."),
      findsOneWidget,
    );
  });

  testWidgets('a photo the server refuses says why', (tester) async {
    final app = _app();
    app.picker.photo = _jpeg(900, 1200);
    app.profile.upload = PhotoUploadResult.fromJson(const {
      'moderation': 'rejected',
      'reason': 'no_face',
    });
    await app.pump(tester);
    await _choosePhoto(tester);
    await _cropReady(tester);
    await tester.tap(find.text('Use photo'));
    await _settleReal(
      tester,
      () => app.profile.calls.contains('uploadPhoto 0'),
    );
    await tester.pumpAndSettle();

    final refusal = find.text(
      "We couldn't find a face. Your first photo needs to show yours.",
    );
    expect(refusal, findsOneWidget);
    await _tap(tester, find.text('Discard'));
    expect(refusal, findsNothing);
  });

  testWidgets('a failed upload can be tried again', (tester) async {
    final app = _app();
    app.picker.photo = _jpeg(900, 1200);
    await app.pump(tester);
    await _choosePhoto(tester);
    await _cropReady(tester);
    app.profile.failWith = const NetworkError();
    await tester.tap(find.text('Use photo'));
    await _settleReal(
      tester,
      () => find.text("Didn't upload").evaluate().isNotEmpty,
    );

    app.profile.failWith = null;
    await _tap(tester, find.text('Try again').last);
    expect(app.profile.calls, contains('uploadPhoto 0'));
    expect(find.text("Didn't upload"), findsNothing);
  });

  testWidgets('photos are reordered and removed from their menu', (
    tester,
  ) async {
    final app = _app(photos: [_photo('a', 0), _photo('b', 1)]);
    await app.pump(tester);

    await _tap(tester, find.bySemanticsLabel(RegExp('^Photo 1, Main')));
    await tester.tap(find.text('Move later'));
    await tester.pumpAndSettle();
    expect(app.profile.calls, contains('reorderPhotos b,a'));

    await _tap(tester, find.bySemanticsLabel(RegExp('^Photo 2')));
    await tester.tap(find.text('Remove photo'));
    await tester.pumpAndSettle();
    expect(app.profile.calls, contains('deletePhoto b'));
  });

  testWidgets('a photo can be dragged to another place', (tester) async {
    final app = _app(photos: [_photo('a', 0), _photo('b', 1)]);
    await app.pump(tester);

    final first = tester.getCenter(
      find.bySemanticsLabel(RegExp('^Photo 1, Main')),
    );
    final gesture = await tester.startGesture(
      tester.getCenter(find.bySemanticsLabel(RegExp('^Photo 2'))),
    );
    await tester.pump(const Duration(milliseconds: 600));
    await gesture.moveTo(first);
    await tester.pump();
    await gesture.up();
    await tester.pumpAndSettle();

    expect(app.profile.calls, contains('reorderPhotos b,a'));
  });

  testWidgets('the refusal to reorder is said', (tester) async {
    final app = _app(photos: [_photo('a', 0), _photo('b', 1)]);
    await app.pump(tester);
    await _tap(tester, find.bySemanticsLabel(RegExp('^Photo 2')));
    app.profile.failWith = const RuleError(
      'no_face',
      message: 'Your first photo has to show your face.',
    );
    await tester.tap(find.text('Make main photo'));
    await tester.pumpAndSettle();
    expect(find.text('Your first photo has to show your face.'), findsWidgets);
  });

  testWidgets('a prompt is picked, written and saved', (tester) async {
    final app = _app(answers: [_answer(1)]);
    await app.pump(tester);
    await _tap(tester, find.text('Prompt 1'));
    expect(_at(app), '/onboarding/profile/prompt/1');

    await tester.tap(find.text('Choose a prompt'));
    await tester.pumpAndSettle();
    // The one already used elsewhere is not offered.
    expect(find.text('Question number 1'), findsNothing);
    await tester.tap(find.text('Question number 2'));
    await tester.pumpAndSettle();

    await tester.enterText(find.byType(EditableText), 'Too short');
    await tester.pumpAndSettle();
    await tester.tap(find.text('Save'), warnIfMissed: false);
    await tester.pumpAndSettle();
    expect(app.profile.calls, isNot(contains('savePrompt 0 p2')));

    await tester.enterText(
      find.byType(EditableText),
      'Long walks after the first rain.',
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    expect(app.profile.calls, contains('savePrompt 0 p2'));
    expect(_at(app), '/onboarding/profile');
  });

  testWidgets('a turned down answer says why where it is rewritten', (
    tester,
  ) async {
    final app = _app(
      state: 'active',
      answers: [
        ProfilePrompt.fromJson({
          'id': 'answer-1',
          'prompt_id': 'p1',
          'answer': 'A long enough answer number 1.',
          'position': 1,
          'moderation': 'rejected',
          'rejection_reason': 'Please leave the rude word out.',
          'created_at': '2026-12-20T10:00:00+00:00',
          'updated_at': '2026-12-20T10:00:00+00:00',
        }),
        _answer(2, moderation: 'approved'),
      ],
    );
    await app.pump(tester);
    app.router.go('/you/edit/prompt/2');
    await tester.pumpAndSettle();
    expect(find.text('Please leave the rude word out.'), findsOneWidget);
    // Still there while it is being rewritten.
    await tester.enterText(
      find.byType(TextField),
      'A kinder answer than that.',
    );
    await tester.pumpAndSettle();
    expect(find.text('Please leave the rude word out.'), findsOneWidget);

    app.router.go('/you/edit/prompt/3');
    await tester.pumpAndSettle();
    expect(find.text('Please leave the rude word out.'), findsNothing);
    expect(find.text('Not accepted'), findsNothing);
  });

  testWidgets('contact details in an answer are refused in words', (
    tester,
  ) async {
    final app = _app(answers: [_answer(0)]);
    await app.pump(tester);
    app.router.go('/onboarding/profile/prompt/1');
    await tester.pumpAndSettle();
    app.profile.failWith = const RuleError(
      'contains_contact_details',
      message: 'Leave out phone numbers and handles.',
    );
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    expect(find.text('Leave out phone numbers and handles.'), findsOneWidget);
  });

  testWidgets('a full profile is sent and goes to review', (tester) async {
    final app = _app(photos: _three(), answers: _allAnswers());
    await app.pump(tester);
    app.onboarding.current = Onboarding.fromJson(
      onboardingJson('profile_submitted', '/onboarding/review'),
    );

    await tester.tap(find.text('Send for review'));
    await tester.pumpAndSettle();

    expect(app.profile.calls, contains('submitProfile'));
    expect(app.location, '/onboarding/review');
  });

  testWidgets('a refusal to send is shown by the button', (tester) async {
    final app = _app(photos: _three(), answers: _allAnswers());
    await app.pump(tester);
    app.profile.failWith = const RuleError(
      'pending_moderation',
      message: 'Wait until your photos have been checked.',
    );
    await tester.tap(find.text('Send for review'));
    await tester.pumpAndSettle();

    expect(
      find.text('Wait until your photos have been checked.'),
      findsWidgets,
    );
    expect(app.location, '/onboarding/profile');
  });

  testWidgets('a profile refused for good cannot be sent again', (
    tester,
  ) async {
    final app = _app(
      state: 'rejected',
      photos: _three(),
      answers: _allAnswers(),
    );
    app.onboarding.current = Onboarding.fromJson(
      onboardingJson('rejected', '/onboarding/review'),
    );
    app.profile.profile = OwnProfile.fromJson({
      ...profileJson(state: 'rejected'),
      'rejected_final_at': '2026-12-22T10:00:00+00:00',
    });
    await app.pump(tester);
    app.router.go('/onboarding/profile');
    await tester.pumpAndSettle();
    expect(_at(app), '/onboarding/profile');
    expect(find.text('Send again'), findsNothing);
    expect(
      find.textContaining("We can't accept this profile."),
      findsOneWidget,
    );
    await tester.tap(find.text('Write to us'));
    await tester.pumpAndSettle();
    expect(_at(app), '/account/contact');
  });

  testWidgets('a turned down profile can have its job changed', (tester) async {
    final app = _app(
      state: 'rejected',
      photos: _three(),
      answers: _allAnswers(),
    );
    app.onboarding.current = Onboarding.fromJson(
      onboardingJson('rejected', '/onboarding/review'),
    );
    app.profile.profile = OwnProfile.fromJson({
      ...profileJson(state: 'rejected'),
      'job_title': 'Prince of Everything',
    });
    await app.pump(tester);
    app.router.go('/onboarding/profile');
    await tester.pumpAndSettle();

    await _tap(tester, find.text('More about you'));
    expect(_at(app), '/onboarding/profile/basics/5');
    final job = find.widgetWithText(TextField, 'Prince of Everything');
    await tester.ensureVisible(job);
    await tester.enterText(job, 'Accountant');
    await _tap(tester, find.text('Save'));

    expect(app.onboarding.updates.single.toJson()['job_title'], 'Accountant');
    expect(_at(app), '/onboarding/profile');
    expect(find.text('Send again'), findsOneWidget);
  });

  testWidgets('nothing extra is asked while the profile is first made', (
    tester,
  ) async {
    final app = _app();
    await app.pump(tester);
    expect(find.text('More about you'), findsNothing);
  });

  testWidgets('the preview shows the profile as it will be', (tester) async {
    final app = _app(photos: _three(), answers: _allAnswers());
    await app.pump(tester);
    await _tap(tester, find.text('Preview'));

    expect(_at(app), '/onboarding/preview');
    expect(
      find.textContaining('This is how others will see you.'),
      findsOneWidget,
    );
    expect(find.text('Question number 0'), findsOneWidget);
    expect(find.text('Yes to this'), findsNothing);
    expect(find.text('Send for review'), findsOneWidget);
  });

  testWidgets('a member edits, and sees what others see now', (tester) async {
    final app = _app(state: 'active', photos: _three(), answers: _allAnswers());
    app.profile.previewProfile = PublicProfile.fromJson({
      ...publicProfileJson(),
      'intro': null,
    });
    await app.pump(tester);
    app.router.go('/you/edit');
    await tester.pumpAndSettle();

    expect(
      find.text('We check changes before others see them.'),
      findsOneWidget,
    );
    expect(find.text('Send for review'), findsNothing);
    await tester.ensureVisible(find.text('Preview'));
    await tester.pumpAndSettle();
    expect(find.text('More about you'), findsOneWidget);

    await _tap(tester, find.text('Preview'));
    expect(_at(app), '/you/edit/preview');
    expect(app.profile.calls, contains('preview'));
    expect(find.text('Morning chai.'), findsOneWidget);
  });

  testWidgets('a member is told what others see while a change is checked', (
    tester,
  ) async {
    final app = _app(
      state: 'active',
      photos: [
        for (var i = 0; i < 3; i++) _photo('p$i', i, moderation: 'approved'),
      ],
      answers: [for (var i = 0; i < 3; i++) _answer(i, moderation: 'approved')],
    );
    app.profile.previewProfile = PublicProfile.fromJson({
      ...publicProfileJson(),
      'intro': null,
      'changes_held': true,
    });
    await app.pump(tester);
    app.router.go('/you/edit/prompt/1');
    await tester.pumpAndSettle();
    final note = find.text(
      "Others see your approved answer until we've checked the new one.",
    );
    expect(note, findsNothing);
    await tester.enterText(find.byType(TextField), 'Something else entirely.');
    await tester.pumpAndSettle();
    expect(note, findsOneWidget);

    app.router.go('/you/edit/preview');
    await tester.pumpAndSettle();
    expect(
      find.textContaining('Until then others see what was approved.'),
      findsOneWidget,
    );
  });

  testWidgets('a turned down photo is marked while editing', (tester) async {
    final app = _app(
      state: 'active',
      photos: [
        _photo('a', 0, moderation: 'approved'),
        _photo('b', 1, moderation: 'rejected', reason: 'Too dark to see.'),
      ],
    );
    await app.pump(tester);
    app.router.go('/you/edit');
    await tester.pumpAndSettle();
    expect(find.text('Photo 2: Too dark to see.'), findsOneWidget);
    expect(find.text('Not accepted'), findsOneWidget);
  });

  testWidgets('a failure to load can be tried again', (tester) async {
    final app = _app();
    app.profile.failWith = const ServerError(retryable: false, code: 'oops');
    await app.pump(tester);
    expect(find.text('Try again'), findsOneWidget);
    app.profile.failWith = null;
    await tester.tap(find.text('Try again'));
    await tester.pumpAndSettle();
    expect(find.text('Show them who you are.'), findsOneWidget);
  });

  group('fits every window', () {
    for (final device in [
      Devices.small,
      Devices.phone,
      Devices.foldFlat,
      Devices.landscape,
    ]) {
      for (final scale in [1.0, 2.0]) {
        testWidgets('$device at $scale', (tester) async {
          tester.platformDispatcher.textScaleFactorTestValue = scale;
          addTearDown(tester.platformDispatcher.clearAllTestValues);
          final semantics = tester.ensureSemantics();
          final app = _app(photos: _three(), answers: _allAnswers());
          app.picker.photo = _jpeg(900, 1200);
          await app.pump(tester, on: device);
          await expectLater(tester, meetsGuideline(androidTapTargetGuideline));
          await expectLater(tester, meetsGuideline(labeledTapTargetGuideline));

          app.router.go('/onboarding/profile/prompt/2');
          await tester.pumpAndSettle();
          expectNoBareText(tester);
          await expectLater(tester, meetsGuideline(labeledTapTargetGuideline));

          app.router.go('/onboarding/preview');
          await tester.pumpAndSettle();
          expectNoBareText(tester);
          await expectLater(tester, meetsGuideline(labeledTapTargetGuideline));

          app.router.go('/onboarding/profile');
          await tester.pumpAndSettle();
          expectNoBareText(tester);
          await _choosePhoto(tester);
          await _cropReady(tester);
          expectNoBareText(tester);
          expect(find.text('Use photo'), findsOneWidget);
          expect(tester.takeException(), isNull);
          semantics.dispose();
        });
      }
    }
  });
}
