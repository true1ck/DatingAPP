import 'dart:ui';

import 'package:flutter/widgets.dart';
import 'package:mila/ui/components/photo_image.dart';
import 'package:mila/ui/theme.dart';
import 'package:mila/ui/tokens/palette.g.dart';
import 'package:mila/ui/tokens/shape.dart';

/// A photograph edge to edge: no radius, optionally shaded so that type on it
/// stays readable.
class FullBleedPhoto extends StatelessWidget {
  const new({
    required this.image,
    this.height,
    this.aspectRatio,
    this.scrim = false,
    this.topScrim = false,
    this.scrimFraction = 0.62,
    this.blurred = false,
    this.semanticLabel,
    this.initial,
    this.retryLabel,
    this.alignment = milaPhotoAlignment,
    this.child,
    super.key,
  });

  final ImageProvider? image;

  /// Fixed height. Without it and [aspectRatio] the photo fills its parent.
  final double? height;
  final double? aspectRatio;

  /// Shade the lower part, for type at the bottom.
  final bool scrim;

  /// Shade the top, for status text and back buttons.
  final bool topScrim;

  /// How much of the height the lower shade covers.
  final double scrimFraction;
  final bool blurred;
  final String? semanticLabel;
  final String? initial;
  final String? retryLabel;
  final AlignmentGeometry alignment;

  /// Laid over the photo and shading, filling it.
  final Widget? child;

  @override
  Widget build(BuildContext context) {
    Widget picture = MilaImage(
      image: image,
      semanticLabel: semanticLabel,
      initial: initial,
      retryLabel: retryLabel,
      alignment: alignment,
    );
    if (blurred) {
      picture = ClipRect(
        child: ImageFiltered(
          imageFilter: ImageFilter.blur(sigmaX: 24, sigmaY: 24),
          child: picture,
        ),
      );
    }
    final solid = MediaQuery.paddingOf(context).top + MilaScrim.topSolid;
    Widget result = Stack(
      fit: StackFit.expand,
      children: [
        picture,
        if (scrim)
          Align(
            alignment: Alignment.bottomCenter,
            child: IgnorePointer(
              child: FractionallySizedBox(
                heightFactor: scrimFraction,
                widthFactor: 1,
                child: const DecoratedBox(
                  decoration: BoxDecoration(gradient: MilaScrim.photoBottom),
                ),
              ),
            ),
          ),
        if (topScrim)
          Align(
            alignment: Alignment.topCenter,
            child: IgnorePointer(
              child: SizedBox(
                height: solid + MilaScrim.topFade,
                width: double.infinity,
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    gradient: MilaScrim.top(
                      solid / (solid + MilaScrim.topFade),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ?child,
      ],
    );
    if (aspectRatio case final ratio?) {
      result = AspectRatio(aspectRatio: ratio, child: result);
    }
    if (height case final fixed?) {
      result = SizedBox(height: fixed, width: double.infinity, child: result);
    }
    if (topScrim) {
      // Light status bar icons while this photo is under them.
      result = AnnotatedRegion(
        value: milaOverlayStyle(MilaPalette.photo),
        child: result,
      );
    }
    return result;
  }
}
