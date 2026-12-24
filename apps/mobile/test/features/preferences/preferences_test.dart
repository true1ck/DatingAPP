import 'dart:ui';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mila/app/links.dart';
import 'package:mila/core/errors.dart';
import 'package:mila/domain/interview.dart';
import 'package:mila/domain/onboarding.dart';
import 'package:mila/domain/profile.dart';
import 'package:mila/features/preferences/application/preferences.dart';
import 'package:mila/ui/mila_ui.dart';

import '../../support/app.dart';
import '../../support/devices.dart';
import '../../support/json.dart';
import '../onboarding_support.dart';

const String _path = Paths.preferences;

TestApp _app({List<Preference> saved = const []}) {
  final app = appAt('id_verified', _path)
    ..config.config = configWith()
    ..profile.profile = OwnProfile.fromJson(profileJson(state: 'id_verified'))
    ..onboarding.preferenceList = saved
    ..onboarding.questionList = [
      InterviewQuestion.fromJson(const {
        'id': 'q1',
        'kind': 'scale',
        'question': 'One',
        'options': <Object>[],
      }),
      InterviewQuestion.fromJson(const {
        'id': 'q2',
        'kind': 'written',
        'question': 'Two',
        'options': <Object>[],
      }),
    ];
  return app;
}

Finder _row(PreferenceAttribute attribute) => find.byKey(ValueKey(attribute));

/// Taps Must, Nice or Doesn't matter in the row for [attribute].
Future<void> _weigh(
  WidgetTester tester,
  PreferenceAttribute attribute,
  String label,
) => tapOn(
  tester,
  find.descendant(of: _row(attribute), matching: find.text(label)),
);

/// Lets the pause before saving run out.
Future<void> _settle(WidgetTester tester) async {
  await tester.pump(saveAfter);
  await tester.pumpAndSettle();
}

Map<String, Object?> _sent(TestApp app, PreferenceAttribute attribute) => app
    .onboarding
    .saved
    .lastWhere((preference) => preference.attribute == attribute)
    .toJson();

PreferenceImpact _impact(Map<String, Object?> json) =>
    PreferenceImpact.fromJson(json);

