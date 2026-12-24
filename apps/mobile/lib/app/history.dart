/// What goes into the browser's history, so that Back goes back.
library;

import 'package:flutter/widgets.dart';
import 'package:go_router/go_router.dart';
import 'package:mila/app/links.dart';

/// The router as the app gets it, with [BackHistory] between it and the
/// platform's history.
RouterConfig<RouteMatchList> historyRouterConfig(GoRouter router) =>
    RouterConfig(
      routeInformationProvider: BackHistory(router.routeInformationProvider),
      routeInformationParser: router.routeInformationParser,
      routerDelegate: router.routerDelegate,
      backButtonDispatcher: router.backButtonDispatcher,
    );

/// Replaces the current history entry, rather than adding one, wherever an
/// added one would trap the browser's Back:
///
/// * on the way to or from a page that only waits and then moves on, which
///   Back would otherwise return to, to be sent forward again;
/// * when Back arrives somewhere the member may no longer be and is sent on,
///   which would otherwise put them back in front of where they came from;
/// * on leaving the payment sheet, or the booking screen for the sheet or the
///   date: Back would otherwise ask for payment again, then for a time.
final class BackHistory extends RouteInformationProvider
    with WidgetsBindingObserver {
  new(this._inner);

  static const Set<String> _passing = {
    Paths.root,
    Paths.loading,
    Paths.offline,
    Paths.maintenance,
    Paths.update,
  };

  /// A date's own page, and the payment sheet over it.
  static final _datePage = RegExp(r'^/dates/[^/]+(/pay)?$');

  final RouteInformationProvider _inner;
  bool _watching = false;

  /// The path the current history entry shows.
  String? _entry;

  /// Where the platform has just taken the app, until the router has answered.
  String? _arrived;

  @override
  RouteInformation get value => _inner.value;

  @override
  void addListener(VoidCallback listener) {
    // Before the inner one starts watching the platform: whoever watches first
    // hears of an arrival first.
    if (!_watching) {
      _watching = true;
      WidgetsBinding.instance.addObserver(this);
    }
    _inner.addListener(listener);
  }

  @override
  void removeListener(VoidCallback listener) => _inner.removeListener(listener);

  @override
  Future<bool> didPushRouteInformation(
    RouteInformation routeInformation,
  ) async {
    _entry = _arrived = routeInformation.uri.path;
    // Not handled here: the inner one takes it from there.
    return false;
  }

  @override
  void routerReportsNewRouteInformation(
    RouteInformation routeInformation, {
    RouteInformationReportingType type = RouteInformationReportingType.none,
  }) {
    final to = routeInformation.uri.path;
    final refused =
        _arrived != null && _inner.value.uri.path == _arrived && to != _arrived;
    final from = _entry;
    // Not when the platform brought the app here: that entry already is this.
    final done =
        from != null &&
        from != to &&
        (from.endsWith('/pay') ||
            (from.startsWith('/dates/book/') && _datePage.hasMatch(to)));
    final replace =
        refused || done || _passing.contains(to) || _passing.contains(from);
    _arrived = null;
    _entry = to;
    _inner.routerReportsNewRouteInformation(
      routeInformation,
      type: replace ? RouteInformationReportingType.neglect : type,
    );
  }
}
