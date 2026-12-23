import 'dart:math' as math;

import 'package:flutter/widgets.dart';
import 'package:mila/ui/adaptive/window.dart';
import 'package:mila/ui/components/full_bleed_photo.dart';
import 'package:mila/ui/components/rise.dart';
import 'package:mila/ui/tokens/context.dart';
import 'package:mila/ui/tokens/palette.g.dart';

@immutable
class RevealPerson {
  const new({
    required this.name,
    required this.image,
    required this.semanticLabel,
  });

  final String name;
  final ImageProvider? image;
  final String semanticLabel;
}

/// The Thursday reveal: two offset photos with the names in serif italic. They
/// rise in turn unless motion is reduced.
class RevealSpread extends StatelessWidget {
  const new({required this.intros, this.maxHeight = 380, super.key});

  /// The first two are shown.
  final List<RevealPerson> intros;
  final double maxHeight;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      // Shape of the prototype: 342 wide, 310 tall.
      // In a short window the names must still be seen under the heading.
      final window = MilaWindow.of(context);
      final limit = math.min(
        math.min(constraints.maxHeight, maxHeight),
        window.short
            ? math.max(150, window.size.height * 0.42)
            : math.max(220, window.size.height * 0.6),
      );
      final width = math
          .min(math.min(constraints.maxWidth, 420), limit * 342 / 310)
          .toDouble();
      final unit = width / 342;
      final people = intros.take(2).toList();
      if (people.isEmpty) return const SizedBox.shrink();

      Widget card(int i, double cardWidth, double cardHeight) => Rise(
        index: i + 1,
        child: ClipRRect(
          borderRadius: BorderRadius.circular(2),
          child: SizedBox(
            width: cardWidth,
            height: cardHeight,
            child: FullBleedPhoto(
              image: people[i].image,
              scrim: true,
              scrimFraction: 0.4,
              semanticLabel: people[i].semanticLabel,
              initial: people[i].name,
              child: Align(
                alignment: AlignmentDirectional.bottomStart,
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(12, 8, 12, 10),
                  child: Text(
                    people[i].name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    textScaler: MediaQuery.textScalerOf(context)
                        .clamp(maxScaleFactor: 1.3),
                    style: context.type.wordmark.copyWith(
                      fontSize: math.max(18, 24 * unit),
                      color: MilaPalette.photo.ink,
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      );

      if (people.length == 1) {
        return Center(heightFactor: 1, child: card(0, 232 * unit, 310 * unit));
      }
      return Center(
        heightFactor: 1,
        child: SizedBox(
          width: width,
          height: 310 * unit,
          child: Stack(
            children: [
              Positioned(
                left: 0,
                top: 0,
                child: card(0, 200 * unit, 268 * unit),
              ),
              Positioned(
                right: 0,
                top: 110 * unit,
                child: card(1, 150 * unit, 200 * unit),
              ),
            ],
          ),
        ),
      );
    },
  );
}
