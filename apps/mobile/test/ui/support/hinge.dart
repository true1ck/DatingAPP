import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

/// The part of [box] that is actually painted, in window coordinates.
Rect _visible(RenderBox box) {
  var rect = MatrixUtils.transformRect(
    box.getTransformTo(null),
    box.paintBounds,
  );
  RenderObject child = box;
  var parent = child.parent;
  while (parent != null) {
    final clip = parent.describeApproximatePaintClip(child);
    if (clip != null) {
      rect = rect.intersect(
        MatrixUtils.transformRect(parent.getTransformTo(null), clip),
      );
    }
    child = parent;
    parent = child.parent;
  }
  return rect;
}

/// Words and controls on screen whose painted area crosses [hinge].
List<String> crossing(WidgetTester tester, Rect hinge) {
  final finder = find.byWidgetPredicate(
    (widget) =>
        widget is RichText ||
        widget is EditableText ||
        widget is ButtonStyleButton ||
        widget is IconButton ||
        widget is Switch,
  );
  final found = <String>[];
  for (final element in finder.evaluate()) {
    final box = element.renderObject;
    if (box is! RenderBox || !box.hasSize) continue;
    var rect = _visible(box);
    if (box is RenderParagraph) {
      // A paragraph may be wider than its words.
      final words = box.getBoxesForSelection(
        TextSelection(
          baseOffset: 0,
          extentOffset: box.text.toPlainText().length,
        ),
      );
      if (words.isEmpty) continue;
      var bounds = words.first.toRect();
      for (final word in words.skip(1)) {
        bounds = bounds.expandToInclude(word.toRect());
      }
      rect = rect.intersect(
        MatrixUtils.transformRect(box.getTransformTo(null), bounds),
      );
    }
    if (rect.width <= 0 || rect.height <= 0) continue;
    // Touching is not crossing. A fold has no width: something crosses it
    // when it has area on both sides of the line.
    if (rect.right > hinge.left + 0.5 &&
        rect.left < hinge.right - 0.5 &&
        rect.bottom > hinge.top + 0.5 &&
        rect.top < hinge.bottom - 0.5) {
      final widget = element.widget;
      final what = widget is RichText
          ? widget.text.toPlainText()
          : '${widget.runtimeType}';
      found.add('$what at $rect');
    }
  }
  return found;
}
