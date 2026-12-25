/// `get_public_config`, cached, and what it blocks the app with.
library;

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:mila/core/cache.dart';
import 'package:mila/core/errors.dart';
import 'package:mila/core/rpc.dart';
import 'package:mila/data/providers.dart';
import 'package:mila/domain/json.dart';

export 'package:mila/domain/config.dart';

/// This build's version, such as `1.2.0`. Set in `bootstrap`.
final appVersionProvider = Provider<String>((ref) => '0.0.0');

const _key = 'config';
const _citiesKey = 'cities';
const _maintenanceRecheck = Duration(seconds: 60);

/// The last known settings at once, then the server's answer.
final configProvider = AsyncNotifierProvider<ConfigNotifier, PublicConfig>(
  ConfigNotifier.new,
);

class ConfigNotifier extends AsyncNotifier<PublicConfig> {
  Timer? _recheck;

  @override
  Future<PublicConfig> build() async {
    ref.onDispose(() => _recheck?.cancel());
    final saved = await ref.read(offlineCacheProvider).getShared(_key);
    if (saved == null) return await _fetch();
    final config = PublicConfig.fromJson(asConfigJson(saved));
    scheduleMicrotask(refresh);
    _watchMaintenance(config);
    return config;
  }

  /// Keeps the last answer if the server can't be reached.
  Future<void> refresh() async {
    try {
      final config = await _fetch();
      if (ref.mounted) state = AsyncData(config);
    } on AppError catch (error, stack) {
      if (!ref.mounted) return;
      if (state.hasValue) {
        _watchMaintenance(state.requireValue);
      } else {
        state = AsyncError(error, stack);
      }
    }
  }

  Future<PublicConfig> _fetch() async {
    final config = await ref.read(configRepositoryProvider).publicConfig();
    await ref.read(offlineCacheProvider).putShared(_key, config.raw);
    _watchMaintenance(config);
    return config;
  }

  void _watchMaintenance(PublicConfig config) {
    _recheck?.cancel();
    if (config.maintenance) _recheck = Timer(_maintenanceRecheck, refresh);
  }
}

Json asConfigJson(Object? value) => (value! as Map).cast<String, Object?>();

/// Cities from the server, remembered for the next offline start.
final citiesProvider = FutureProvider<List<City>>((ref) async {
  final cache = ref.watch(offlineCacheProvider);
  try {
    final cities = await ref.watch(configRepositoryProvider).cities();
    await cache.putShared(_citiesKey, [
      for (final city in cities)
        {
          'code': city.code,
          'name': city.name,
          'timezone': city.timezone,
          'is_open': city.isOpen,
          'weekly_matching_open': city.weeklyMatchingOpen,
        },
    ]);
    return cities;
  } on NetworkError {
    final saved = await cache.getShared(_citiesKey);
    if (saved == null) rethrow;
    return [
      for (final city in saved as List<Object?>)
        City.fromJson(asConfigJson(city)),
    ];
  }
});

/// The server does not have a function this build calls.
final serverOutdatedProvider = NotifierProvider<ServerOutdatedNotifier, bool>(
  ServerOutdatedNotifier.new,
);

class ServerOutdatedNotifier extends Notifier<bool> {
  @override
  bool build() {
    final subscription = ref.watch(errorBusProvider).errors.listen((error) {
      if (error.code == 'server_outdated') state = true;
    });
    ref.onDispose(subscription.cancel);
    return false;
  }
}

/// Whether anything stands between the member and the app.
enum AppGate { open, loading, maintenance, update, offline }

/// Overridden by nothing but tests; browsers are never out of date.
final platformMinVersionProvider = Provider<String? Function(PublicConfig)>(
  (ref) =>
      (config) => switch (defaultTargetPlatform) {
        _ when kIsWeb => null,
        TargetPlatform.iOS => config.minAppVersionIos,
        _ => config.minAppVersionAndroid,
      },
);

final appGateProvider = Provider<AppGate>((ref) {
  if (ref.watch(serverOutdatedProvider)) return AppGate.maintenance;
  final config = ref.watch(configProvider);
  if (config.hasValue) {
    final value = config.requireValue;
    if (value.maintenance) return AppGate.maintenance;
    final minimum = ref.watch(platformMinVersionProvider)(value);
    return isOlder(ref.watch(appVersionProvider), minimum)
        ? AppGate.update
        : AppGate.open;
  }
  return config.hasError ? AppGate.offline : AppGate.loading;
});

/// Whether [version] is below [minimum], comparing dotted numbers.
bool isOlder(String version, String? minimum) {
  if (minimum == null) return false;
  List<int> parts(String value) => [
    for (final part in value.split('+').first.split('.'))
      int.tryParse(part) ?? 0,
  ];
  final have = parts(version);
  final need = parts(minimum);
  for (var i = 0; i < need.length; i++) {
    final part = i < have.length ? have[i] : 0;
    if (part != need[i]) return part < need[i];
  }
  return false;
}

/// Payments switched on since the settings were last read would leave a date
/// waiting to be paid for with no way to pay.
DateCard catchUpOnPayments(Ref ref, DateCard card) {
  final enabled = ref.read(configProvider).value?.datePassEnabled;
  if (card.step == DateStep.pay && !(enabled ?? true)) {
    unawaited(ref.read(configProvider.notifier).refresh());
  }
  return card;
}
