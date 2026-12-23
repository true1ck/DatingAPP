import 'dart:async';

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// Whether the device reports any network at all. Overridden in tests.
final networkChangesProvider = Provider<Stream<bool>>(
  (ref) => Connectivity().onConnectivityChanged.map(
    (results) => !results.contains(ConnectivityResult.none),
  ),
);

/// True while the server looks reachable: the device's own view, corrected by
/// how the last request went. Drives the offline banner.
final connectivityProvider = NotifierProvider<ConnectivityNotifier, bool>(
  ConnectivityNotifier.new,
);

class ConnectivityNotifier extends Notifier<bool> {
  @override
  bool build() {
    final subscription = ref
        .watch(networkChangesProvider)
        .listen((online) => state = online, onError: (Object _) {});
    ref.onDispose(subscription.cancel);
    return true;
  }

  /// How the last request went.
  // A named flag reads better at the call site than a setter.
  // ignore: use_setters_to_change_properties
  void report({required bool reachable}) => state = reachable;
}
