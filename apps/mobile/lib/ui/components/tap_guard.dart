import 'package:flutter/gestures.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';

/// Swallows the second tap of a double tap whose first tap opened or closed
/// something.
///
/// A sheet's button sits over the page's own, and a form's over the list it
/// returns to, so the second tap would press whatever had just arrived under
/// the finger: the answer to a question not yet read, or a button that had
/// been covered. Only the same spot is guarded, and only for a moment.
class TapGuard extends StatefulWidget {
  const new({required this.changed, required this.child, super.key});

  /// How long after a tap its spot is guarded, if something opened or closed.
  static const window = Duration(milliseconds: 700);

  /// How near the first tap the second has to be.
  static const reach = 48.0;

  /// Tells of a page, sheet or dialog opening or closing.
  final Listenable changed;
  final Widget child;

  @override
  State<TapGuard> createState() => _TapGuardState();
}

class _TapGuardState extends State<TapGuard>
    with SingleTickerProviderStateMixin {
  /// Runs while the last tap is recent. A ticker rather than a timer, so that
  /// what waits for the screen to be at rest waits for this too.
  late final _recent = AnimationController(
    vsync: this,
    duration: TapGuard.window,
    // The length is a matter of the finger, not of animation.
    animationBehavior: AnimationBehavior.preserve,
  );
  Offset _at = Offset.zero;
  bool _changedSince = false;

  @override
  void initState() {
    super.initState();
    GestureBinding.instance.pointerRouter.addGlobalRoute(_pointer);
    widget.changed.addListener(_changed);
  }

  @override
  void didUpdateWidget(TapGuard old) {
    super.didUpdateWidget(old);
    if (old.changed == widget.changed) return;
    old.changed.removeListener(_changed);
    widget.changed.addListener(_changed);
  }

  @override
  void dispose() {
    GestureBinding.instance.pointerRouter.removeGlobalRoute(_pointer);
    widget.changed.removeListener(_changed);
    _recent.dispose();
    super.dispose();
  }

  void _changed() {
    if (_recent.isAnimating) _changedSince = true;
  }

  bool _guarded(Offset at) =>
      _recent.isAnimating &&
      _changedSince &&
      (at - _at).distance <= TapGuard.reach;

  void _pointer(PointerEvent event) {
    // A swallowed tap must not start the wait again.
    if (event is! PointerDownEvent || _guarded(event.position)) return;
    _at = event.position;
    _changedSince = false;
    _recent.forward(from: 0);
  }

  @override
  Widget build(BuildContext context) =>
      _Guard(guarded: _guarded, child: widget.child);
}

class _Guard extends SingleChildRenderObjectWidget {
  const new({required this.guarded, required super.child});

  final bool Function(Offset position) guarded;

  @override
  RenderObject createRenderObject(BuildContext context) =>
      _RenderGuard(guarded);

  @override
  void updateRenderObject(BuildContext context, _RenderGuard renderObject) =>
      renderObject.guarded = guarded;
}

class _RenderGuard extends RenderProxyBox {
  new(this.guarded);

  bool Function(Offset position) guarded;

  @override
  bool hitTest(BoxHitTestResult result, {required Offset position}) {
    if (!size.contains(position)) return false;
    if (guarded(localToGlobal(position))) {
      result.add(BoxHitTestEntry(this, position));
      return true;
    }
    return super.hitTest(result, position: position);
  }
}
