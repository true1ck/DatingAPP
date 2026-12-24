/// Presses as the browser reports them.
///
/// The app keeps the semantics tree on in a browser, and the engine then
/// answers a tap on a button with a semantics action: the framework never hears
/// of the pointer. So presses are read, and one to be ignored taken away, at
/// the window, before the engine. No widget test reaches this: check a double
/// tap in a real browser after changing it.
library;

import 'dart:js_interop';
import 'dart:ui' show Offset;

import 'package:web/web.dart' as web;

void _stop(web.Event event) {
  event
    ..stopImmediatePropagation()
    ..preventDefault();
}

/// Tells [press] of every press, where it lands; true takes the whole press
/// away, its click included. Returns how to stop listening.
void Function() listenForPresses(bool Function(Offset at) press) {
  var taken = false;
  final down = (web.PointerEvent event) {
    if (!event.isPrimary) return;
    taken = press(Offset(event.clientX.toDouble(), event.clientY.toDouble()));
    if (taken) _stop(event);
  }.toJS;
  final up = (web.Event event) {
    if (taken) _stop(event);
  }.toJS;
  final click = (web.Event event) {
    if (taken) _stop(event);
    taken = false;
  }.toJS;
  // A click made from the keyboard is not the press that was taken.
  final key = (web.Event event) {
    taken = false;
  }.toJS;
  final listeners = {
    'pointerdown': down,
    'pointerup': up,
    'pointercancel': up,
    'click': click,
    'keydown': key,
  };
  // On `window`, capturing, so that these run before the engine's own.
  for (final MapEntry(key: type, value: listener) in listeners.entries) {
    web.window.addEventListener(type, listener, true.toJS);
  }
  return () {
    for (final MapEntry(key: type, value: listener) in listeners.entries) {
      web.window.removeEventListener(type, listener, true.toJS);
    }
  };
}
