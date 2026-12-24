import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mila/app/links.dart';
import 'package:mila/core/errors.dart';
import 'package:mila/domain/interview.dart';
import 'package:mila/domain/person.dart';
import 'package:mila/domain/profile.dart';
import 'package:mila/features/basics/data/intro_rules.dart';
import 'package:mila/ui/mila_ui.dart';

import '../../support/app.dart';
import '../../support/json.dart';
import '../onboarding_support.dart';

final class _Rules implements IntroRules {
  bool sameGender = false;

  @override
  Future<bool> sameGenderOpen(String? cityCode) async => sameGender;
}

/// A verified person whose profile has what [has] says, and keeps what is
/// saved.
TestApp _app({
  Map<String, Object?> has = const {},
  _Rules? rules,
  String state = 'id_verified',
}) {
  final row = <String, Object?>{
    ...profileJson(state: state),
    'first_name': '',
    'gender': null,
    'interested_in': <String>[],
    'city_code': null,
    'area_id': null,
    'intent': null,
    'height_cm': null,
    'languages': <String>[],
    'diet': null,
    'smoking': null,
    'wants_children': null,
    ...has,
  };
  final app = appAt(state, '/onboarding/basics')
    ..config.config = configWith()
    ..profile.profile = OwnProfile.fromJson(row)
    ..onboarding.areaList = [
      Area.fromJson(const {
        'id': 'area-1',
        'city_code': 'pune',
        'name': 'Kothrud',
      }),
      Area.fromJson(const {
        'id': 'area-2',
        'city_code': 'pune',
        'name': 'Baner',
      }),
    ];
  app.extra.add(introRulesProvider.overrideWithValue(rules ?? _Rules()));
  app.onboarding.onUpdate = (changes) {
    row.addAll(changes.toJson().cast<String, Object?>());
    app.profile.profile = OwnProfile.fromJson(row);
    if (app.profile.profile.firstMissingBasicsStep == null &&
        state == 'id_verified') {
      app.onboarding.current = onboardingAt(
        'id_verified',
        '/onboarding/interview/1',
      );
    }
  };
  return app;
}

const _named = {'first_name': 'Asha', 'gender': 'woman'};
const Map<String, Object> _interested = {
  ..._named,
  'interested_in': ['man'],
};
const Map<String, Object> _placed = {
  ..._interested,
  'city_code': 'pune',
  'area_id': 'area-1',
};
const Map<String, Object> _done = {..._placed, 'intent': 'serious'};

MilaButton _button(WidgetTester tester, String label) =>
    tester.widget<MilaButton>(find.widgetWithText(MilaButton, label));

