/// Keeps Flutter web's text fields taking text.
///
/// The app turns the semantics tree on for screen readers, and the engine then
/// edits text through an element inside that tree. When that element loses the
/// browser's focus while the framework still counts the field as focused, the
/// engine stops listening to it and nothing typed afterwards arrives. It loses
/// it in two ways:
///
/// * a tap or click on a button moves focus to the button: the browser does it
///   on mousedown, and the engine does it again on click when it guesses from
///   whole-number coordinates that a screen reader made the click;
/// * the browser takes it away itself (the iPhone keyboard's "Done", switching
///   apps), which this path never reports to the framework.
///
/// The first is prevented, so the keyboard also stays up after "Send". The
/// second is repaired when the field is touched again. Both are covered by
/// `scripts/e2e/app/typing.mjs`.
library;

import 'dart:async';
import 'dart:js_interop';
import 'dart:js_interop_unsafe';

import 'package:flutter/scheduler.dart';
import 'package:flutter/widgets.dart';
import 'package:web/web.dart' as web;

bool _isTextField(web.Element? element) =>
    element?.getAttribute('data-semantics-role') == 'text-field';

/// The element an event is aimed at, when it is one inside the app.
web.Element? _inApp(web.Event event) {
  final target = event.target;
  if (target == null || !target.isA<web.Element>()) return null;
  final element = target as web.Element;
  return element.closest('flutter-view') == null ? null : element;
}

bool _typingElsewhere(web.Element target) =>
    _isTextField(web.document.activeElement) &&
    target.closest('input, textarea') == null;

/// Remembers the caret of the field [node] is in; run the result once it has
/// the focus again. A field of one line selects all of itself when focused, and
/// the next letter would replace what was typed.
VoidCallback keptCaret(FocusNode node) {
  final field = node.context?.findAncestorStateOfType<EditableTextState>();
  final caret = field?.textEditingValue.selection;
  return () {
    if (field != null && field.mounted && (caret?.isValid ?? false)) {
      field.widget.controller.selection = caret!;
    }
  };
}

void installTextFocusGuard() {
  // On `window`, so that these run before the engine's own listeners.
  web.window.addEventListener('mousedown', _keepOnMouseDown.toJS, true.toJS);
  web.window.addEventListener('click', _keepOnClick.toJS, true.toJS);
  web.window.addEventListener('focusout', _noteLoss.toJS, true.toJS);
  web.window.addEventListener('focusin', _repair.toJS, true.toJS);
}

void _keepOnMouseDown(web.Event event) {
  final target = _inApp(event);
  if (target != null && _typingElsewhere(target)) event.preventDefault();
}

/// Makes `focus()` do nothing on what was clicked, for this click only.
void _keepOnClick(web.Event event) {
  final target = _inApp(event);
  if (target == null || !_typingElsewhere(target)) return;
  final held = <web.Element>[];
  for (
    web.Element? element = target;
    element != null && element.tagName != 'FLUTTER-VIEW';
    element = element.parentElement
  ) {
    held.add(element);
  }
  final inside = target.querySelectorAll('flt-semantics');
  for (var i = 0; i < inside.length; i++) {
    final child = inside.item(i)! as web.Element;
    if (!_isTextField(child)) held.add(child);
  }
  final nothing = ((JSAny? options) {}).toJS;
  for (final element in held) {
    (element as JSObject)['focus'] = nothing;
  }
  Timer.run(() {
    for (final element in held) {
      (element as JSObject).delete('focus'.toJS);
    }
  });
}

/// The field element that lost the browser's focus, and the framework's node
/// for it, which did not lose its own.
(web.Element, FocusNode)? _lost;

void _noteLoss(web.Event event) {
  final element = _inApp(event);
  if (!_isTextField(element)) return;
  final node = FocusManager.instance.primaryFocus;
  final context = node?.context;
  // A field on its way out loses focus too, and has no place on screen then.
  if (node == null ||
      context == null ||
      !context.mounted ||
      !(context.findRenderObject()?.attached ?? false) ||
      context.findAncestorStateOfType<EditableTextState>() == null) {
    return;
  }
  // When the app moved to another field, that one is focused already.
  final box = element!.getBoundingClientRect();
  final here = Rect.fromLTWH(box.left, box.top, box.width, box.height);
  if (node.rect.overlaps(here)) _lost = (element, node);
}

void _repair(web.Event event) {
  final element = _inApp(event);
  if (!_isTextField(element)) return;
  final lost = _lost;
  _lost = null;
  if (lost == null || !identical(FocusManager.instance.primaryFocus, lost.$2)) {
    return;
  }
  if (!(lost.$1 as JSObject).strictEquals(element! as JSObject).toDart) return;
  // Let go and take it again: the framework then opens a new connection, and
  // the engine listens to the element once more.
  final node = lost.$2;
  final restoreCaret = keptCaret(node);
  node.unfocus();
  SchedulerBinding.instance.addPostFrameCallback((_) {
    if (!(node.context?.mounted ?? false)) return;
    node.requestFocus();
    SchedulerBinding.instance
      ..addPostFrameCallback((_) => restoreCaret())
      ..scheduleFrame();
  });
  SchedulerBinding.instance.scheduleFrame();
}
