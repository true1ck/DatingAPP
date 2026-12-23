import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

/// The brand artwork: two cups on a cafe table at dusk. A drawing, because the
/// app shows no pictures of people who are not on it.
class WelcomeArt extends StatelessWidget {
  const new({super.key});

  /// Width over height of the drawing, and how far down it the cups are.
  static const double _ratio = 1440 / 2400;
  static const double _cups = .53;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) {
      // Large enough to cover the width and the height it is given.
      final height = math.max(box.maxHeight, box.maxWidth / _ratio);
      // Upright, the words lie over the lower half, so the cups are lifted
      // clear of them. What that uncovers at the bottom is under their shade.
      final upright = box.maxHeight > box.maxWidth;
      final cupsAt = box.maxHeight * (upright ? .4 : .55);
      final lift = math.max<double>(0, height * _cups - cupsAt);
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
