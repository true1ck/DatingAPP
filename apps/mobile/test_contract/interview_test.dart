/// The interview, against the real tables and functions.
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:mila/domain/interview.dart';
import 'package:mila/features/interview/data/supabase_onboarding_repository.dart';

import 'onboarding_support.dart';
import 'support/stack.dart';

void main() {
  group('the interview', skip: noStack, () {
    late Member member;
    setUp(() async => member = await verifiedMember());
    tearDown(() => member.remove());

    test('every seeded question takes the answer its screen sends', () async {
      final repository = SupabaseOnboardingRepository(
        member.rpc,
        scratchCache(),
      );
      final questions = await repository.questions();
      expect(questions, isNotEmpty);
      for (final question in questions) {
        switch (question.kind) {
          case QuestionKind.single:
            await repository.saveAnswer(
              question.id,
              choiceIds: [question.options.first.id],
            );
          case QuestionKind.multi:
            await repository.saveAnswer(
              question.id,
              choiceIds: [for (final o in question.options.take(2)) o.id],
            );
          case QuestionKind.scale:
            await repository.saveAnswer(question.id, scaleValue: 4);
          case QuestionKind.written:
            await expectLater(
              repository.saveAnswer(question.id, written: 'Too short.'),
              rule('too_short'),
            );
            await repository.saveAnswer(question.id, written: 'A day ' * 10);
          case QuestionKind.unknown:
            fail('a kind the app cannot ask: ${question.id}');
        }
      }
      final answers = await repository.answers();
      expect(answers.keys, containsAll([for (final q in questions) q.id]));
    });
  });
}
