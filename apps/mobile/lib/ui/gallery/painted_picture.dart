import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/painting.dart';
import 'package:mila/ui/tokens/palette.g.dart';

/// Placeholder art for the gallery, drawn on the device: a soft wash with a
/// head-and-shoulders shape, so no picture of a person ships with the app.
@immutable
class PaintedPicture extends ImageProvider<PaintedPicture> {
  const new({this.seed = 0, this.figure = true});

  final int seed;
  final bool figure;

  static const int _width = 400;
  static const int _height = 500;

  @override
  Future<PaintedPicture> obtainKey(ImageConfiguration configuration) =>
      SynchronousFuture(this);

  @override
  ImageStreamCompleter loadImage(
    PaintedPicture key,
    ImageDecoderCallback decode,
  ) => OneFrameImageStreamCompleter(
    SynchronousFuture(ImageInfo(image: key._draw())),
  );

  ui.Image _draw() {
    final recorder = ui.PictureRecorder();
    final canvas = Canvas(recorder);
    const bounds = Rect.fromLTWH(0, 0, 400, 500);
    const palette = MilaPalette.light;
    final hues = [palette.accent, palette.accentText, palette.ink2];
    final top = Color.lerp(palette.soft, hues[seed % hues.length], 0.55)!;
    canvas.drawRect(
      bounds,
      Paint()
        ..shader = ui.Gradient.linear(bounds.topCenter, bounds.bottomCenter, [
          top,
          Color.lerp(top, palette.ink, 0.7)!,
        ]),
    );
    final light = Paint()
      ..color = palette.soft.withValues(alpha: 0.22)
      ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 12);
    canvas
      ..drawCircle(Offset(70.0 + seed * 23 % 90, 90), 34, light)
      ..drawCircle(Offset(320.0 - seed * 31 % 80, 150), 22, light);
    if (figure) {
      final shape = Paint()..color = palette.ink.withValues(alpha: 0.86);
      canvas
        ..drawOval(
          Rect.fromCenter(
            center: const Offset(200, 218),
            width: 150,
            height: 188,
          ),
          shape,
        )
        ..drawPath(
          Path()
            ..moveTo(36, 500)
            ..cubicTo(52, 390, 128, 342, 200, 342)
            ..cubicTo(272, 342, 348, 390, 364, 500)
            ..close(),
          shape,
        );
    }
    return recorder.endRecording().toImageSync(_width, _height);
  }

  @override
  bool operator ==(Object other) =>
      other is PaintedPicture && other.seed == seed && other.figure == figure;

  @override
  int get hashCode => Object.hash(seed, figure);
}
