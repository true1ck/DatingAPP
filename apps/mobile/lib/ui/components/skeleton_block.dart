import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:mila/ui/tokens/context.dart';
import 'package:mila/ui/tokens/motion.dart';

/// A still block in the shape of content that is on its way. It appears only
/// if the wait passes 150 ms.
class SkeletonBlock extends StatefulWidget {
  const new({
    this.width,
    this.height,
    this.aspectRatio,
    this.radius = 0,
    super.key,
  });

  /// Null fills the width.
  final double? width;
  final double? height;
  final double? aspectRatio;
  final double radius;

  @override
  State<SkeletonBlock> createState() => _SkeletonBlockState();
}

class _SkeletonBlockState extends State<SkeletonBlock> {
  Timer? _delay;
  bool _shown = false;

  @override
  void initState() {
    super.initState();
    _delay = Timer(
      MilaMotion.skeletonDelay,
      () => setState(() => _shown = true),
    );
  }

  @override
  void dispose() {
    _delay?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    Widget block = AnimatedOpacity(
      opacity: _shown ? 1 : 0,
      duration: MilaMotion.of(context, MilaMotion.fade),
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: context.colors.soft,
          borderRadius: BorderRadius.circular(widget.radius),
        ),
        child: const SizedBox.expand(),
      ),
    );
    if (widget.aspectRatio case final ratio?) {
      block = AspectRatio(aspectRatio: ratio, child: block);
    }
    return ExcludeSemantics(
      child: SizedBox(
        width: widget.width ?? double.infinity,
        height: widget.height,
        child: block,
      ),
    );
  }
}

/// Placeholder lines for a list that is loading.
class SkeletonRows extends StatelessWidget {
  const new({required this.semanticLabel, this.count = 4, super.key});

  /// For example "Loading".
  final String semanticLabel;
  final int count;

  @override
  Widget build(BuildContext context) => Semantics(
    label: semanticLabel,
    container: true,
    child: Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        for (var i = 0; i < count; i++)
          const Padding(
            padding: EdgeInsets.symmetric(vertical: 10),
            child: Row(
              children: [
                SkeletonBlock(width: 48, height: 56, radius: 4),
                SizedBox(width: 14),
                Expanded(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      SkeletonBlock(width: 160, height: 14, radius: 3),
                      SizedBox(height: 8),
                      SkeletonBlock(height: 12, radius: 3),
                    ],
                  ),
                ),
              ],
            ),
          ),
      ],
    ),
  );
}
