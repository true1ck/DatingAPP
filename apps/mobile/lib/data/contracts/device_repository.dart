/// Push tokens.
abstract interface class DeviceRepository {
  Future<void> register({
    required String token,
    required String platform,
    String? appVersion,
  });

  /// Call before signing out, while the session still works.
  Future<void> unregister(String token);
}