void main() {
  testWidgets('a verified person fills the five steps in turn', (tester) async {
    final app = _app();
    await app.pump(tester);
    expect(app.location, Paths.basics(1));
    expect(_button(tester, 'Next').onPressed, isNull);

    await tester.enterText(find.byType(TextField), '  Asha ');
    await tapOn(tester, find.text('Woman'));
    await tapOn(tester, find.text('Next'));
    // What can't be changed later is asked about once.
    expect(find.text('You are: Woman'), findsOneWidget);
    await tapOn(tester, find.text("Yes, that's right"));
    expect(app.onboarding.updates.last.toJson(), {
      'first_name': 'Asha',
      'gender': 'woman',
    });
    expect(app.location, Paths.basics(2));

    await tapOn(tester, find.text('Men'));
    await tapOn(tester, find.text('Next'));
    expect(app.onboarding.updates.last.toJson(), {
      'interested_in': ['man'],
    });
    expect(app.location, Paths.basics(3));

    await tapOn(tester, find.text('Pune'));
    await tapOn(tester, find.text('Choose'));
    await tapOn(tester, find.text('Baner'));
    await tapOn(tester, find.text('Next'));
    expect(find.text('You live in Pune'), findsOneWidget);
    await tapOn(tester, find.text("Yes, that's right"));
    expect(app.onboarding.updates.last.toJson(), {
      'area_id': 'area-2',
      'city_code': 'pune',
    });
    expect(app.location, Paths.basics(4));

    await tapOn(tester, find.text('Something serious'));
    await tapOn(tester, find.text('Next'));
    expect(app.onboarding.updates.last.toJson(), {'intent': 'serious'});
    expect(app.location, Paths.basics(5));

    await tapOn(tester, find.text('Skip for now'));
    expect(app.location, Paths.interview(1));
  });

  for (final (has, step) in [(_named, 2), (_interested, 3), (_placed, 4)]) {
    testWidgets('closing and opening again resumes at step $step', (
      tester,
    ) async {
      final app = _app(has: has);
      await app.pump(tester);
      expect(app.location, Paths.basics(step));
    });
  }

  testWidgets('earlier steps can be gone back to, later ones not', (
    tester,
  ) async {
    final app = _app(has: _interested);
    await app.pump(tester);
    await goTo(tester, app, Paths.basics(5));
    expect(app.location, Paths.basics(3));

    await tester.tap(find.byTooltip('Back'));
    await tester.pumpAndSettle();
    expect(app.location, Paths.basics(2));
    // What was saved is still ticked.
    expect(
      tester.widget<CheckRow>(find.byType(CheckRow).at(1)).checked,
      isTrue,
    );
  });

  testWidgets('a name is letters, in any script', (tester) async {
    final app = _app();
    await app.pump(tester);
    await tapOn(tester, find.text('Woman'));
    final name = find.byType(TextField);
    const refusal = 'Use letters only, without numbers or emoji.';
    for (final typed in ['😎 123', '12345', 'Asha2', 'Asha ❤', '...']) {
      await tester.enterText(name, typed);
      await tester.pumpAndSettle();
      expect(find.text(refusal), findsOneWidget, reason: typed);
      expect(_button(tester, 'Next').onPressed, isNull, reason: typed);
    }
    for (final typed in [
      'Mary-Jane',
      "O'Brien",
      'D’Souza',
      'A. R.',
      'José',
      'अनीता',
      'ரவி',
    ]) {
      await tester.enterText(name, typed);
      await tester.pumpAndSettle();
      expect(find.text(refusal), findsNothing, reason: typed);
      expect(_button(tester, 'Next').onPressed, isNotNull, reason: typed);
    }
  });

  for (final state in ['id_verified', 'interview_done']) {
    testWidgets('a mistaken gender can be put right ($state)', (tester) async {
      // The waitlist's answer, or a stray tap here.
      final app = _app(has: _named, state: state);
      if (state == 'interview_done') {
        app.onboarding.current = onboardingAt(state, '/onboarding/profile');
      }
      await app.pump(tester);
      await goTo(tester, app, Paths.basics(1));
      expect(
        tester
            .widget<RadioRow>(find.widgetWithText(RadioRow, 'Woman'))
            .selected,
        isTrue,
      );
      await tapOn(tester, find.text('Man'));
      await tapOn(tester, find.text('Next'));
      expect(find.text('You are: Man'), findsOneWidget);
      expect(
        find.text('You can change this until your profile is sent for review.'),
        findsOneWidget,
      );
      await tapOn(tester, find.text("Yes, that's right"));
      expect(app.onboarding.updates.single.toJson()['gender'], 'man');
    });
  }

  testWidgets('a gender left as it was is neither asked about nor sent', (
    tester,
  ) async {
    final app = _app(has: _named);
    await app.pump(tester);
    await goTo(tester, app, Paths.basics(1));
    await tapOn(tester, find.text('Next'));
    expect(app.onboarding.updates.single.toJson(), {'first_name': 'Asha'});
    expect(app.location, Paths.basics(2));
  });

  testWidgets('after review a gender is shown, with the way to ask', (
    tester,
  ) async {
    final app = _app(has: _done, state: 'rejected')
      ..onboarding.current = onboardingAt('rejected', '/onboarding/review');
    await app.pump(tester);
    await goTo(tester, app, Paths.profileBasics(1));
    expect(find.byType(RadioRow), findsNothing);
    expect(find.text('Woman'), findsOneWidget);
    expect(find.textContaining("can't be changed once"), findsOneWidget);
    await tapOn(tester, find.text('Contact us'));
    expect(app.router.state.uri.path, Paths.earlyContact);
  });

  testWidgets('going back from the question saves nothing', (tester) async {
    final app = _app();
    await app.pump(tester);
    await tester.enterText(find.byType(TextField), 'Asha');
    await tapOn(tester, find.text('Man'));
    await tapOn(tester, find.text('Next'));
    await tapOn(tester, find.text('Go back'));
    expect(app.onboarding.updates, isEmpty);
    expect(app.location, Paths.basics(1));
  });

  testWidgets('a failed save says why and stays', (tester) async {
    final app = _app(has: _named);
    await app.pump(tester);
    await tapOn(tester, find.text('Men'));
    app.onboarding.failWith = const NetworkError();
    await tapOn(tester, find.text('Next'));
    expect(find.textContaining('connection'), findsOneWidget);
    expect(app.location, Paths.basics(2));
  });

  testWidgets('says when same-gender introductions are not open', (
    tester,
  ) async {
    final app = _app(has: _named);
    await app.pump(tester);
    await tapOn(tester, find.text('Women'));
    expect(find.textContaining("won't get introductions yet"), findsOneWidget);
    await tapOn(tester, find.text('Men'));
    expect(
      find.text('For now, Mila introduces people of different genders.'),
      findsOneWidget,
    );
  });

  testWidgets('says nothing when they are open', (tester) async {
    final app = _app(has: _named, rules: _Rules()..sameGender = true);
    await app.pump(tester);
    await tapOn(tester, find.text('Women'));
    expect(find.textContaining('different genders'), findsNothing);
  });

  testWidgets('a city with no areas says so', (tester) async {
    final app = _app(has: _interested)..onboarding.areaList = [];
    await app.pump(tester);
    await tapOn(tester, find.text('Pune'));
    expect(find.text('No areas yet'), findsOneWidget);
    expect(_button(tester, 'Next').onPressed, isNull);
  });

  testWidgets('a failed load of the profile can be retried', (tester) async {
    final app = _app(has: _done, state: 'active')
      ..onboarding.current = onboardingAt('active', '/intros');
    await app.pump(tester);
    app.profile.failWith = const ServerError();
    await goTo(tester, app, Paths.editBasics(1));
    expect(find.byType(ErrorBlock), findsOneWidget);
    app.profile.failWith = null;
    await tapOn(tester, find.text('Try again'));
    expect(find.text('About you'), findsOneWidget);
  });

  testWidgets('a height is found as people write it, and the list opens in '
      'the middle', (tester) async {
    final semantics = tester.ensureSemantics();
    final app = _app(has: _done)
      ..onboarding.current = onboardingAt(
        'id_verified',
        '/onboarding/interview/1',
      );
    await app.pump(tester);
    await goTo(tester, app, Paths.basics(5));
    await tapOn(tester, find.text('Height'));
    expect(find.text('165 cm (5 ft 5 in)'), findsOneWidget);
    expect(find.text('120 cm (3 ft 11 in)'), findsNothing);

    final search = find.byType(EditableText).last;
    // The name and the node stay put while typing: on the web either one
    // changing swaps the input, and the letter just typed is lost.
    final empty = tester.getSemantics(search);
    final node = (empty.id, empty.label);
    await tester.enterText(search, '5');
    await tester.pumpAndSettle();
    final typed = tester.getSemantics(search);
    expect((typed.id, typed.label), node);
    await tester.enterText(search, '');
    await tester.pumpAndSettle();
    for (final written in ["5'4", '5’4"', '5 ft 4 in', '5 feet 4', '5.4']) {
      await tester.enterText(search, written);
      await tester.pumpAndSettle();
      expect(find.text('163 cm (5 ft 4 in)'), findsOneWidget, reason: written);
      expect(find.textContaining('5 ft 6'), findsNothing, reason: written);
    }
    // Typed into, the box keeps its name.
    expect(tester.getSemantics(search).label, contains('Search'));
    await tester.enterText(search, '5 feet');
    await tester.pumpAndSettle();
    expect(find.text('153 cm (5 ft 0 in)'), findsOneWidget);
    semantics.dispose();
  });

  for (final detail in const [
    'Leave out phone numbers, handles and links.',
    'Leave out phone numbers, handles and links. Take out "98100 00201".',
  ]) {
    testWidgets('a refused detail is shown at its field: $detail', (
      tester,
    ) async {
      final app = _app(has: _done)
        ..onboarding.current = onboardingAt(
          'id_verified',
          '/onboarding/interview/1',
        );
      await app.pump(tester);
      await goTo(tester, app, Paths.basics(5));
      app.onboarding.failWith = RuleError(
        'contains_contact_details',
        message: detail,
      );
      Finder field(String label) => find.widgetWithText(MilaField, label);
      final job = find.descendant(
        of: field('Job title'),
        matching: find.byType(TextField),
      );
      await tester.ensureVisible(job);
      await tester.enterText(job, 'Call 98100 00201');
      await tapOn(tester, find.text('Save and continue'));

      expect(
        find.descendant(of: field('Job title'), matching: find.text(detail)),
        findsOneWidget,
      );
      expect(find.text('Look at Job title above.'), findsOneWidget);
      expect(
        find.descendant(of: field('Company'), matching: find.text(detail)),
        findsNothing,
      );
      await tester.enterText(job, 'Designer');
      await tester.pumpAndSettle();
      expect(find.text(detail), findsNothing);
    });
  }

  testWidgets('the optional step saves what was chosen', (tester) async {
    final app = _app(has: _done)
      ..onboarding.current = onboardingAt(
        'id_verified',
        '/onboarding/interview/1',
      );
    await app.pump(tester);
    await goTo(tester, app, Paths.basics(5));

    await tapOn(tester, find.text('Height'));
    await tester.enterText(find.byType(TextField).last, '172 cm');
    await tester.pumpAndSettle();
    await tapOn(tester, find.text('172 cm (5 ft 8 in)'));
    await tapOn(tester, find.text('Languages'));
    await tapOn(tester, find.text('English'));
    await tapOn(tester, find.text('Hindi'));
    await tapOn(tester, find.text('Done'));
    await tapOn(tester, find.text('Religion'));
    await tapOn(tester, find.text('Jain').last);
    await tapOn(tester, find.text('Vegetarian'));
    await tapOn(tester, find.text('Never').first);
    await tester.enterText(
      find.descendant(
        of: find.widgetWithText(MilaField, 'Job title'),
        matching: find.byType(TextField),
      ),
      'Teacher',
    );
    await tapOn(tester, find.text('Save and continue'));

    final sent = app.onboarding.updates.single.toJson();
    expect(sent['height_cm'], 172);
    expect(sent['languages'], ['English', 'Hindi']);
    expect(sent['religion'], 'Jain');
    expect(sent['diet'], 'veg');
    expect(sent['smoking'], 'never');
    expect(sent['job_title'], 'Teacher');
    expect(sent['company'], isNull);
    expect(app.location, Paths.interview(1));
  });

  testWidgets('a member edits a step and returns to the editor', (
    tester,
  ) async {
    final app = _app(has: _done, state: 'active')
      ..onboarding.current = onboardingAt('active', '/intros');
    await app.pump(tester);
    await goTo(tester, app, Paths.editBasics(1));
    // Both are fixed for a member.
    expect(tester.widget<TextField>(find.byType(TextField)).enabled, isFalse);
    expect(find.textContaining('contact support'), findsWidgets);
    expect(find.text('Contact us'), findsOneWidget);
    await tapOn(tester, find.text('Save'));
    expect(app.onboarding.updates.single.isEmpty, isTrue);
    expect(app.location, Paths.edit);
  });

  testWidgets('a detail waiting to be checked is marked in review', (
    tester,
  ) async {
    final app =
        _app(
            has: {..._done, 'job_title': 'Designer', 'company': 'Acme'},
            state: 'active',
          )
          ..onboarding.current = onboardingAt('active', '/intros')
          // What others still see: the job from before, the same company.
          ..profile.previewProfile = PublicProfile.fromJson({
            ...publicProfileJson(),
            'basics': {
              ...publicProfileJson()['basics']! as Map<String, Object?>,
              'job_title': 'Student',
              'company': 'Acme',
            },
          });
    await app.pump(tester);
    await goTo(tester, app, Paths.editBasics(5));
    Finder marked(String label) => find.descendant(
      of: find.widgetWithText(MilaField, label),
      matching: find.text('In review'),
    );
    expect(marked('Job title'), findsOneWidget);
    expect(marked('Company'), findsNothing);
    expect(marked('Education'), findsNothing);
    // Being retyped, it is not the one in review.
    final job = find.descendant(
      of: find.widgetWithText(MilaField, 'Job title'),
      matching: find.byType(TextField),
    );
    await tester.ensureVisible(job);
    await tester.enterText(job, 'Architect');
    await tester.pumpAndSettle();
    expect(marked('Job title'), findsNothing);
  });

  testWidgets('saving closes a screen opened from the editor', (tester) async {
    final app = _app(has: _done, state: 'active')
      ..onboarding.current = onboardingAt('active', '/intros');
    await app.pump(tester);
    await goTo(tester, app, Paths.edit);
    await tapOn(tester, find.text('More about you'));
    expect(app.router.state.uri.path, Paths.editBasics(5));
    await tapOn(tester, find.text('Save'));
    expect(app.router.state.uri.path, Paths.edit);
    expect(find.text('A bit more'), findsNothing);
  });

  for (final step in [1, 2, 3, 4, 5]) {
    fitsEverywhere(
      'step $step',
      () => _app(has: _done)
        ..onboarding.current = onboardingAt(
          'id_verified',
          '/onboarding/interview/1',
        ),
      path: Paths.basics(step),
    );
  }
}
