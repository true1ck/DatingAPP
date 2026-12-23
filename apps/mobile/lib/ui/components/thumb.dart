import 'package:flutter/widgets.dart';
import 'package:mila/ui/components/photo_image.dart';
import 'package:mila/ui/tokens/shape.dart';

/// A small picture of a person: 4 px corners, grey and faded for past or
/// passed people.
class MilaThumb extends StatelessWidget {
  const new({
    required this.image,
    this.size = 48,
    this.height,
    this.muted = false,
    this.circle = false,
    this.initial,
    this.semanticLabel,
    super.key,
  });

  final ImageProvider? image;

  /// Width.
  final double size;

  /// Defaults to a portrait ratio, or [size] when [circle].
  final double? height;
  final bool muted;
  final bool circle;
  final String? initial;
  final String? semanticLabel;

  static const ColorFilter _grey = ColorFilter.matrix(<double>[
    0.2126, 0.7152, 0.0722, 0, 0, //
    0.2126, 0.7152, 0.0722, 0, 0, //
    0.2126, 0.7152, 0.0722, 0, 0, //
    0, 0, 0, 1, 0, //
  ]);

  @override
  Widget build(BuildContext context) {
    Widget picture = MilaImage(
      image: image,
      initial: initial,
      semanticLabel: semanticLabel,
    );
    if (muted) {
      picture = Opacity(
        opacity: 0.6,
        alwaysIncludeSemantics: true,
        child: ColorFiltered(colorFilter: _grey, child: picture),
      );
    }
    return SizedBox(
      width: size,
      height: height ?? (circle ? size : size * 7 / 6),
      child: circle
          ? ClipOval(child: picture)
          : ClipRRect(borderRadius: MilaBorders.thumb, child: picture),
    );
  }
}
