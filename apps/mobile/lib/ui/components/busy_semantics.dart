import 'package:flutter/widgets.dart';

/// What a screen reader is told of a button that is working: still a button, by
/// its name, and one that cannot be pressed.
///
/// The spinner in it must not be heard of at all: its role would be merged into
/// the button's, and a browser then reads plain text. The button itself stays
/// enabled for the keyboard, which would otherwise move on to the next control.
class BusySemantics extends StatelessWidget {
  const new({
    required this.busy,
    required this.label,
    required this.child,
    super.key,
  });

  final bool busy;
  final String label;

  /// The button.
  final Widget child;

  @override
  Widget build(BuildContext context) => Focus(
    canRequestFocus: false,
    skipTraversal: true,
    includeSemantics: false,
    // One node whether busy or not, so that a screen reader stays on it.
    child: Builder(
      builder: (context) => MergeSemantics(
        child: Semantics(
          button: busy ? true : null,
          enabled: busy ? false : null,
          focusable: busy ? true : null,
          focused: busy ? Focus.of(context).hasFocus : null,
          label: busy ? label : null,
          child: ExcludeSemantics(excluding: busy, child: child),
        ),
      ),
    ),
  );
}
