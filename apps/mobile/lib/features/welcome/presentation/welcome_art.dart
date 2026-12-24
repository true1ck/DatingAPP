import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

/// The brand artwork: two cups on a cafe table at dusk. A drawing, because the
/// app shows no pictures of people who are not on it.
class WelcomeArt extends StatelessWidget {
  const new({required this.underWords, super.key});

  /// Whether the words lie over the lower half, rather than beside or below.
  final bool underWords;

  /// Width over height of the drawing, and how far down it the cups are.
  static const double _ratio = 1440 / 2400;
  static const double _cups = .53;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) {
      // Large enough to cover the width and the height it is given.
      final height = math.max(box.maxHeight, box.maxWidth / _ratio);
      // Where the words lie over the picture, upright, the cups are lifted
      // clear of them, and what that uncovers at the bottom is under their
      // shade. With the words beside or below, nothing may be uncovered.
      final upright = underWords && box.maxHeight > box.maxWidth;
      final cupsAt = box.maxHeight * (upright ? .4 : .55);
      var lift = math.max<double>(0, height * _cups - cupsAt);
      if (!underWords) lift = math.min(lift, height - box.maxHeight);
      return ClipRect(
        child: OverflowBox(
          alignment: Alignment.topCenter,
          minWidth: height * _ratio,
          maxWidth: height * _ratio,
          minHeight: height,
          maxHeight: height,
          child: Transform.translate(
            offset: Offset(0, -lift),
            child: Image.asset(
              'assets/brand/welcome.webp',
              fit: BoxFit.fill,
              excludeFromSemantics: true,
            ),
          ),
        ),
      );
    },
  );
}
