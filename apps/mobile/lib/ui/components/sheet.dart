import 'package:material_ui/material_ui.dart';
import 'package:mila/ui/components/icons.dart';
import 'package:mila/ui/tokens/context.dart';

/// The content of a sheet: a serif title, a body that scrolls, and the actions
/// kept in view below it. Show it with `showMilaSheet` or `SheetPage`.
class MilaSheet extends StatefulWidget {
  const new({
    required this.child,
    this.title,
    this.primaryAction,
    this.secondaryAction,
    this.actionsInRow = false,
    this.scrollable = true,
    this.footnote,
    this.closeLabel,
    super.key,
  });

  /// Announced when the sheet opens.
  final String? title;
  final Widget child;

  /// For example a `MilaButton` or `YesButton`.
  final Widget? primaryAction;
  final Widget? secondaryAction;

  /// Secondary on the left, primary on the right, as for "Not yet / Send yes".
  /// Stacks instead at large text.
  final bool actionsInRow;

  /// False when [child] scrolls itself, such as a long list.
  final bool scrollable;

  /// A quiet line under the actions, such as "In danger now? Call 112."
  final String? footnote;

  /// Puts a close button beside the title, for a sheet whose actions offer no
  /// way out. The words are its name.
  final String? closeLabel;

  @override
  State<MilaSheet> createState() => _MilaSheetState();
}

class _MilaSheetState extends State<MilaSheet> {
  // The body moves between layouts as the window changes; its fields keep
  // what was typed.
  final GlobalKey _body = GlobalKey(debugLabel: 'sheet body');

  @override
  Widget build(BuildContext context) {
    final title = widget.title;
    final primaryAction = widget.primaryAction;
    final secondaryAction = widget.secondaryAction;
    final actionsInRow = widget.actionsInRow;
    final scrollable = widget.scrollable;
    final footnote = widget.footnote;
    final child = KeyedSubtree(key: _body, child: widget.child);
    final side = context.screenPadding;
    final colors = context.colors;
    final padded = EdgeInsets.symmetric(horizontal: side);
    final primary = primaryAction;
    final secondary = secondaryAction;
    final stacked =
        !actionsInRow ||
        MediaQuery.textScalerOf(context).scale(10) > 13 ||
        MediaQuery.sizeOf(context).width < 360;

    final actions = primary == null && secondary == null
        ? null
        : stacked
        ? Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              ?primary,
              if (primary != null && secondary != null)
                const SizedBox(height: 4),
              ?secondary,
            ],
          )
        : Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Flexible(child: secondary ?? const SizedBox.shrink()),
              const SizedBox(width: 10),
              // The main action gets the larger share, so it stays on a line.
              Flexible(
                flex: 2,
                child: Align(
                  alignment: AlignmentDirectional.centerEnd,
                  heightFactor: 1,
                  child: primary,
                ),
              ),
            ],
          );

    final close = ClosingFrame.of(context) ? null : widget.closeLabel;
    final words = title == null
        ? null
        : Semantics(
            header: true,
            namesRoute: true,
            child: Text(
              title,
              style: context.type.title.copyWith(color: colors.ink),
            ),
          );
    final head = words == null
        ? null
        : Padding(
            padding: EdgeInsetsDirectional.fromSTEB(
              side,
              0,
              // The button's own margin stands in for the side's.
              close == null ? side : 8,
              12,
            ),
            child: close == null
                ? words
                : Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(child: words),
                      IconButton(
                        tooltip: close,
                        onPressed: () => Navigator.of(context).maybePop(),
                        icon: MilaIcon(MilaIcons.close, color: colors.ink),
                      ),
                    ],
                  ),
          );
    final tail = [
      if (actions != null)
        Padding(
          padding: EdgeInsets.fromLTRB(side, 16, side, 0),
          child: actions,
        ),
      if (footnote case final text?)
        Padding(
          padding: EdgeInsets.fromLTRB(side, 10, side, 0),
          child: Text(
            text,
            textAlign: TextAlign.center,
            style: context.type.label.copyWith(
              color: colors.ink2,
              fontWeight: FontWeight.w400,
            ),
          ),
        ),
      SizedBox(height: side),
    ];

    return LayoutBuilder(
      builder: (context, constraints) {
        // With very little room for the size of the text (landscape with a
        // keyboard, or a small phone at the largest text) it all scrolls:
        // pinned actions would leave the body a slit.
        // A body that scrolls itself cannot be given that, so it keeps the
        // lower limit.
        final needed = scrollable
            ? MediaQuery.textScalerOf(context).scale(10) * 36
            : 360.0;
        if (constraints.maxHeight < needed) {
          return SingleChildScrollView(
            primary: false,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                ?head,
                Padding(padding: padded, child: child),
                ...tail,
              ],
            ),
          );
        }
        return Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            ?head,
            Flexible(
              child: scrollable
                  ? _MoreBelow(
                      child: SingleChildScrollView(
                        primary: false,
                        padding: padded,
                        child: child,
                      ),
                    )
                  : Padding(padding: padded, child: child),
            ),
            // At large text the actions may need to scroll too.
            Flexible(
              flex: 0,
              child: ConstrainedBox(
                constraints: BoxConstraints(
                  maxHeight: constraints.maxHeight * 0.55,
                ),
                child: SingleChildScrollView(
                  primary: false,
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: tail,
                  ),
                ),
              ),
            ),
          ],
        );
      },
    );
  }
}

/// Set by a frame that has a close button of its own, so the sheet in it adds
/// none.
class ClosingFrame extends InheritedWidget {
  const new({required super.child, super.key});

  static bool of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<ClosingFrame>() != null;

  @override
  bool updateShouldNotify(ClosingFrame oldWidget) => false;
}

/// Fades the foot of a body with more below it, so that what is cut off does
/// not read as the end.
class _MoreBelow extends StatefulWidget {
  const new({required this.child});

  final Widget child;

  @override
  State<_MoreBelow> createState() => _MoreBelowState();
}

class _MoreBelowState extends State<_MoreBelow> {
  bool _more = false;

  bool _look(ScrollMetrics metrics) {
    // Not the fields inside, which scroll too.
    if (metrics.axis != Axis.vertical) return false;
    final more = metrics.extentAfter > 8;
    if (more != _more) setState(() => _more = more);
    return false;
  }

  @override
  Widget build(BuildContext context) {
    final paper = context.colors.paper;
    return NotificationListener<ScrollMetricsNotification>(
      onNotification: (n) => n.depth == 0 && _look(n.metrics),
      child: NotificationListener<ScrollUpdateNotification>(
        onNotification: (n) => n.depth == 0 && _look(n.metrics),
        child: Stack(
          children: [
            widget.child,
            if (_more)
              Positioned(
                left: 0,
                right: 0,
                bottom: 0,
                height: 40,
                child: IgnorePointer(
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      gradient: LinearGradient(
                        begin: Alignment.topCenter,
                        end: Alignment.bottomCenter,
                        colors: [paper.withAlpha(0), paper],
                      ),
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}
