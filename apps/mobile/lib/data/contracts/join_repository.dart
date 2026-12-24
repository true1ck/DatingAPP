import 'package:mila/domain/enums.dart';
import 'package:mila/domain/join.dart';

export 'package:mila/domain/enums.dart' show Gender;
export 'package:mila/domain/join.dart';

abstract interface class JoinRepository {
  /// Checks a code without using it; works signed out.
  Future<CodeInfo> checkCode(String code);

  /// A member on another city's list, which is not open, is refused with
  /// `other_city` unless [moveCity] says they live in the code's city.
  Future<RedeemResult> redeemCode(String code, {bool moveCity = false});

  /// `already_listed` is not a failure to show: read [waitlist] instead.
  Future<WaitlistJoin> joinWaitlist({
    required String cityCode,
    required Gender gender,
  });

  Future<WaitlistEntry?> waitlist();
}
