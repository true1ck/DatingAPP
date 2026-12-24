/// A phone browser that is unfolded, or split, while something is being typed.
///
/// On a phone the engine takes any resize during typing for the keyboard
/// opening and keeps the old size, unless the screen turned: the app then stays
/// in a corner of its new window. A keyboard never changes the width, so when
/// the width changes, typing is ended and the engine asked to measure again.
library;

import 'dart:async';
import 'dart:js_interop';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:web/web.dart' as web;

bool _typing() => switch (web.document.activeElement?.tagName) {
  'INPUT' || 'TEXTAREA' => true,
  _ => false,
};

(int, int) _size() {
  final page = web.document.documentElement!;
  return (page.clientWidth, page.clientHeight);
}

void installResizeGuard() {
  final viewport = web.window.visualViewport;
  if (viewport == null ||
      (defaultTargetPlatform != TargetPlatform.android &&
          defaultTargetPlatform != TargetPlatform.iOS)) {
    return;
  }
  var (width, height) = _size();
  void resized(web.Event _) {
    final (newWidth, newHeight) = _size();
    if (newWidth == width) {
      if (!_typing()) height = newHeight;
      return;
    }
    // The engine sees a turned screen for itself, and keeps the keyboard.
    final turned =
        newHeight != height && (height > width) != (newHeight > newWidth);
    width = newWidth;
    height = newHeight;
    if (turned || !_typing()) return;
    FocusManager.instance.primaryFocus?.unfocus();
    Timer(const Duration(milliseconds: 100), () {
      viewport.dispatchEvent(web.Event('resize'));
    });
  }

  viewport.addEventListener('resize', resized.toJS);
}
