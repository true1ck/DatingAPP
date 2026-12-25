import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';
import 'package:mila/ui/adaptive/window.dart';
import 'package:mila/ui/components/banner.dart';
import 'package:mila/ui/components/collapsing_header.dart';
import 'package:mila/ui/components/icons.dart';
import 'package:mila/ui/theme.dart';
import 'package:mila/ui/tokens/context.dart';
import 'package:mila/ui/tokens/shape.dart';

/// The frame of a content screen: safe areas, a back button and trailing
/// action, a body that scrolls in a column of readable width, and actions
/// pinned above the keyboard.
///
/// It keeps clear of a separating hinge: beside a vertical one the page stays
/// on the leading side; folded on a table, the body or picture stays above and
/// the actions go below. It must fill the height of the window.
class MilaScaffold extends StatefulWidget {
  const new({
    required this.body,
    this.onBack,
    this.backLabel,
    this.stepLabel,
    this.trailing,
    this.footer,
    this.notice,
    this.scroll = true,
    this.padded = true,
    this.onRefresh,
    this.controller,
    this.picture,
    this.title,
    super.key,
  }) : assert(onBack == null || backLabel != null, 'Name the back button'),
       assert(picture == null || scroll, 'A picture scrolls with the body');

  final Widget body;
  final VoidCallback? onBack;
  final String? backLabel;

  /// Quiet text at the right of the top bar, for example "1 of 5".
  final String? stepLabel;

  /// An action at the right of the top bar.
  final Widget? trailing;

  /// Stays at the bottom, above the keyboard.
  final Widget? footer;

  /// The offline line.
  final String? notice;

  /// False when [body] scrolls itself, such as a chat.
  final bool scroll;

  /// Side padding around [body]; false for full-bleed content.
  final bool padded;

  /// Pull to refresh.
  final Future<void> Function()? onRefresh;
  final ScrollController? controller;

  /// A picture at the very top, edge to edge and under the status bar. It
  /// scrolls with the body; the top bar lies over it.
  final Widget? picture;

  /// Names the page in the bar that appears once [picture] has scrolled away.
  final String? title;

  @override
  State<MilaScaffold> createState() => _MilaScaffoldState();
}

class _MilaScaffoldState extends State<MilaScaffold> {
  // These move between layouts as the device folds, keeping their state.
  final GlobalKey _picture = GlobalKey(debugLabel: 'page picture');
  final GlobalKey _scroller = GlobalKey(debugLabel: 'page body');
  final GlobalKey _footer = GlobalKey(debugLabel: 'page footer');

  double _pictureExtent() {
    final box = _picture.currentContext?.findRenderObject() as RenderBox?;
    return box != null && box.hasSize ? box.size.height : 0;
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final side = context.screenPadding;
    // Read before the Scaffold takes the keyboard inset away from the body.
    final keyboardOpen = MediaQuery.viewInsetsOf(context).bottom > 0;

    return AnnotatedRegion(
      value: milaOverlayStyle(colors),
      child: Scaffold(
        body: Builder(
          builder: (context) => _besideHinge(context, side, keyboardOpen),
        ),
      ),
    );
  }

  /// Beside a separating vertical hinge the page keeps to its leading side.
  Widget _besideHinge(BuildContext context, double side, bool keyboardOpen) {
    final window = MilaWindow.of(context);
    final hinge = window.hinge;
    final beside = hinge != null && hinge.vertical && hinge.separating;
    final size = window.size;
    final leftToRight = Directionality.of(context) == TextDirection.ltr;
    final rect = !beside
        ? Offset.zero & size
        : leftToRight
        ? Rect.fromLTRB(0, 0, hinge.bounds.left, size.height)
        : Rect.fromLTRB(hinge.bounds.right, 0, size.width, size.height);
    // The same widgets either way, so that nothing is rebuilt on folding.
    return Align(
      alignment: AlignmentDirectional.topStart,
      child: SizedBox(
        width: beside ? rect.width : double.infinity,
        height: double.infinity,
        child: MilaSubWindow(
          rect: rect,
          child: Builder(
            builder: (context) => _page(context, side, keyboardOpen),
          ),
        ),
      ),
    );
  }

