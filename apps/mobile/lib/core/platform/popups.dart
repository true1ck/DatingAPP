/// The sheets and dialogs open over the current page.
library;

import 'package:flutter/widgets.dart';

/// Watches the root navigator for popups that have no address of their own, so
/// that the browser's Back can close one instead of leaving the page under it.
/// A sheet with an address (a `Page`) is closed by Back already.
final class Popups extends NavigatorObserver {
  new() {
    current = this;
  }

  /// The observer of the running app's router.
  static Popups? current;

  final _open = <Route<Object?>>[];

  /// Counts the pages, sheets and dialogs opened or closed on the root
  /// navigator.
  final changed = ValueNotifier<int>(0);

  bool get isEmpty => _open.isEmpty;

  /// Closes the topmost one, as its own close button would.
  void closeTop() => _open.lastOrNull?.navigator?.maybePop();

  static bool _counts(Route<Object?>? route) =>
      route is PopupRoute && route.settings is! Page;

  @override
  void didPush(Route<Object?> route, Route<Object?>? previousRoute) {
    if (_counts(route)) _open.add(route);
    changed.value++;
  }

  @override
  void didPop(Route<Object?> route, Route<Object?>? previousRoute) {
    _open.remove(route);
    changed.value++;
  }

  @override
  void didRemove(Route<Object?> route, Route<Object?>? previousRoute) {
    _open.remove(route);
    changed.value++;
  }

  @override
  void didReplace({Route<Object?>? newRoute, Route<Object?>? oldRoute}) {
    _open.remove(oldRoute);
    if (_counts(newRoute)) _open.add(newRoute!);
  }
}
