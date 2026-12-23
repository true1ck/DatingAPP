import 'package:mila/core/rpc.dart';
import 'package:mila/data/contracts/device_repository.dart';

final class SupabaseDeviceRepository implements DeviceRepository {
  new(this._rpc);

  final Rpc _rpc;

  @override
  Future<void> register({
    required String token,
    required String platform,
    String? appVersion,
  }) => _rpc.command('register_device', {
    'fcm_token': token,
    'platform': platform,
    'app_version': appVersion,
  });

  @override
  Future<void> unregister(String token) =>
      _rpc.command('unregister_device', {'fcm_token': token});
}
