/// Introductions against the real functions: two members, a reviewer's pair, a
/// weekly drop, yes, mutual and pass.
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:mila/core/errors.dart';
import 'package:mila/domain/intro.dart';
import 'package:mila/features/intros/data/supabase_intros_repository.dart';
import 'package:supabase/supabase.dart';

import 'intros_support.dart';
import 'support/stack.dart';

Matcher _rule(String code) =>
    throwsA(isA<RuleError>().having((e) => e.code, 'code', code));

void main() {
  group('introductions', skip: noStack, () {
    late SupabaseClient service;
    late Reviewer reviewer;
    final members = <Member>[];

    Future<Member> member(String name, String gender) async {
      final made = await Member.create();
      members.add(made);
      await prepare(service, made.id, name: name, gender: gender);
      return made;
    }

    SupabaseIntrosRepository repository(Member of) =>
        SupabaseIntrosRepository(of.rpc, scratchCache());

    Future<String> pair(Member a, Member b) async {
      final made = await reviewer.rpc.call(
        'admin_create_intro',
        params: {
          'a_id': a.id,
          'b_id': b.id,
          'note_for_a': 'You both walk before work.',
          'note_for_b': 'You both cook on Sundays.',
        },
        parse: (data) => data! as Map,
      );
      return made['intro_id'] as String;
    }

    setUpAll(() async {
      service = serviceClient();
      reviewer = await Reviewer.create(service);
    });
    tearDownAll(() async {
      for (final made in members) {
        await made.remove();
      }
      await reviewer.remove(service);
      await service.dispose();
    });

    test('a yes waits, the second yes is mutual', () async {
      final asha = await member('Asha', 'woman');
      final ravi = await member('Ravi', 'man');
      final introId = await pair(asha, ravi);

      var week = await repository(asha).week();
      expect(week.matchingOpen, isTrue);
      final mine = week.intros.single;
      expect(mine.introId, introId);
      expect(mine.status, IntroStatus.open);
      expect(mine.source, IntroSource.manual);
      expect(mine.other.id, ravi.id);
      expect(mine.other.firstName, 'Ravi');
      expect(mine.note, 'You both walk before work.');
      expect(mine.theirYesHint, isNull);
      // A hand-picked pair is never part of the reveal.
      expect(week.reveal, isNull);

      final profile = await repository(asha).profile(ravi.id);
      expect(profile.person.firstName, 'Ravi');
      expect(profile.basics.languages, ['English', 'Kannada']);

      await expectLater(
        repository(ravi).sayYes(introId, const YesTarget.profile(), 'a' * 200),
        _rule('note_too_long'),
      );
      await expectLater(
        repository(ravi)
            .sayYes(introId, const YesTarget.profile(), 'Call 98450 12345'),
        _rule('contains_contact_details'),
      );
      final first = await repository(ravi)
          .sayYes(introId, const YesTarget.profile(), 'Coffee soon?');
      expect(first.status, IntroStatus.waiting);
      expect(first.dateId, isNull);

      week = await repository(asha).week();
      final hint = week.intros.single.theirYesHint!;
      expect(hint.targetType, YesTargetType.profile);
      expect(hint.note, 'Coffee soon?');

      final second = await repository(asha)
          .sayYes(introId, const YesTarget.profile(), null);
      expect(second.status, IntroStatus.mutual);
      expect(second.dateId, isNotNull);

      week = await repository(ravi).week();
      expect(week.intros.single.status, IntroStatus.mutual);
      expect(week.intros.single.dateId, second.dateId);
      await expectLater(
        repository(ravi).pass(introId, PassReason.timing),
        _rule('already_answered'),
      );
    });

    test('a pass closes it for both, and never says who', () async {
      final meera = await member('Meera', 'woman');
      final kabir = await member('Kabir', 'man');
      final introId = await pair(meera, kabir);

      final answer = await repository(meera).pass(introId, PassReason.distance);
      expect(answer.status, IntroStatus.closed);

      final hers = (await repository(meera).week()).intros.single;
      expect(hers.myResponse?.passReason, PassReason.distance);
      final his = (await repository(kabir).week()).intros.single;
      expect(his.status, IntroStatus.closed);
      expect(his.myResponse, isNull);
      expect(his.theirYesHint, isNull);
    });

    test('a weekly drop is revealed once', () async {
      final nila = await member('Nila', 'woman');
      final arun = await member('Arun', 'man');
      final [a, b] = [nila.id, arun.id]..sort();
      final now = DateTime.now().toUtc();
      final india = now.add(const Duration(hours: 5, minutes: 30));
      final run = await service
          .from('match_runs')
          .insert({
            'city_code': 'blr',
            'kind': 'weekly',
            'week_start': india.toIso8601String().substring(0, 10),
            'status': 'approved',
            // Test numbers only see test drops.
            'params': {'test': 'true'},
          })
          .select('id')
          .single();
      final runId = run['id'] as String;
      addTearDown(() async {
        await service.from('introductions').delete().eq('run_id', runId);
        await service.from('match_runs').delete().eq('id', runId);
      });
      await service.from('match_run_pool').insert([
        {'run_id': runId, 'user_id': a},
        {'run_id': runId, 'user_id': b},
      ]);
      await service.from('introductions').insert({
        'run_id': runId,
        'city_code': 'blr',
        'a_id': a,
        'b_id': b,
        'status': 'approved',
        'note_for_a': 'You both read at night.',
        'note_for_b': 'You both read at night.',
      });
      await service.rpc<dynamic>('send_drop', params: {'p_run_id': runId});

      var week = await repository(nila).week();
      expect(week.lastDrop?.outcome, DropOutcome.introduced);
      expect(week.reveal?.runId, runId);
      expect(week.reveal?.introIds, [week.intros.single.introId]);

      await repository(nila).markDropSeen(runId);
      week = await repository(nila).week();
      expect(week.reveal, isNull);
      expect(week.intros.single.status, IntroStatus.open);
    });

    test('a stranger cannot be looked at', () async {
      final sana = await member('Sana', 'woman');
      final dev = await member('Dev', 'man');
      await expectLater(repository(sana).profile(dev.id), _rule('not_visible'));
    });

    test('hears of a change to an introduction', () async {
      final tara = await member('Tara', 'woman');
      final omar = await member('Omar', 'man');
      final signals = <void>[];
      final listening = repository(tara).changes().listen(signals.add);
      // Connected, which by itself makes the app read the week.
      await _until(() => signals.isNotEmpty);
      // The server starts sending changes a moment after it says so.
      await Future<void>.delayed(const Duration(seconds: 3));
      final before = signals.length;
      await pair(tara, omar);
      await _until(() => signals.length > before);
      await listening.cancel();
    });
  });
}

Future<void> _until(bool Function() done) async {
  for (var i = 0; i < 100 && !done(); i++) {
    await Future<void>.delayed(const Duration(milliseconds: 200));
  }
  expect(done(), isTrue);
}