void main() {
  test('the first age range is five years either side', () {
    final today = DateTime(2026, 12, 23);
    expect(defaultAges('1996-04-02', today).toJson(), {'min': 25, 'max': 35});
    // Not yet 30 this year.
    expect(defaultAges('1996-12-31', today).toJson(), {'min': 24, 'max': 34});
    expect(defaultAges('2004-01-01', today).toJson(), {'min': 21, 'max': 27});
    expect(defaultAges(null, today).toJson(), {'min': 21, 'max': 35});
  });

  testWidgets('starts with the age range and the size of the city', (
    tester,
  ) async {
    final app = _app();
    await app.pump(tester);
    expect(find.text('25 to 35'), findsOneWidget);
    expect(
      find.text('40 people in Pune could be introduced to you.'),
      findsOneWidget,
    );
  });

  testWidgets('a small city is not counted', (tester) async {
    final app = _app()..onboarding.impact = _impact(const {'pool_size': 12});
    await app.pump(tester);
    expect(find.text('Too few people in Pune yet to count.'), findsOneWidget);
  });

  testWidgets('continuing saves what is on screen and moves on', (
    tester,
  ) async {
    final app = _app();
    await app.pump(tester);
    app.onboarding.current = onboardingAt(
      'interview_done',
      '/onboarding/profile',
    );
    await tapOn(tester, find.text('Continue'));
    expect(_sent(app, PreferenceAttribute.age), {
      'attribute': 'age',
      'importance': 'nice',
      'value': {'min': 25, 'max': 35},
    });
    expect(app.onboarding.calls, contains('submitInterview'));
    expect(app.location, '/onboarding/profile');
  });

  testWidgets('a must asks what first, then says what it costs', (
    tester,
  ) async {
    final app = _app();
    await app.pump(tester);
    app.onboarding.impact = _impact(const {
      'pool_size': 40,
      'matching': 4,
      'excluded_share': {'smoking': 0.9},
    });
    await _weigh(tester, PreferenceAttribute.smoking, 'Must');
    await tapOn(tester, find.text('Never'));
    await tapOn(tester, find.text('Done'));
    await _settle(tester);
    expect(_sent(app, PreferenceAttribute.smoking), {
      'attribute': 'smoking',
      'importance': 'must',
      'value': {
        'any_of': ['never'],
      },
    });
    expect(
      find.text('Rules out 90% of them, so very few are left.'),
      findsOneWidget,
    );
    expect(find.text('4 of them meet all your musts.'), findsOneWidget);
  });

  testWidgets('doesn’t matter keeps the value and drops the weight', (
    tester,
  ) async {
    final app = _app(
      saved: [
        const Preference(
          attribute: PreferenceAttribute.diet,
          importance: Importance.must,
          value: AnyOfValue(['veg', 'vegan']),
        ),
      ],
    );
    await app.pump(tester);
    expect(find.text('Vegetarian, Vegan'), findsOneWidget);
    await _weigh(tester, PreferenceAttribute.diet, "Doesn't matter");
    await _settle(tester);
    expect(_sent(app, PreferenceAttribute.diet), {
      'attribute': 'diet',
      'importance': 'none',
      'value': {
        'any_of': ['veg', 'vegan'],
      },
    });
    expect(find.text('Vegetarian, Vegan'), findsNothing);
  });

  testWidgets('each kind of value has its editor', (tester) async {
    final app = _app();
    await app.pump(tester);

    await tapOn(tester, find.text('Travel time'));
    await tester.drag(find.byType(Slider), const Offset(400, 0));
    await tester.pumpAndSettle();
    await tapOn(tester, find.text('Done'));

    await tapOn(tester, find.text('Children'));
    await tapOn(tester, find.text('No children'));
    await tapOn(tester, find.text('Open to it'));
    await tapOn(tester, find.text('Done'));

    await tapOn(tester, find.text('Languages'));
    await tester.enterText(find.byType(TextField), 'mara');
    await tester.pumpAndSettle();
    await tapOn(tester, find.text('Marathi'));
    await tapOn(tester, find.text('Done'));

    await tapOn(tester, find.text('Height'));
    await tapOn(tester, find.text('Done'));
    await _settle(tester);

    expect(_sent(app, PreferenceAttribute.travelMinutes)['value'], {
      'max': 180,
    });
    expect(_sent(app, PreferenceAttribute.children)['value'], {
      'has_children': false,
      'any_of': ['open'],
    });
    expect(_sent(app, PreferenceAttribute.languages)['value'], {
      'any_of': ['Marathi'],
    });
    expect(_sent(app, PreferenceAttribute.height)['value'], {
      'min': 150,
      'max': 190,
    });
    expect(find.text('Up to 180 min'), findsOneWidget);
    expect(find.text('150 to 190 cm'), findsOneWidget);
  });

  testWidgets('each weighing is a group named for what it weighs', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    final app = _app();
    await app.pump(tester);
    for (final name in ['Age', 'Travel time']) {
      expect(
        find.semantics.byPredicate((node) {
          final data = node.getSemanticsData();
          return data.role == SemanticsRole.radioGroup && data.label == name;
        }),
        findsOne,
      );
    }
    semantics.dispose();
  });

  testWidgets('the ends of a span are named and move by one', (tester) async {
    final app = _app();
    await app.pump(tester);
    await tapOn(tester, find.text('Age'));
    final before = tester.widget<RangeSlider>(find.byType(RangeSlider)).values;

    await tapOn(tester, find.byTooltip('Youngest, one more'));
    await tapOn(tester, find.byTooltip('Oldest, one less'));
    final after = tester.widget<RangeSlider>(find.byType(RangeSlider)).values;
    expect(after, RangeValues(before.start + 1, before.end - 1));

    await tapOn(tester, find.text('Done'));
    await _settle(tester);
    expect(_sent(app, PreferenceAttribute.age)['value'], {
      'min': after.start.round(),
      'max': after.end.round(),
    });
  });

  testWidgets('a save that fails is kept and sent with the next', (
    tester,
  ) async {
    final app = _app();
    await app.pump(tester);
    app.onboarding.failWith = const NetworkError();
    await _weigh(tester, PreferenceAttribute.age, 'Must');
    await _settle(tester);
    expect(find.textContaining('connection'), findsOneWidget);
    expect(app.onboarding.saved, isEmpty);

    app.onboarding.failWith = null;
    await tapOn(tester, find.text('Continue'));
    expect(_sent(app, PreferenceAttribute.age)['importance'], 'must');
  });

  testWidgets('something missing earlier leads there', (tester) async {
    final app = _app();
    await app.pump(tester);
    app.onboarding
      ..current = onboardingAt('id_verified', Paths.written(1))
      ..submitError = const RuleError('incomplete', fields: ['question:q2']);
    await tapOn(tester, find.text('Continue'));
    expect(app.location, Paths.written(1));
  });

  testWidgets('leaving straight after a change still saves it', (tester) async {
    final app = _app();
    await app.pump(tester);
    await _weigh(tester, PreferenceAttribute.age, 'Must');
    await tester.tap(find.byTooltip('Back'));
    await tester.pumpAndSettle();
    expect(app.location, Paths.written(1));
    expect(_sent(app, PreferenceAttribute.age)['importance'], 'must');
  });

  testWidgets('a failed load can be retried', (tester) async {
    final app = _app()..profile.failWith = const ServerError();
    app.onboarding.current = Onboarding.fromJson(
      onboardingJson('interview_done', _path),
    );
    await app.pump(tester);
    expect(find.byType(ErrorBlock), findsOneWidget);
    app.profile.failWith = null;
    await tapOn(tester, find.text('Try again'));
    expect(find.text('25 to 35'), findsOneWidget);
  });

  testWidgets('a member changes them under You', (tester) async {
    final app = _app()..onboarding.current = onboardingAt('active', '/intros');
    await app.pump(tester);
    await goTo(tester, app, Paths.myPreferences);
    expect(find.text('Continue'), findsNothing);
    await _weigh(tester, PreferenceAttribute.age, 'Must');
    await _settle(tester);
    expect(_sent(app, PreferenceAttribute.age)['importance'], 'must');
    expect(app.onboarding.calls, isNot(contains('submitInterview')));
  });

  group('the editors fit', () {
    for (final title in [
      'Age',
      'Looking for',
      'Travel time',
      'Children',
      'Languages',
    ]) {
      testWidgets('$title, small and at twice the text size', (tester) async {
        tester.platformDispatcher.textScaleFactorTestValue = 2;
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
        final app = _app();
        await app.pump(tester, on: Devices.small);
        await tapOn(tester, find.text(title));
        expect(tester.takeException(), isNull);
      });
    }
  });

  fitsEverywhere(
    'preferences',
    () =>
        _app(
            saved: [
              const Preference(
                attribute: PreferenceAttribute.languages,
                importance: Importance.must,
                value: AnyOfValue(['English', 'Marathi', 'Hindi', 'Konkani']),
              ),
            ],
          )
          ..onboarding.impact = _impact(const {
            'pool_size': 400,
            'matching': 40,
            'excluded_share': {'languages': 0.91},
          }),
  );
}
