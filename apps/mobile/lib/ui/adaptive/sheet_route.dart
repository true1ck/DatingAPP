import 'dart:async';
import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';
import 'package:mila/ui/adaptive/window.dart';
import 'package:mila/ui/components/icons.dart';
import 'package:mila/ui/components/sheet.dart';
import 'package:mila/ui/tokens/context.dart';
import 'package:mila/ui/tokens/motion.dart';
import 'package:mila/ui/tokens/palette.g.dart';
import 'package:mila/ui/tokens/shape.dart';

/// A sheet that suits the window it is in, and keeps doing so while the window
/// changes:
///
/// * narrow: a bottom sheet with a drag handle;
/// * 600 wide or more: a centred panel;
/// * short (landscape): a full page;
/// * folded: inside the screen half that opened it.
class MilaSheetRoute<T> extends PopupRoute<T> {
  new({
    required this.builder,
    required this.closeLabel,
    this.anchorPoint,
    super.settings,
  });

  final WidgetBuilder builder;

  /// Read for the close button and the dimmed area, for example "Close".
  final String closeLabel;

  /// Where the sheet was opened from, to choose a side of a fold.
  final Offset? anchorPoint;

  @override
  Color get barrierColor => MilaScrimTokens.barrier;

  @override
  bool get barrierDismissible => true;

  @override
  String get barrierLabel => closeLabel;

  @override
  Duration get transitionDuration => MilaMotion.sheet;

  @override
  Duration get reverseTransitionDuration => MilaMotion.sheetExit;

  @override
  Widget buildPage(
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
  ) => _SheetFrame(
    route: this,
    child: Builder(builder: builder),
  );
}

/// A route-backed sheet, so that a sheet has its own address and the back
/// gesture closes only the sheet.
class SheetPage<T> extends Page<T> {
  const new({
    required this.child,
    required this.closeLabel,
    this.anchorPoint,
    super.key,
    super.name,
    super.arguments,
    super.restorationId,
  });

  final Widget child;
  final String closeLabel;
  final Offset? anchorPoint;

  @override
  Route<T> createRoute(BuildContext context) => MilaSheetRoute<T>(
    settings: this,
    closeLabel: closeLabel,
    anchorPoint: anchorPoint,
    builder: (context) =>
        (ModalRoute.of(context)!.settings as SheetPage<T>).child,
  );
}

/// Opens [builder] as a sheet and returns what it is popped with.
Future<T?> showMilaSheet<T>(
  BuildContext context, {
  required WidgetBuilder builder,
  required String closeLabel,
}) {
  Offset? anchor;
  final box = context.findRenderObject();
  if (box is RenderBox && box.hasSize) {
    anchor = box.localToGlobal(box.size.center(Offset.zero));
  }
  return Navigator.of(context, rootNavigator: true).push(
    MilaSheetRoute<T>(
      builder: builder,
      closeLabel: closeLabel,
      anchorPoint: anchor,
    ),
  );
}

enum _SheetMode { bottom, panel, page }

class _SheetFrame extends StatefulWidget {
  const new({required this.route, required this.child});

  final MilaSheetRoute<Object?> route;
  final Widget child;

  @override
  State<_SheetFrame> createState() => _SheetFrameState();
}

class _SheetFrameState extends State<_SheetFrame> {
  final GlobalKey _content = GlobalKey(debugLabel: 'sheet content');
  final GlobalKey _surface = GlobalKey(debugLabel: 'sheet surface');

  /// How far the finger has pulled the sheet down.
  double _pulled = 0;
  bool _pulling = false;

  void _pull(DragUpdateDetails details) => setState(() {
    _pulling = true;
    _pulled = math.max(0, _pulled + details.primaryDelta!);
  });

  void _release(DragEndDetails details) {
    final height =
        (_surface.currentContext?.findRenderObject() as RenderBox?)
            ?.size
            .height ??
        400;
    final velocity = details.primaryVelocity ?? 0;
    final dismiss = velocity > 700 || _pulled > height * 0.35;
    setState(() {
      _pulling = false;
      if (!dismiss) _pulled = 0;
    });
    if (dismiss) Navigator.of(context).maybePop();
  }

