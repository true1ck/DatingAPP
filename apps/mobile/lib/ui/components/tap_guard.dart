import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';

/// Tells [press] of every press, where it lands; true takes the press away.
/// Returns how to stop listening.
typedef Presses = VoidCallback Function(bool Function(Offset at) press);

/// Swallows the second tap of a double tap whose first tap opened or closed
/// something.
///
/// A sheet's button sits over the page's own, and a form's over the list it
/// returns to, so the second tap would press whatever had just arrived under
/// the finger: the answer to a question not yet read, or a button that had
/// been covered. Only the same spot is guarded, and only for a moment.
class TapGuard extends StatefulWidget {
  const new({
    required this.changed,
    required this.presses,
    required this.child,
    super.key,
  });

  /// How long after a tap its spot is guarded, if something opened or closed.
  static const window = Duration(milliseconds: 700);

  /// How near the first tap the second has to be.
  static const reach = 48.0;

  /// Tells of a page, sheet or dialog opening or closing.
  final Listenable changed;

  /// Where presses are heard of: that differs in a browser.
  final Presses presses;
  final Widget child;

  static final _replaced = ValueNotifier<int>(0);

  /// For a screen that puts other buttons where the pressed one was, without
  /// opening or closing anything: a form that becomes its own answer.
  static void screenChanged() => _replaced.value++;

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
  late final VoidCallback _stop;
  Offset _at = Offset.zero;
  bool _changedSince = false;

  @override
  void initState() {
    super.initState();
    _stop = widget.presses(_press);
    widget.changed.addListener(_changed);
    TapGuard._replaced.addListener(_changed);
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
    _stop();
    widget.changed.removeListener(_changed);
    TapGuard._replaced.removeListener(_changed);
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

  bool _press(Offset at) {
    // A swallowed tap must not start the wait again.
    if (_guarded(at)) return true;
    _at = at;
    _changedSince = false;
    _recent.forward(from: 0);
    return false;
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
