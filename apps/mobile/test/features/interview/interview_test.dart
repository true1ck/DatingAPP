import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mila/app/links.dart';
import 'package:mila/core/errors.dart';
import 'package:mila/domain/interview.dart';
import 'package:mila/domain/profile.dart';
import 'package:mila/ui/mila_ui.dart';

import '../../support/app.dart';
import '../../support/json.dart';
import '../onboarding_support.dart';

InterviewQuestion _question(
  String id,
  String kind,
  String text, [
  List<String> options = const [],
]) => InterviewQuestion.fromJson({
  'id': id,
  'kind': kind,
  'question': text,
  'options': [
    for (final (index, label) in options.indexed)
      {'id': '$id-$index', 'label': label},
  ],
});

final List<InterviewQuestion> _questions = [
  _question('q1', 'single', 'A free Saturday?', ['Out early', 'Sleeping in']),
  _question('q2', 'multi', 'What do you do at weekends?', ['Trek', 'Cook']),
  _question('q3', 'scale', 'I like a full calendar.'),
  _question('q4', 'written', 'Tell us about a good day.'),
  _question('q5', 'written', 'What should someone know about you?'),
];

/// Where the server says to be, given what has been answered.
String _next(Set<String> answered) {
  for (var step = 1; step <= 3; step++) {
    if (!answered.contains('q$step')) return Paths.interview(step);
  }
  for (var n = 1; n <= 2; n++) {
    if (!answered.contains('q${n + 3}')) return Paths.written(n);
  }
  return Paths.preferences;
}

TestApp _app({Map<String, Map<String, Object?>> answered = const {}}) {
  final done = {...answered.keys};
  final app = appAt('id_verified', _next(done))
    ..config.config = configWith()
    ..onboarding.questionList = _questions
    ..onboarding.answerMap = {
      for (final MapEntry(:key, :value) in answered.entries)
        key: InterviewAnswer.fromJson({'question_id': key, ...value}),
    }
    ..profile.profile = OwnProfile.fromJson(profileJson(state: 'id_verified'));
  app.onboarding.onAnswer = (id) {
    done.add(id);
    app.onboarding.current = onboardingAt('id_verified', _next(done));
  };
  return app;
}

const _first = {
  'q1': {
    'choice_ids': ['q1-0'],
  },
};
const Map<String, Map<String, Object>> _quick = {
  ..._first,
  'q2': {
    'choice_ids': ['q2-0', 'q2-1'],
  },
  'q3': {'scale_value': 4},
};
const _long =
    'Up early, a long walk, then cooking something slow for friends who stay '
    'late.';

List<String> _saves(TestApp app) => [
  for (final call in app.onboarding.calls)
    if (call.startsWith('saveAnswer')) call,
];

Future<void> _type(WidgetTester tester, String text) async {
  await tester.enterText(find.byType(TextField), text);
  await tester.pumpAndSettle();
}

