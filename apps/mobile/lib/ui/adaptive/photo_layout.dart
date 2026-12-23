import 'dart:math' as math;

import 'package:flutter/widgets.dart';
import 'package:mila/ui/adaptive/window.dart';
import 'package:mila/ui/tokens/palette.g.dart';
import 'package:mila/ui/tokens/shape.dart';

/// A full screen with a picture and words.
///
/// * Upright: the picture fills the screen, words sit on it at the bottom.
/// * Landscape or unfolded: picture on the left, words on the right.
/// * Tabletop: picture on the upper half, words on the lower.
///
/// It must fill the window, so that the hinge is where the window says it is.
class AdaptivePhotoLayout extends StatefulWidget {
  const new({
    required this.media,
    required this.content,
    this.header,
    this.contentPadding = 24,
    this.headerPadding,
    super.key,
  });

  /// The picture. Fills whatever it is given.
  final Widget media;

  /// Words and controls. Scrolls when it does not fit.
  final Widget content;

  /// Laid over the top of the picture, inside the safe area.
  final Widget? header;
  final double contentPadding;

  /// Side padding of [header], when it differs from the words'.
  final double? headerPadding;

  @override
  State<AdaptivePhotoLayout> createState() => _AdaptivePhotoLayoutState();
}

class _AdaptivePhotoLayoutState extends State<AdaptivePhotoLayout> {
  // The same widgets in every arrangement, so that folding or turning the
  // phone keeps their state.
  final GlobalKey _media = GlobalKey(debugLabel: 'picture');
  final GlobalKey _header = GlobalKey(debugLabel: 'picture header');
  final GlobalKey _content = GlobalKey(debugLabel: 'words');

  double get contentPadding => widget.contentPadding;
  double? get headerPadding => widget.headerPadding;
  Widget get media => KeyedSubtree(key: _media, child: widget.media);
  Widget get content => KeyedSubtree(key: _content, child: widget.content);
  Widget? get header => widget.header == null
      ? null
      : KeyedSubtree(key: _header, child: widget.header!);

  @override
  Widget build(BuildContext context) {
    final window = MilaWindow.of(context);
    final size = window.size;
    if (window.tabletop) return _tabletop(context, window);
    if (window.sideBySide) return _sideBySide(context, window);

    final padding = MediaQuery.paddingOf(context);
    final side = window.width == WidthClass.small ? 16.0 : contentPadding;
    return Stack(
      fit: StackFit.expand,
      children: [
        media,
        Column(
          children: [
            if (header case final top?)
              SafeArea(
                bottom: false,
                child: _column(
                  Padding(padding: _sides(headerPadding ?? side), child: top),
                ),
              )
            else
              SizedBox(height: padding.top),
            Expanded(
              child: Align(
                alignment: Alignment.bottomCenter,
                child: SingleChildScrollView(
                  reverse: true,
                  primary: false,
                  // The shade travels with the words, however tall.
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      SizedBox(
                        height: math.min(120, size.height * 0.14),
                        child: const DecoratedBox(
                          decoration: BoxDecoration(gradient: MilaScrim.lead),
                        ),
                      ),
                      DecoratedBox(
                        decoration: BoxDecoration(gradient: MilaScrim.words),
                        child: Padding(
                          padding: EdgeInsets.fromLTRB(
                            side,
                            0,
                            side,
                            padding.bottom + 24,
                          ),
                          child: _column(content),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ],
        ),
      ],
    );
  }

  Widget _tabletop(BuildContext context, MilaWindow window) {
    final hinge = window.hinge!.bounds;
    final top = Rect.fromLTWH(0, 0, window.size.width, hinge.top);
    final bottom = Rect.fromLTRB(
      0,
      hinge.bottom,
      window.size.width,
      window.size.height,
    );
    return ColoredBox(
      color: MilaPalette.photo.paper,
      child: Column(
        children: [
          SizedBox(
            height: top.height,
            child: MilaSubWindow(rect: top, child: _picture()),
          ),
          SizedBox(height: hinge.height),
          Expanded(
            child: MilaSubWindow(rect: bottom, child: _panel()),
          ),
        ],
      ),
    );
  }

  Widget _sideBySide(BuildContext context, MilaWindow window) {
    final left = window.leftExtent;
    final gap = window.gapExtent;
    final size = window.size;
    return ColoredBox(
      color: MilaPalette.photo.paper,
      child: Row(
        children: [
          SizedBox(
            width: left,
            child: MilaSubWindow(
              rect: Rect.fromLTWH(0, 0, left, size.height),
              child: _picture(),
            ),
          ),
          if (gap > 0) SizedBox(width: gap),
          Expanded(
            child: MilaSubWindow(
              rect: Rect.fromLTRB(left + gap, 0, size.width, size.height),
              child: _panel(),
            ),
          ),
        ],
      ),
    );
  }

  Widget _picture() => Stack(
    fit: StackFit.expand,
    children: [
      media,
      if (header case final top?)
        Align(
          alignment: Alignment.topCenter,
          child: SafeArea(
            bottom: false,
            child: Padding(
              padding: _sides(headerPadding ?? contentPadding),
              child: top,
            ),
          ),
        ),
    ],
  );

  Widget _panel() => Builder(
    builder: (context) {
      final short = MilaWindow.of(context).short;
      return SafeArea(
        child: Center(
          child: SingleChildScrollView(
            primary: false,
            padding: EdgeInsets.symmetric(
              horizontal: contentPadding,
              vertical: short ? 16 : contentPadding,
            ),
            child: _column(content),
          ),
        ),
      );
    },
  );

  static EdgeInsets _sides(double side) =>
      EdgeInsets.symmetric(horizontal: side);

  static Widget _column(Widget child) => Center(
    heightFactor: 1,
    child: ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: MilaSizes.content),
      child: SizedBox(width: double.infinity, child: child),
    ),
  );
}
