import 'dart:math' as math;

import 'package:flutter/widgets.dart';
import 'package:mila/ui/components/photo_image.dart';
import 'package:mila/ui/tokens/context.dart';
import 'package:mila/ui/tokens/palette.g.dart';

/// A venue or event picture. Without one, a black block with the name set in
/// the serif.
class PlacePhoto extends StatelessWidget {
  const new({
    required this.name,
    this.image,
    this.height = 190,
    this.radius = 3,
    this.retryLabel,
    super.key,
  });

  final String name;
  final ImageProvider? image;
  final double height;
  final double radius;
  final String? retryLabel;

  @override
  Widget build(BuildContext context) {
    const photo = MilaPalette.photo;
    final Widget content = image == null
        ? Semantics(
            label: name,
            image: true,
            excludeSemantics: true,
            child: DecoratedBox(
              decoration: BoxDecoration(
                color: photo.paper,
                border: Border.all(color: context.colors.hairline),
                borderRadius: BorderRadius.circular(radius),
              ),
              child: Padding(
                // Below any bar laid over the top of the block.
                padding: EdgeInsets.fromLTRB(
                  20,
                  math.max(20, MediaQuery.paddingOf(context).top + 4),
                  20,
                  20,
                ),
                child: Align(
                  alignment: AlignmentDirectional.bottomStart,
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    alignment: AlignmentDirectional.bottomStart,
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 280),
                      child: Text(
                        name,
                        style: context.type.title.copyWith(color: photo.ink),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          )
        : ClipRRect(
            borderRadius: BorderRadius.circular(radius),
            child: MilaImage(
              image: image,
              semanticLabel: name,
              retryLabel: retryLabel,
              alignment: Alignment.center,
            ),
          );
    return SizedBox(height: height, width: double.infinity, child: content);
  }
}
