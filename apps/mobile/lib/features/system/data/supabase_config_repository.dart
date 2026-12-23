import 'package:mila/core/rpc.dart';
import 'package:mila/data/contracts/config_repository.dart';
import 'package:mila/domain/json.dart';

final class SupabaseConfigRepository implements ConfigRepository {
  new(this._rpc);

  final Rpc _rpc;

  @override
  Future<PublicConfig> publicConfig() => _rpc.call(
    'get_public_config',
    parse: (data) => PublicConfig.fromJson(asJson(data)),
  );

  @override
  Future<List<City>> cities() => _rpc.run(
    'cities',
    () async => asList(
      await _rpc.client
          .from('cities')
          .select('code,name,timezone,is_open,weekly_matching_open')
          .order('name', ascending: true),
      City.fromJson,
    ),
  );
}
