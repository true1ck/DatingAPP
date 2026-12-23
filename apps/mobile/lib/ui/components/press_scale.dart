import 'package:flutter/widgets.dart';
import 'package:mila/ui/tokens/motion.dart';

/// Shrinks its child while it is pressed: the press feedback of version 3,
/// used instead of a ripple. Does not handle taps itself.
class PressScale extends StatefulWidget {
  const new({
    required this.child,
    this.scale = 0.97,
    this.enabled = true,
    super.key,
  });

  final Widget child;
  final double scale;
  final bool enabled;

  @override
  State<PressScale> createState() => _PressScaleState();
}

class _PressScaleState extends State<PressScale> {
  bool _down = false;

  void _set(bool down) {
    if (_down != down) setState(() => _down = down);
  }

  @override
  Widget build(BuildContext context) => Listener(
    onPointerDown: widget.enabled ? (_) => _set(true) : null,
    onPointerUp: (_) => _set(false),
    onPointerCancel: (_) => _set(false),
    child: AnimatedScale(
      scale: _down && !MilaMotion.reduced(context) ? widget.scale : 1,
      duration: MilaMotion.press,
      curve: MilaMotion.curve,
      child: widget.child,
    ),
  );
}
