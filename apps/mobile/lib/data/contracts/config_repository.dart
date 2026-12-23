import 'package:mila/domain/config.dart';

export 'package:mila/domain/config.dart';

/// Readable before sign-in. Every method throws only `AppError`.
abstract interface class ConfigRepository {
  /// `get_public_config`.
  Future<PublicConfig> publicConfig();

  Future<List<City>> cities();
}