  @override
  Widget build(BuildContext context) {
    return DisplayFeatureSubScreen(
      anchorPoint: widget.route.anchorPoint,
      child: Builder(
        builder: (context) {
          final window = MilaWindow.of(context);
          final mode = window.short
              ? _SheetMode.page
              : window.size.width >= 600
              ? _SheetMode.panel
              : _SheetMode.bottom;
          final content = KeyedSubtree(key: _content, child: widget.child);
          final animation = CurvedAnimation(
            parent: widget.route.animation!,
            curve: MilaMotion.curve,
            reverseCurve: MilaMotion.curve.flipped,
          );
          final surface = switch (mode) {
            _SheetMode.bottom => _bottom(context, content),
            _SheetMode.panel => _panel(context, content),
            _SheetMode.page => _page(context, content),
          };
          return Semantics(
            scopesRoute: true,
            explicitChildNodes: true,
            child: MilaMotion.reduced(context)
                ? FadeTransition(
                    opacity: widget.route.animation!,
                    child: surface,
                  )
                : mode == _SheetMode.panel
                ? FadeTransition(
                    opacity: widget.route.animation!,
                    child: SlideTransition(
                      position: Tween(
                        begin: const Offset(0, 0.04),
                        end: Offset.zero,
                      ).animate(animation),
                      child: surface,
                    ),
                  )
                : SlideTransition(
                    position: Tween(
                      begin: const Offset(0, 1),
                      end: Offset.zero,
                    ).animate(animation),
                    child: surface,
                  ),
          );
        },
      ),
    );
  }

  Widget _bottom(BuildContext context, Widget content) {
    final media = MediaQuery.of(context);
    final colors = context.colors;
    return Align(
      alignment: Alignment.bottomCenter,
      child: AnimatedContainer(
        duration: _pulling ? Duration.zero : MilaMotion.toggle,
        curve: MilaMotion.curve,
        transform: Matrix4.translationValues(0, _pulled, 0),
        padding: EdgeInsets.only(bottom: media.viewInsets.bottom),
        constraints: BoxConstraints(
          maxHeight: media.size.height - media.padding.top - 8,
        ),
        child: GestureDetector(
          onVerticalDragUpdate: _pull,
          onVerticalDragEnd: _release,
          excludeFromSemantics: true,
          child: Material(
            key: _surface,
            color: colors.paper,
            clipBehavior: Clip.antiAlias,
            shape: RoundedRectangleBorder(
              borderRadius: MilaBorders.sheetTop,
              side: Theme.of(context).brightness == Brightness.dark
                  ? BorderSide(color: colors.hairline)
                  : BorderSide.none,
            ),
            child: MediaQuery.removeViewInsets(
              context: context,
              removeBottom: true,
              child: SafeArea(
                top: false,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    ExcludeSemantics(
                      child: Center(
                        child: Container(
                          width: 36,
                          height: 4,
                          margin: const EdgeInsets.only(top: 10, bottom: 14),
                          decoration: BoxDecoration(
                            color: colors.chipLine,
                            borderRadius: BorderRadius.circular(2),
                          ),
                        ),
                      ),
                    ),
                    Flexible(child: content),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _panel(BuildContext context, Widget content) {
    final media = MediaQuery.of(context);
    final colors = context.colors;
    return SafeArea(
      child: AnimatedPadding(
        duration: MilaMotion.press,
        padding: EdgeInsets.fromLTRB(24, 24, 24, 24 + media.viewInsets.bottom),
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: MilaSizes.sheetPanel),
            child: Material(
              key: _surface,
              color: colors.paper,
              clipBehavior: Clip.antiAlias,
              shape: RoundedRectangleBorder(
                borderRadius: MilaBorders.sheet,
                side: Theme.of(context).brightness == Brightness.dark
                    ? BorderSide(color: colors.hairline)
                    : BorderSide.none,
              ),
              child: MediaQuery.removeViewInsets(
                context: context,
                removeBottom: true,
                child: Padding(
                  padding: const EdgeInsets.only(top: 24),
                  child: content,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _page(BuildContext context, Widget content) => Material(
    key: _surface,
    color: context.colors.paper,
    child: SafeArea(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Align(
            alignment: AlignmentDirectional.centerStart,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 8),
              child: IconButton(
                onPressed: () => Navigator.of(context).maybePop(),
                tooltip: widget.route.closeLabel,
                icon: const MilaIcon(MilaIcons.close),
              ),
            ),
          ),
          Expanded(
            child: ContentColumn(child: ClosingFrame(child: content)),
          ),
        ],
      ),
    ),
  );
}
