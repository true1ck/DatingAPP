import 'package:mila/core/cache.dart';
import 'package:mila/core/rpc.dart';
import 'package:mila/data/contracts/onboarding_repository.dart';
import 'package:mila/domain/json.dart';

final class SupabaseOnboardingRepository implements OnboardingRepository {
  new(this._rpc, this._cache);

  final Rpc _rpc;
  final OfflineCache _cache;

  static OnboardingState _state(Object? data) => wire(
    OnboardingState.values,
    asJson(data)['state'],
    OnboardingState.unknown,
  );

  @override
  Future<Onboarding> onboarding() => _rpc.call(
    'get_onboarding',
    parse: (data) => Onboarding.fromJson(asJson(data)),
  );

  @override
  Future<int?> underAgeRefusal() => _rpc.call(
    'my_refusal',
    // Only a session that is ending asks: an old server just says nothing.
    optional: true,
    parse: (data) => data == null ? null : asIntOrNull(asJson(data)['min_age']),
  );

  @override
  Future<OnboardingState> restoreAccount() =>
      _rpc.call('restore_my_account', parse: _state, optional: true);

  @override
  Future<List<Area>> areas(String cityCode) => _rpc.run(
    'areas',
    () async => asList(
      await _rpc.client
          .from('areas')
          .select('id,city_code,name')
          .eq('city_code', cityCode)
          .order('name', ascending: true),
      Area.fromJson,
    ),
  );

  @override
  Future<List<InterviewQuestion>> questions() => _rpc.run(
    'interview_questions',
    () async => asList(
      await _rpc.client
          .from('interview_questions')
          .select('id,kind,question,options,feature,sort')
          .order('sort', ascending: true)
          .order('id', ascending: true),
      InterviewQuestion.fromJson,
    ),
  );

  @override
  Future<Map<String, InterviewAnswer>> answers() =>
      _rpc.run('interview_answers', () async {
        final rows = await _rpc.client
            .from('interview_answers')
            .select('question_id,choice_ids,scale_value,written')
            .eq('user_id', _rpc.userId);
        return {
          for (final answer in asList(rows, InterviewAnswer.fromJson))
            answer.questionId: answer,
        };
      });

  @override
  Future<void> saveAnswer(
    String questionId, {
    List<String>? choiceIds,
    int? scaleValue,
    String? written,
  }) => _rpc.command('save_interview_answer', {
    'question_id': questionId,
    'choice_ids': choiceIds,
    'scale_value': scaleValue,
    'written': written,
  });

  @override
  Future<List<Preference>> preferences() => _rpc.run('preferences', () async {
    final rows = await _rpc.client
        .from('preferences')
        .select('attribute,importance,value')
        .eq('user_id', _rpc.userId);
    return [for (final row in rows) ?Preference.tryParse(row)];
  });

  @override
  Future<PreferenceImpact> savePreferences(List<Preference> items) => _rpc.call(
    'save_preferences',
    params: {
      'items': [for (final item in items) item.toJson()],
    },
    parse: (data) => PreferenceImpact.fromJson(asJson(data)),
  );

  @override
  Future<OnboardingState> submitInterview() =>
      _rpc.call('submit_interview', parse: _state);

  @override
  Future<void> updateProfile(ProfileChanges changes) async {
    if (changes.isEmpty) return;
    await _rpc.run(
      'update_profile',
      () => _rpc.client
          .from('profiles')
          .update(changes.toJson())
          .eq('id', _rpc.userId),
    );
    await _cache.remove('me');
  }
}
