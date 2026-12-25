/// What goes into the browser's history, so that Back goes back.
library;

import 'package:flutter/widgets.dart';
import 'package:go_router/go_router.dart';
import 'package:mila/app/links.dart';

/// The router as the app gets it, with [BackHistory] between it and the
/// platform's history.
RouterConfig<RouteMatchList> historyRouterConfig(
  GoRouter router, {
  void Function(int steps)? goBack,
}) => RouterConfig(
  routeInformationProvider: BackHistory(
    router.routeInformationProvider,
    goBack: goBack,
  ),
  routeInformationParser: router.routeInformationParser,
  routerDelegate: router.routerDelegate,
  backButtonDispatcher: router.backButtonDispatcher,
);

/// A history entry: its address, and the router's own record of what is shown.
typedef _Entry = ({String path, Object? state});

/// Replaces the current history entry, rather than adding one, wherever an
/// added one would trap the browser's Back:
///
/// * on the way to or from a page that only waits and then moves on, which
///   Back would otherwise return to, to be sent forward again;
/// * when Back arrives somewhere the member may no longer be and is sent on,
///   which would otherwise put them back in front of where they came from;
/// * on leaving the payment sheet, or the booking screen for the sheet or the
///   date: Back would otherwise ask for payment again, then for a time.
///
/// Closing a sheet steps back in the history instead of adding the page under
/// it again, where that page has an entry: Back from there would otherwise
/// open the sheet once more. Where it has none, the page takes the sheet's.
final class BackHistory extends RouteInformationProvider
    with WidgetsBindingObserver {
  new(this._inner, {this.goBack});

  /// The browser's Back, where there is a browser.
  final void Function(int steps)? goBack;

  static const Set<String> _passing = {
    Paths.root,
    Paths.loading,
    Paths.offline,
    Paths.maintenance,
    Paths.update,
  };

  /// A date's own page, and the payment sheet over it.
  static final _datePage = RegExp(r'^/dates/[^/]+(/pay)?$');

  /// The addresses that are sheets over another page.
  static final _sheet = RegExp(r'(/yes|/pass|/cancel|/pay)$|^/report$');

  final RouteInformationProvider _inner;
  bool _watching = false;

  /// The current history entry, and those known to be behind it.
  _Entry? _current;
  final _behind = <_Entry>[];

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
    final to = (path: routeInformation.uri.path, state: routeInformation.state);
    _arrived = to.path;
    final current = _current;
    if (current == null || !_same(current, to)) {
      final at = _behind.lastIndexWhere((entry) => _same(entry, to));
      if (at >= 0) {
        _behind.removeRange(at, _behind.length);
      } else if (current != null) {
        // Forward again, as far as can be told.
        _behind.add(current);
      }
      _current = to;
    }
    // Not handled here: the inner one takes it from there.
    return false;
  }

  @override
  void routerReportsNewRouteInformation(
    RouteInformation routeInformation, {
    RouteInformationReportingType type = RouteInformationReportingType.none,
  }) {
    final to = (path: routeInformation.uri.path, state: routeInformation.state);
    final refused =
        _arrived != null &&
        _inner.value.uri.path == _arrived &&
        to.path != _arrived;
    final current = _current;
    final leftSheet =
        current != null &&
        _sheet.hasMatch(_top(current)) &&
        _top(to) != _top(current);
    if (leftSheet && goBack != null) {
      final at = _behind.lastIndexWhere((entry) => _same(entry, to));
      if (at >= 0) {
        final steps = _behind.length - at;
        _behind.removeRange(at, _behind.length);
        _current = to;
        _arrived = null;
        goBack!(steps);
        return;
      }
    }
    final from = current?.path;
    final done =
        from != null &&
        from != to.path &&
        (from.endsWith('/pay') ||
            (from.startsWith('/dates/book/') && _datePage.hasMatch(to.path)));
    final replace =
        refused ||
        leftSheet ||
        done ||
        _passing.contains(to.path) ||
        _passing.contains(from);
    // Not when the platform brought the app here: that entry already is this.
    if (!replace && current != null && !_same(current, to)) {
      _behind.add(current);
    }
    _arrived = null;
    _current = to;
    _inner.routerReportsNewRouteInformation(
      routeInformation,
      type: replace ? RouteInformationReportingType.neglect : type,
    );
  }

  /// The address of what is on top: a pushed sheet keeps the address of the
  /// page under it, and only the router's record names it.
  static String _top(_Entry entry) => switch (entry.state) {
    {'imperativeMatches': [..., {'location': final String location}]} =>
      Uri.parse(location).path,
    _ => entry.path,
  };

  static bool _same(_Entry one, _Entry other) =>
      one.path == other.path && _equal(one.state, other.state);

  static bool _equal(Object? one, Object? other) => switch ((one, other)) {
    (final Map<Object?, Object?> a, final Map<Object?, Object?> b) =>
      a.length == b.length &&
          a.keys.every((key) => b.containsKey(key) && _equal(a[key], b[key])),
    (final List<Object?> a, final List<Object?> b) =>
      a.length == b.length &&
          Iterable<int>.generate(a.length).every((i) => _equal(a[i], b[i])),
    _ => one == other,
  };
}
