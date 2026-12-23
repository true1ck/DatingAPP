import 'package:mila/core/rpc.dart';
import 'package:mila/features/basics/data/intro_rules.dart';

final class SupabaseIntroRules implements IntroRules {
  new(this._rpc);

  final Rpc _rpc;

  @override
  Future<bool> sameGenderOpen(String? cityCode) =>
      _rpc.run('feature_flags', () async {
        final rows = await _rpc.client
            .from('feature_flags')
            .select('city_code,enabled')
            .eq('key', 'same_gender_intros');
        Object? general;
        for (final row in rows) {
          if (cityCode != null && row['city_code'] == cityCode) {
            return row['enabled'] == true;
          }
          if (row['city_code'] == null) general = row['enabled'];
        }
        return general == true;
      });
}