  Widget _page(BuildContext context, double side, bool keyboardOpen) {
    final safe = MediaQuery.paddingOf(context);
    final bottom = keyboardOpen ? 0.0 : safe.bottom;
    final hinge = MilaWindow.of(context).hinge;
    final table = hinge != null && !hinge.vertical && hinge.separating
        ? hinge.bounds
        : null;
    final picture = widget.picture;
    final notice = widget.notice;
    final underStatusBar = picture != null && notice == null;
    final hasBar =
        widget.onBack != null ||
        widget.stepLabel != null ||
        widget.trailing != null;

    final page = SafeArea(
      top: !underStatusBar,
      bottom: false,
      child: LayoutBuilder(
        builder: (context, constraints) {
          final height = constraints.maxHeight;
          final top = underStatusBar ? 0.0 : safe.top;
          // The part of this column above a horizontal hinge, if both parts
          // are of use.
          final upper = table == null ? null : table.top - top;
          final lower = upper == null ? 0.0 : height - upper - table!.height;
          final split = upper != null && upper >= 160 && lower >= 120;

          // With little height the bar and footer scroll away.
          final barFixed = !widget.scroll || height >= 420;
          final footerFixed = !widget.scroll || height >= 300;
          final actions = widget.footer == null
              ? null
              : KeyedSubtree(
                  key: _footer,
                  child: _column(
                    Padding(
                      padding: EdgeInsets.fromLTRB(
                        side,
                        12,
                        side,
                        math.max(bottom + 8, 16),
                      ),
                      child: widget.footer,
                    ),
                  ),
                );

          var bar = hasBar ? _bar(context, side) : null;
          Widget? head;
          if (picture != null) {
            // The bar moves onto the picture.
            head = Stack(
              fit: split ? StackFit.expand : StackFit.loose,
              children: [
                KeyedSubtree(
                  key: _picture,
                  // The picture keeps what it writes on itself clear of the
                  // bar that lies over its top.
                  child: Builder(
                    builder: (context) {
                      final media = MediaQuery.of(context);
                      return MediaQuery(
                        data: media.copyWith(
                          padding: media.padding.copyWith(
                            top:
                                (underStatusBar ? safe.top : 0) +
                                (hasBar ? MilaSizes.touch : 0),
                          ),
                        ),
                        child: picture,
                      );
                    },
                  ),
                ),
                if (hasBar)
                  Positioned(
                    left: 0,
                    right: 0,
                    top: 0,
                    child: Theme(
                      data: photoTheme(),
                      child: SafeArea(
                        bottom: false,
                        child: Builder(
                          builder: (context) => _bar(context, side),
                        ),
                      ),
                    ),
                  ),
              ],
            );
            bar = null;
          }

          final offline = notice == null
              ? null
              : MilaNotice(message: notice, icon: MilaIcons.offline);
          final pinned = !split && footerFixed && actions != null
              ? ConstrainedBox(
                  constraints: BoxConstraints(maxHeight: height * 0.6),
                  child: SingleChildScrollView(
                    primary: false,
                    reverse: true,
                    child: actions,
                  ),
                )
              : null;
          final content = _body(
            context,
            side: side,
            bottom: bottom,
            top: bar == null && barFixed && head == null ? 20 : 0,
            footerBelow: actions != null,
            before: [if (!split && !barFixed) ?bar, if (!split) ?head],
            after: [if (!split && !footerFixed) ?actions],
          );

          if (split && picture != null) {
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                ?offline,
                SizedBox(height: upper, child: head),
                SizedBox(height: table!.height),
                Expanded(child: content),
                if (actions != null)
                  ConstrainedBox(
                    constraints: BoxConstraints(maxHeight: lower * 0.7),
                    child: SingleChildScrollView(
                      primary: false,
                      reverse: true,
                      child: actions,
                    ),
                  ),
              ],
            );
          }
          if (split) {
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                SizedBox(
                  height: upper,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      ?offline,
                      ?bar,
                      Expanded(child: content),
                    ],
                  ),
                ),
                SizedBox(height: table!.height),
                Expanded(
                  child: Align(
                    alignment: Alignment.bottomCenter,
                    child: SingleChildScrollView(
                      primary: false,
                      reverse: true,
                      child: actions,
                    ),
                  ),
                ),
              ],
            );
          }
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              ?offline,
              if (barFixed) ?bar,
              Expanded(child: content),
              ?pinned,
            ],
          );
        },
      ),
    );

    if (picture == null || table != null) return page;
    return CollapsingHeader(
      pictureExtent: _pictureExtent,
      title: widget.title,
      onBack: widget.onBack,
      backLabel: widget.backLabel,
      trailing: widget.trailing,
      child: page,
    );
  }

  Widget _body(
    BuildContext context, {
    required double side,
    required double bottom,
    required double top,
    required bool footerBelow,
    required List<Widget> before,
    required List<Widget> after,
  }) {
    final colors = context.colors;
    var content = widget.body;
    if (widget.padded) {
      content = Padding(
        padding: EdgeInsets.symmetric(horizontal: side),
        child: content,
      );
    }
    content = KeyedSubtree(key: _scroller, child: _column(content));
    if (!widget.scroll) return content;

    final refresh = widget.onRefresh;
    final Widget scroller = SingleChildScrollView(
      controller: widget.controller,
      // Keeps the offset when the layout around it changes.
      key: const PageStorageKey<String>('page body'),
      physics: refresh == null ? null : const AlwaysScrollableScrollPhysics(),
      padding: EdgeInsets.only(top: top, bottom: footerBelow ? 8 : bottom + 24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [...before, content, ...after],
      ),
    );
    if (refresh == null) return scroller;
    return RefreshIndicator(
      onRefresh: refresh,
      color: colors.ink,
      backgroundColor: colors.paper,
      elevation: 0,
      child: scroller,
    );
  }

  Widget _bar(BuildContext context, double side) {
    final colors = context.colors;
    return _column(
      Padding(
        // The back arrow lines up with the text below it.
        padding: EdgeInsets.fromLTRB(side - 14, 4, side - 10, 4),
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: MilaSizes.touch),
          child: Row(
            children: [
              if (widget.onBack != null)
                IconButton(
                  onPressed: widget.onBack,
                  tooltip: widget.backLabel,
                  icon: MilaIcon(MilaIcons.back, size: 24, color: colors.ink),
                ),
              // Wraps onto a second line when large text leaves no room.
              Expanded(
                child: Wrap(
                  alignment: WrapAlignment.end,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    if (widget.stepLabel case final text?)
                      Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 10),
                        child: Text(
                          text,
                          style: context.type.label.copyWith(
                            color: colors.ink2,
                          ),
                        ),
                      ),
                    ?widget.trailing,
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  static Widget _column(Widget child) => ContentColumn(child: child);
}
