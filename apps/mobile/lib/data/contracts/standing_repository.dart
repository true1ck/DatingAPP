import 'package:mila/domain/standing.dart';

export 'package:mila/domain/standing.dart';

abstract interface class StandingRepository {
  Future<Standing> standing();

  /// What cancelling this date would cost, to say before it is confirmed.
  Future<CancelWarning> cancelWarning(String dateId);
}
