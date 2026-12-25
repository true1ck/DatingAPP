import 'package:mila/core/rpc.dart';
import 'package:mila/data/contracts/standing_repository.dart';
import 'package:mila/domain/json.dart';

final class SupabaseStandingRepository implements StandingRepository {
  new(this._rpc);

  final Rpc _rpc;

  @override
  Future<Standing> standing() => _rpc.call(
    'get_standing',
    parse: (data) => Standing.fromJson(asJson(data)),
    optional: true,
  );

  @override
  Future<CancelWarning> cancelWarning(String dateId) => _rpc.call(
    'cancel_warning',
    params: {'date_id': dateId},
    parse: (data) => CancelWarning.fromJson(asJson(data)),
    optional: true,
  );
}
