import 'package:flutter/widgets.dart';

/// Makes a drawing of our own into a control: a tap presses it, and the
/// keyboard can reach it and press it too, which a tap detector alone can't.
class Pressable extends StatelessWidget {
  const new({required this.onTap, required this.child, super.key});

  final VoidCallback? onTap;
  final Widget child;

  @override
  Widget build(BuildContext context) => FocusableActionDetector(
    enabled: onTap != null,
    mouseCursor: onTap == null ? MouseCursor.defer : SystemMouseCursors.click,
    actions: {
      ActivateIntent: CallbackAction<ActivateIntent>(
        onInvoke: (_) => onTap?.call(),
      ),
    },
    child: GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: child,
    ),
  );
}
