import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mila/ui/tokens/context.dart';

/// Draws a ring around whatever the keyboard is on.
///
/// The controls' own focus colour is too faint to find. The ring is two lines,
/// in the ink and the paper colour, so that it shows on any ground, and it is
/// there only after a key was used: a touch or a click takes it away.
class FocusRing extends StatefulWidget {
  const new({required this.child, super.key});

  final Widget child;

  @override
  State<FocusRing> createState() => _FocusRingState();
}

class _FocusRingState extends State<FocusRing> {
  static final Set<LogicalKeyboardKey> _moving = {
    LogicalKeyboardKey.tab,
    LogicalKeyboardKey.arrowUp,
    LogicalKeyboardKey.arrowDown,
    LogicalKeyboardKey.arrowLeft,
    LogicalKeyboardKey.arrowRight,
  };

  final GlobalKey<State<StatefulWidget>> _here = GlobalKey();
  bool _keyboard = false;
  bool _watching = false;
  Rect? _ring;

  /// What the keyboard was on at the last look.
  FocusNode? _on;

  @override
  void initState() {
    super.initState();
    HardwareKeyboard.instance.addHandler(_key);
    GestureBinding.instance.pointerRouter.addGlobalRoute(_pointer);
    FocusManager.instance.addListener(_look);
  }

  @override
  void dispose() {
    HardwareKeyboard.instance.removeHandler(_key);
    GestureBinding.instance.pointerRouter.removeGlobalRoute(_pointer);
    FocusManager.instance.removeListener(_look);
    super.dispose();
  }

  /// Only looks on: the key still does what it does.
  bool _key(KeyEvent event) {
    if (_moving.contains(event.logicalKey)) {
      _keyboard = true;
      _look();
    }
    return false;
  }

  void _pointer(PointerEvent event) {
    if (event is PointerDownEvent && _keyboard) {
      _keyboard = false;
      _look();
    }
  }

  /// Looks again after this frame, and after every later one while the ring is
  /// wanted, as what is focused moves when a page scrolls. It asks for no
  /// frames of its own.
  void _look() {
    if (_watching) return;
    _watching = true;
    SchedulerBinding.instance
      ..addPostFrameCallback(_measure)
      ..ensureVisualUpdate();
  }

  void _measure(Duration _) {
    _watching = false;
    if (!mounted) return;
    final node = _keyboard ? FocusManager.instance.primaryFocus : null;
    if (node != _on) {
      _on = node;
      final context = node?.context;
      if (context != null && context.mounted) _clearOfBars(context);
    }
    final ring = _keyboard ? _focused() : null;
    if (ring != _ring) setState(() => _ring = ring);
    if (_keyboard) {
      _watching = true;
      SchedulerBinding.instance.addPostFrameCallback(_measure);
    }
  }

  /// The tab bar lies over the foot of a page, and bringing something "into
  /// view" for the keyboard can leave it under the bar. This brings it above.
  void _clearOfBars(BuildContext context) {
    final inset = context
        .getInheritedWidgetOfExactType<MediaQuery>()
        ?.data
        .padding
        .bottom;
    if (inset == null || inset == 0) return;
    final scrollable = Scrollable.maybeOf(context, axis: Axis.vertical);
    final render = context.findRenderObject();
    final view = scrollable?.context.findRenderObject();
    final here = _here.currentContext?.findRenderObject();
    if (scrollable == null ||
        render is! RenderBox ||
        view is! RenderBox ||
        here is! RenderBox ||
        !render.hasSize) {
      return;
    }
    double foot(RenderBox box) => MatrixUtils.transformRect(
      box.getTransformTo(here),
      Offset.zero & box.size,
    ).bottom;
    // The ring itself needs a little room under what it goes round.
    final under =
        foot(render) + 6 - math.min(foot(view), here.size.height - inset);
    if (under <= 0) return;
    final position = scrollable.position;
    final way = scrollable.axisDirection == AxisDirection.up ? -1 : 1;
    position.jumpTo(
      (position.pixels + under * way).clamp(
        position.minScrollExtent,
        position.maxScrollExtent,
      ),
    );
  }

  Rect? _focused() {
    final node = FocusManager.instance.primaryFocus;
    final context = node?.context;
    // A scope is a whole page, and a text field marks itself.
    if (node == null ||
        node is FocusScopeNode ||
        context == null ||
        !context.mounted ||
        context.findAncestorStateOfType<EditableTextState>() != null) {
      return null;
    }
    final render = context.findRenderObject();
    final here = _here.currentContext?.findRenderObject();
    if (render is! RenderBox || !render.attached || !render.hasSize) {
      return null;
    }
    if (here is! RenderBox) return null;
    return MatrixUtils.transformRect(
      render.getTransformTo(here),
      Offset.zero & render.size,
    );
  }

  @override
  Widget build(BuildContext context) => Stack(
    key: _here,
    textDirection: TextDirection.ltr,
    fit: StackFit.passthrough,
    children: [
      widget.child,
      if (_ring case final ring?)
        Positioned.fill(
          child: IgnorePointer(
            child: CustomPaint(
              key: const ValueKey('focus-ring'),
              painter: FocusRingPainter(
                ring,
                outer: context.colors.ink,
                inner: context.colors.paper,
              ),
            ),
          ),
        ),
    ],
  );
}

@visibleForTesting
class FocusRingPainter extends CustomPainter {
  const new(this.around, {required this.outer, required this.inner});

  final Rect around;
  final Color outer;
  final Color inner;

  @override
  void paint(Canvas canvas, Size size) {
    final line = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2;
    // Kept on screen for something that reaches an edge.
    final box = around.inflate(3).intersect((Offset.zero & size).deflate(1));
    canvas
      ..drawRRect(
        RRect.fromRectAndRadius(box, const Radius.circular(8)),
        line..color = outer,
      )
      ..drawRRect(
        RRect.fromRectAndRadius(box.deflate(2), const Radius.circular(6)),
        line..color = inner,
      );
  }

  @override
  bool shouldRepaint(FocusRingPainter old) =>
      old.around != around || old.outer != outer || old.inner != inner;
}
