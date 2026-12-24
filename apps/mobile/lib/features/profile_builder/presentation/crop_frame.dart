/// The 4:5 window onto a picture: drag to move it, pinch or scroll to zoom.
library;

import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:mila/features/profile_builder/application/photo_prep.dart';

/// What the frame shows, for the screen to read when the picture is used.
final class CropWindow {
  /// Set by the frame each time it is laid out.
  Size _frame = Size.zero;
  double _base = 1;

  /// The picture the frame was placed on.
  Uint8List? _placed;
  final transform = TransformationController();

  /// The part in view, or null before the first frame.
  CropPart? read(Uint8List bytes) {
    if (_frame.isEmpty) return null;
    final matrix = transform.value;
    // Screen points for each pixel of the picture, as shown now.
    final scale = matrix.getMaxScaleOnAxis() * _base;
    final shift = matrix.getTranslation();
    return (
      bytes: bytes,
      left: -shift.x / scale,
      top: -shift.y / scale,
      width: _frame.width / scale,
      height: _frame.height / scale,
    );
  }

  void dispose() => transform.dispose();
}

class CropFrame extends StatefulWidget {
  const new({
    required this.bytes,
    required this.imageSize,
    required this.window,
    required this.semanticLabel,
    super.key,
  });

  final Uint8List bytes;

  /// In pixels.
  final Size imageSize;
  final CropWindow window;
  final String semanticLabel;

  @override
  State<CropFrame> createState() => _CropFrameState();
}

class _CropFrameState extends State<CropFrame> {
  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      final width = math.min(
        constraints.maxWidth,
        constraints.maxHeight * 4 / 5,
      );
      final frame = Size(width, width * 5 / 4);
      final image = widget.imageSize;
      // The smallest size at which the picture covers the frame.
      final base = math.max(
        frame.width / image.width,
        frame.height / image.height,
      );
      final child = image * base;
      final window = widget.window;
      if (!identical(widget.bytes, window._placed) || window._frame.isEmpty) {
        window._placed = widget.bytes;
        // Centred, a little high: that is where faces are.
        window.transform.value = Matrix4.translationValues(
          -(child.width - frame.width) / 2,
          -(child.height - frame.height) / 4,
          0,
        );
      } else if (frame != window._frame) {
        // Folded or turned: the same part of the picture stays in view.
        final grown = frame.width / window._frame.width;
        final shift = window.transform.value.getTranslation();
        window.transform.value = window.transform.value.clone()
          ..setTranslationRaw(shift.x * grown, shift.y * grown, 0);
      }
      window
        .._frame = frame
        .._base = base;
      // Never so close that the result would look soft.
      final most = math.max(
        1,
        cropWidthOf(image.width.round(), image.height.round()) / minimumWidth,
      );
      return Center(
        child: SizedBox.fromSize(
          size: frame,
          child: Semantics(
            image: true,
            label: widget.semanticLabel,
            child: InteractiveViewer(
              transformationController: window.transform,
              constrained: false,
              minScale: 1,
              maxScale: most.toDouble(),
              child: SizedBox.fromSize(
                size: child,
                child: Image.memory(
                  widget.bytes,
                  fit: BoxFit.fill,
                  gaplessPlayback: true,
                  excludeFromSemantics: true,
                ),
              ),
            ),
          ),
        ),
      );
    },
  );
}
