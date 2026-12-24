import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:mila/ui/components/icons.dart';
import 'package:mila/ui/components/pressable.dart';
import 'package:mila/ui/tokens/context.dart';
import 'package:mila/ui/tokens/motion.dart';
import 'package:mila/ui/tokens/type.dart';

/// Where faces tend to be: crops keep the upper centre.
const Alignment milaPhotoAlignment = Alignment(0, -0.5);

/// A picture with the app's loading and failure states. Fills its parent.
///
/// While loading it is a quiet block. If it cannot be shown it becomes a tile
/// with the person's initial; tapping the tile tries again when [retryLabel]
/// is given.
class MilaImage extends StatefulWidget {
  const new({
    required this.image,
    this.semanticLabel,
    this.initial,
    this.retryLabel,
    this.alignment = milaPhotoAlignment,
    this.fit = BoxFit.cover,
    super.key,
  });

  /// Null shows the initial tile.
  final ImageProvider? image;
  final String? semanticLabel;
  final String? initial;
  final String? retryLabel;
  final AlignmentGeometry alignment;
  final BoxFit fit;

  @override
  State<MilaImage> createState() => _MilaImageState();
}

class _MilaImageState extends State<MilaImage> {
  int _attempt = 0;

  void _retry() {
    unawaited(widget.image!.evict());
    setState(() => _attempt++);
  }

  @override
  Widget build(BuildContext context) {
    final image = widget.image;
    if (image == null) {
      return _InitialTile(
        initial: widget.initial,
        semanticLabel: widget.semanticLabel,
      );
    }
    final soft = context.colors.soft;
    return Image(
      key: ValueKey(_attempt),
      image: image,
      fit: widget.fit,
      alignment: widget.alignment,
      width: double.infinity,
      height: double.infinity,
      gaplessPlayback: true,
      semanticLabel: widget.semanticLabel,
      excludeFromSemantics: widget.semanticLabel == null,
      frameBuilder: (context, child, frame, wasSynchronouslyLoaded) {
        if (wasSynchronouslyLoaded) return child;
        return ColoredBox(
          color: soft,
          child: AnimatedOpacity(
            opacity: frame == null ? 0 : 1,
            duration: MilaMotion.of(context, MilaMotion.fade),
            child: child,
          ),
        );
      },
      errorBuilder: (context, error, stack) => _InitialTile(
        initial: widget.initial,
        semanticLabel: widget.semanticLabel,
        retryLabel: widget.retryLabel,
        onRetry: widget.retryLabel == null ? null : _retry,
      ),
    );
  }
}

class _InitialTile extends StatelessWidget {
  const new({this.initial, this.semanticLabel, this.retryLabel, this.onRetry});

  final String? initial;
  final String? semanticLabel;
  final String? retryLabel;
  final VoidCallback? onRetry;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    Widget tile = ColoredBox(
      color: colors.soft,
      child: LayoutBuilder(
        builder: (context, constraints) {
          final side = constraints.biggest.shortestSide;
          final size = side.isFinite ? side : 96.0;
          return Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              if (initial case final letter? when letter.isNotEmpty)
                Text(
                  letter.characters.first,
                  textScaler: TextScaler.noScaling,
                  style: MilaType.numeral.copyWith(
                    fontSize: (size * 0.42).clamp(16, 120),
                    color: colors.ink2,
                  ),
                ),
              if (onRetry != null && size >= 72)
                Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: MilaIcon(MilaIcons.refresh, color: colors.ink2),
                ),
            ],
          );
        },
      ),
    );
    final retry = onRetry;
    if (retry != null) {
      tile = MergeSemantics(
        child: Semantics(
          button: true,
          label: [?semanticLabel, ?retryLabel].join(', '),
          child: Pressable(
            onTap: retry,
            child: ExcludeSemantics(child: tile),
          ),
        ),
      );
    } else if (semanticLabel != null) {
      tile = Semantics(
        image: true,
        label: semanticLabel,
        excludeSemantics: true,
        child: tile,
      );
    } else {
      tile = ExcludeSemantics(child: tile);
    }
    return SizedBox.expand(child: tile);
  }
}
