import 'package:mila/domain/enums.dart';
import 'package:mila/domain/join.dart';

export 'package:mila/domain/enums.dart' show Gender;
export 'package:mila/domain/join.dart';

abstract interface class JoinRepository {
  /// Checks a code without using it; works signed out.
  Future<CodeInfo> checkCode(String code);

  Future<RedeemResult> redeemCode(String code);

  /// `already_listed` is not a failure to show: read [waitlist] instead.
  Future<WaitlistJoin> joinWaitlist({
    required String cityCode,
    required Gender gender,
  });

  Future<WaitlistEntry?> waitlist();
}
