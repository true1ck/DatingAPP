import 'package:mila/core/rpc.dart';
import 'package:mila/data/contracts/join_repository.dart';
import 'package:mila/domain/json.dart';

final class SupabaseJoinRepository implements JoinRepository {
  new(this._rpc);

  final Rpc _rpc;

  @override
  Future<CodeInfo> checkCode(String code) => _rpc.call(
    'check_code',
    params: {'code': code},
    parse: (data) => CodeInfo.fromJson(asJson(data)),
  );

  @override
  Future<RedeemResult> redeemCode(String code, {bool moveCity = false}) =>
      _rpc.call(
        'redeem_code',
        params: {'code': code, 'move_city': moveCity},
        parse: (data) => RedeemResult.fromJson(asJson(data)),
      );

  @override
  Future<WaitlistJoin> joinWaitlist({
    required String cityCode,
    required Gender gender,
    String? source,
    String? code,
  }) => _rpc.call(
    'join_waitlist',
    params: {
      'city_code': cityCode,
      'gender': gender.wire,
      'source': ?source,
      'code': ?code,
    },
    parse: (data) => WaitlistJoin.fromJson(asJson(data)),
  );

  @override
  Future<WaitlistEntry?> waitlist() => _rpc.call(
    'get_waitlist',
    parse: (data) => data == null ? null : WaitlistEntry.fromJson(asJson(data)),
  );
}