/// Lets the pause before moving on run out.
Future<void> _advance(WidgetTester tester) async {
  await tester.pump(const Duration(milliseconds: 300));
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('walks from the first tap to the preferences', (tester) async {
    final app = _app();
    await app.pump(tester);
    expect(app.location, Paths.interview(1));
    expect(find.text('1 of 5'), findsOneWidget);

    // One choice saves itself and moves on.
    await tapOn(tester, find.text('Out early'));
    await _advance(tester);
    expect(app.location, Paths.interview(2));

    // Several need the button.
    await tapOn(tester, find.text('Trek'));
    await tapOn(tester, find.text('Cook'));
    expect(app.location, Paths.interview(2));
    await tapOn(tester, find.text('Next'));
    await _advance(tester);
    expect(app.location, Paths.interview(3));

    await tapOn(tester, find.text('Agree'));
    await _advance(tester);
    expect(app.location, Paths.written(1));

    await _type(tester, _long);
    await tapOn(tester, find.text('Next'));
    expect(app.location, Paths.written(2));
    await _type(tester, _long);
    await tapOn(tester, find.text('Next'));
    expect(app.location, Paths.preferences);

    expect(_saves(app), [
      'saveAnswer q1 [q1-0]',
      'saveAnswer q2 [q2-0, q2-1]',
      'saveAnswer q3 4',
      'saveAnswer q4 $_long',
      'saveAnswer q5 $_long',
    ]);
  });

  testWidgets('opening again resumes at the first gap', (tester) async {
    final app = _app(answered: _first);
    await app.pump(tester);
    expect(app.location, Paths.interview(2));
  });

  testWidgets('going back shows what was chosen, and it can change', (
    tester,
  ) async {
    final app = _app(answered: _first);
    await app.pump(tester);
    await tester.tap(find.byTooltip('Back'));
    await tester.pumpAndSettle();
    expect(app.location, Paths.interview(1));
    expect(tester.widget<BigChoice>(find.byType(BigChoice)).selected, 0);
    await tapOn(tester, find.text('Sleeping in'));
    await _advance(tester);
    expect(_saves(app), ['saveAnswer q1 [q1-1]']);
    expect(app.location, Paths.interview(2));
  });

  testWidgets('back from the first question is the last basics step', (
    tester,
  ) async {
    final app = _app();
    await app.pump(tester);
    await tester.tap(find.byTooltip('Back'));
    await tester.pumpAndSettle();
    expect(app.location, Paths.basics(5));
  });

  testWidgets('a short written answer is asked to be longer', (tester) async {
    final app = _app(answered: _quick);
    await app.pump(tester);
    expect(app.location, Paths.written(1));
    await _type(tester, 'Too short');
    await tapOn(tester, find.text('Next'));
    expect(find.text('Write at least 40 characters.'), findsOneWidget);
    expect(_saves(app), isEmpty);
  });

  testWidgets('a half-written answer survives closing the app', (tester) async {
    final app = _app(answered: _quick);
    await app.pump(tester);
    await tester.enterText(find.byType(TextField), 'A half finished thought');
    await tester.pump(const Duration(seconds: 1));

    await goTo(tester, app, Paths.interview(3));
    expect(find.byType(TextField), findsNothing);
    await goTo(tester, app, Paths.written(1));
    expect(
      tester.widget<TextField>(find.byType(TextField)).controller!.text,
      'A half finished thought',
    );

    await _type(tester, _long);
    await tapOn(tester, find.text('Next'));
    expect(await app.cache.get('draft.written.q4'), isNull);
  });

  testWidgets('a failed save keeps the answer and says why', (tester) async {
    final app = _app(answered: _first);
    await app.pump(tester);
    await tapOn(tester, find.text('Trek'));
    app.onboarding.failWith = const NetworkError();
    await tapOn(tester, find.text('Next'));
    expect(find.textContaining('connection'), findsOneWidget);
    expect(app.location, Paths.interview(2));
    app.onboarding.failWith = null;
    await tapOn(tester, find.text('Next'));
    await _advance(tester);
    expect(app.location, Paths.interview(3));
  });

  testWidgets('a kind this build does not know asks for an update', (
    tester,
  ) async {
    final app = _app()
      ..onboarding.questionList = [
        _question('q1', 'ranking', 'Put these in order.'),
      ];
    await app.pump(tester);
    expect(find.text('Update the app to answer this one.'), findsOneWidget);
  });

  testWidgets('a failed load can be retried', (tester) async {
    final app = _app()..onboarding.current = onboardingAt('active', '/intros');
    await app.pump(tester);
    app.onboarding.failWith = const ServerError();
    await goTo(tester, app, '/you/answers');
    expect(find.byType(ErrorBlock), findsOneWidget);
    expect(find.byTooltip('Back'), findsOneWidget);
    app.onboarding.failWith = null;
    await tapOn(tester, find.text('Try again'));
    expect(find.text('A free Saturday?'), findsOneWidget);
  });

  testWidgets('no questions to ask is said, not left blank', (tester) async {
    final app = _app()..onboarding.questionList = [];
    await app.pump(tester);
    expect(find.text('No questions right now'), findsOneWidget);
    app.onboarding.questionList = _questions;
    await tapOn(tester, find.text('Try again'));
    expect(find.text('A free Saturday?'), findsOneWidget);
  });

  group('your answers', () {
    Future<TestApp> open(WidgetTester tester) async {
      final app = _app(answered: _quick)
        ..onboarding.current = onboardingAt('active', '/intros')
        // A member stays a member whatever they answer.
        ..onboarding.onAnswer = null;
      await app.pump(tester);
      await goTo(tester, app, '/you/answers');
      return app;
    }

    testWidgets('lists every question with what was said', (tester) async {
      await open(tester);
      expect(find.text('Out early'), findsOneWidget);
      expect(find.text('Trek, Cook'), findsOneWidget);
      expect(find.text('Agree'), findsOneWidget);
      expect(find.text('Not answered yet'), findsNWidgets(2));
    });

    testWidgets('an answer can be changed', (tester) async {
      final app = await open(tester);
      await tapOn(tester, find.text('A free Saturday?'));
      await tapOn(tester, find.text('Sleeping in'));
      await tapOn(tester, find.text('Save'));
      expect(_saves(app), ['saveAnswer q1 [q1-1]']);
      expect(find.text('Sleeping in'), findsOneWidget);
    });

    testWidgets('a written answer can be added', (tester) async {
      final app = await open(tester);
      await tapOn(tester, find.text('Tell us about a good day.'));
      expect(
        tester
            .widget<MilaButton>(find.widgetWithText(MilaButton, 'Save'))
            .onPressed,
        isNull,
      );
      await _type(tester, _long);
      await tapOn(tester, find.text('Save'));
      expect(_saves(app), ['saveAnswer q4 $_long']);
    });
  });

  fitsEverywhere(
    'your answers',
    () =>
        _app(answered: _quick)
          ..onboarding.current = onboardingAt('active', '/intros'),
    path: '/you/answers',
  );
  fitsEverywhere('a single choice', _app);
  fitsEverywhere('several choices', () => _app(answered: _first));
  fitsEverywhere('a written answer', () => _app(answered: _quick));
}
