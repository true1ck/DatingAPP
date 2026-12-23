import 'dart:math' as math;
import 'dart:ui' show DisplayFeature, DisplayFeatureState, DisplayFeatureType;

import 'package:flutter/widgets.dart';
import 'package:mila/ui/tokens/shape.dart';

/// Below 360 wide, below 600, below 840, and above.
enum WidthClass { small, compact, medium, expanded }

/// A fold or hinge that crosses the whole window.
@immutable
class Hinge {
  const new({required this.bounds, required this.halfOpened});

  /// In logical pixels of the window. A flat fold has no thickness.
  final Rect bounds;
  final bool halfOpened;

  /// Divides the window into left and right.
  bool get vertical => bounds.height > bounds.width;

  double get thickness => vertical ? bounds.width : bounds.height;

  /// Nothing may be drawn across a separating hinge.
  bool get separating => thickness > 0 || halfOpened;

  @override
  bool operator ==(Object other) =>
      other is Hinge &&
      other.bounds == bounds &&
      other.halfOpened == halfOpened;

  @override
  int get hashCode => Object.hash(bounds, halfOpened);
}

/// What the layout rules need to know about the space available. Layout
/// follows the window and the hinge, never the kind of device.
@immutable
class MilaWindow {
  const new({required this.size, this.hinge});

  factory fromData(MediaQueryData data) =>
      MilaWindow._of(data.size, data.displayFeatures);

  factory of(BuildContext context) => MilaWindow._of(
    MediaQuery.sizeOf(context),
    MediaQuery.displayFeaturesOf(context),
  );

  factory _of(Size size, List<DisplayFeature> features) {
    Hinge? hinge;
    for (final feature in features) {
      if (feature.type != DisplayFeatureType.fold &&
          feature.type != DisplayFeatureType.hinge) {
        continue;
      }
      final b = feature.bounds;
      final splitsLeftRight =
          b.top <= 0 &&
          b.bottom >= size.height &&
          b.left > 0 &&
          b.right < size.width;
      final splitsTopBottom =
          b.left <= 0 &&
          b.right >= size.width &&
          b.top > 0 &&
          b.bottom < size.height;
      if (splitsLeftRight || splitsTopBottom) {
        hinge = Hinge(
          bounds: b,
          halfOpened: feature.state == DisplayFeatureState.postureHalfOpened,
        );
        break;
      }
    }
    return MilaWindow(size: size, hinge: hinge);
  }

  final Size size;
  final Hinge? hinge;

  WidthClass get width => switch (size.width) {
    < 360 => WidthClass.small,
    < 600 => WidthClass.compact,
    < 840 => WidthClass.medium,
    _ => WidthClass.expanded,
  };

  /// A landscape phone or a flip cover screen: too little height to stack.
  bool get short => size.height < 480;

  /// Narrow or short enough for the smaller type and padding rules.
  bool get small => size.width < 360 || size.height < 640;

  /// Tabs move to the side when there is width to spare or height to save.
  bool get rail => width.index >= WidthClass.medium.index || short;

  /// List and detail side by side: a wide window, or a book-style fold with
  /// room for a column on each side (also once a rail has taken its share).
  bool get twoPane {
    if (width == WidthClass.expanded) return true;
    final h = hinge;
    return h != null &&
        h.vertical &&
        h.bounds.left >= MilaSizes.pane &&
        size.width - h.bounds.right >= MilaSizes.pane;
  }

  /// Folded half open on a table (or two screens one above the other):
  /// picture above, words and controls below.
  bool get tabletop {
    final h = hinge;
    return h != null && !h.vertical && h.separating;
  }

  /// Picture on the left, words on the right.
  bool get sideBySide => twoPane || (short && size.width >= 560);

  /// Width of the left side when [sideBySide]: up to the fold, else half.
  double get leftExtent {
    final h = hinge;
    return h != null && h.vertical ? h.bounds.left : size.width / 2;
  }

  /// Width of the strip a hinge with real width takes, else zero.
  double get gapExtent {
    final h = hinge;
    return h != null && h.vertical ? h.bounds.width : 0;
  }

  @override
  bool operator ==(Object other) =>
      other is MilaWindow && other.size == size && other.hinge == hinge;

  @override
  int get hashCode => Object.hash(size, hinge);
}

/// Tells [child] that its window is only [rect] of the surrounding one, so
/// that rules about width, hinge and safe areas apply to the space it has.
class MilaSubWindow extends StatelessWidget {
  const new({required this.rect, required this.child, super.key});

  /// In the coordinates of the surrounding window.
  final Rect rect;
  final Widget child;

  static MediaQueryData dataFor(MediaQueryData outer, Rect rect) {
    final bounded = Rect.fromLTRB(
      math.max(0, rect.left),
      math.max(0, rect.top),
      math.min(outer.size.width, rect.right),
      math.min(outer.size.height, rect.bottom),
    );
    final inner = outer.removeDisplayFeatures(bounded);
    return inner.copyWith(
      size: bounded.size,
      displayFeatures: [
        for (final feature in inner.displayFeatures)
          DisplayFeature(
            bounds: feature.bounds.shift(-bounded.topLeft),
            type: feature.type,
            state: feature.state,
          ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) =>
      MediaQuery(data: dataFor(MediaQuery.of(context), rect), child: child);
}

/// Centres a column of at most [maxWidth] in the space available.
class ContentColumn extends StatelessWidget {
  const new({
    required this.child,
    this.maxWidth = MilaSizes.content,
    this.alignment = Alignment.topCenter,
    super.key,
  });

  final Widget child;
  final double maxWidth;
  final AlignmentGeometry alignment;

  @override
  Widget build(BuildContext context) => Align(
    alignment: alignment,
    heightFactor: 1,
    child: ConstrainedBox(
      constraints: BoxConstraints(maxWidth: maxWidth),
      child: SizedBox(width: double.infinity, child: child),
    ),
  );
}
