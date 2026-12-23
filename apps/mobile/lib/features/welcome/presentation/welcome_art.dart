import 'dart:math' as math;

import 'package:flutter/widgets.dart';
import 'package:mila/ui/mila_ui.dart';

/// Two rings and where they meet. Drawn rather than photographed: the app
/// shows no pictures of people who are not on it.
class WelcomeArt extends StatelessWidget {
  const new({super.key});

  @override
  Widget build(BuildContext context) => ExcludeSemantics(
    child: CustomPaint(painter: _Rings(context.colors), size: Size.infinite),
  );
}

class _Rings extends CustomPainter {
  const new(this.colors);

  final MilaColors colors;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.drawRect(Offset.zero & size, Paint()..color = colors.paper);
    // High on a tall screen, centred on a wide one.
    final centre = Offset(
      size.width / 2,
      size.height * (size.height > size.width ? 0.36 : 0.45),
    );
    final radius = math.min(size.width * 0.34, size.height * 0.22);
    final gap = radius * 0.62;
    final left = Rect.fromCircle(
      center: centre.translate(-gap, 0),
      radius: radius,
    );
    final right = Rect.fromCircle(
      center: centre.translate(gap, 0),
      radius: radius,
    );
    final shared = Path.combine(
      PathOperation.intersect,
      Path()..addOval(left),
      Path()..addOval(right),
    );
    canvas.drawPath(shared, Paint()..color = colors.accent);
    final ring = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.25
      ..color = colors.ink.withValues(alpha: 0.75);
    canvas
      ..drawOval(left, ring)
      ..drawOval(right, ring);
  }

  @override
  bool shouldRepaint(_Rings old) => old.colors != colors;
}
