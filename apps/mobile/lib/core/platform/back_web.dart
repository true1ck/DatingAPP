/// The browser's Back (on an iPhone, the swipe from the edge) while a sheet is
/// open: it closes the sheet, and the page under it stays where it was.
library;

import 'dart:js_interop';

import 'package:mila/core/platform/popups.dart';
import 'package:web/web.dart' as web;

/// True between asking the browser to go forward again and its arrival.
bool _returning = false;

/// Must be installed before the app starts, so that it hears `popstate` before
/// the engine does.
void installBrowserBack() {
  web.window.addEventListener('popstate', _onPopState.toJS, true.toJS);
}

void _onPopState(web.Event event) {
  if (_returning) {
    _returning = false;
    event.stopImmediatePropagation();
    return;
  }
  final popups = Popups.current;
  if (popups == null || popups.isEmpty) return;
  // The engine never hears of this step back, so the router stays put.
  event.stopImmediatePropagation();
  _returning = true;
  web.window.history.forward();
  popups.closeTop();
}
