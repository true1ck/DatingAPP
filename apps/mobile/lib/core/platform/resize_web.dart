/// A phone browser that is unfolded, or split, while something is being typed.
///
/// On a phone the engine takes any resize during typing for the keyboard
/// opening and keeps the old size, unless the screen turned: the app then stays
/// in a corner of its new window. A keyboard never changes the width, so when
/// the width changes, typing is ended, the engine asked to measure again, and
/// the field taken up again where it was. Covered by
/// `scripts/e2e/app/typing.mjs`.
library;

import 'dart:async';
import 'dart:js_interop';

import 'package:flutter/foundation.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/widgets.dart';
import 'package:mila/core/platform/text_focus_web.dart';
import 'package:web/web.dart' as web;

bool _typing() => switch (web.document.activeElement?.tagName) {
  'INPUT' || 'TEXTAREA' => true,
  _ => false,
};

(int, int) _size() {
  final page = web.document.documentElement!;
  return (page.clientWidth, page.clientHeight);
}

/// Long enough without a resize for the window to have opened and the keyboard
/// to have gone, so that neither is measured halfway.
const _settled = Duration(milliseconds: 350);

/// Runs [then] once the next frame is done.
void _afterFrame(VoidCallback then) {
  SchedulerBinding.instance
    ..addPostFrameCallback((_) => then())
    ..scheduleFrame();
}

/// The field being typed in, let go of; calling the result takes it up again.
VoidCallback _letGo() {
  final node = FocusManager.instance.primaryFocus;
  final restoreCaret = node == null ? null : keptCaret(node);
  node?.unfocus();

  // More than once: a layout that has just become two panes takes the focus
  // for itself at the same moment.
  void takeUp(int tries) => _afterFrame(() {
    final now = FocusManager.instance.primaryFocus;
    // It has gone, or something else was touched meanwhile.
    if (node == null ||
        !(node.context?.mounted ?? false) ||
        (now != node && now is! FocusScopeNode)) {
      return;
    }
    if (now == node) {
      restoreCaret?.call();
    } else if (tries > 0) {
      node.requestFocus();
      takeUp(tries - 1);
    }
  });
  return () => takeUp(3);
}

void installResizeGuard() {
  final viewport = web.window.visualViewport;
  if (viewport == null ||
      (defaultTargetPlatform != TargetPlatform.android &&
          defaultTargetPlatform != TargetPlatform.iOS)) {
    return;
  }
  var (width, height) = _size();
  VoidCallback? takeUp;
  Timer? settling;

  void measure() {
    settling = null;
    viewport.dispatchEvent(web.Event('resize'));
    takeUp?.call();
    takeUp = null;
  }

  void resized(web.Event _) {
    final (newWidth, newHeight) = _size();
    if (settling != null) {
      settling!.cancel();
      settling = Timer(_settled, measure);
    }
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
    takeUp = _letGo();
    settling = Timer(_settled, measure);
  }

  viewport.addEventListener('resize', resized.toJS);
}
