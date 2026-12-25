import 'package:material_ui/material_ui.dart';

/// The camera dialog: a name, the live picture and the two buttons.
///
/// The picture gives up room, so that the buttons are on screen with it on a
/// phone held sideways, where scrolling to them would lose sight of the face.
class CameraFrame extends StatelessWidget {
  const new({
    required this.title,
    required this.preview,
    required this.actions,
    super.key,
  });

  final String title;
  final Widget preview;
  final List<Widget> actions;

  @override
  Widget build(BuildContext context) => Dialog(
    clipBehavior: Clip.antiAlias,
    insetPadding: const EdgeInsets.symmetric(horizontal: 40, vertical: 8),
    child: ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 420),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
            child: Text(title, style: Theme.of(context).textTheme.titleMedium),
          ),
          Flexible(
            child: AspectRatio(
              aspectRatio: 3 / 4,
              child: Stack(
                fit: StackFit.expand,
                children: [
                  preview,
                  // Where the face goes: the instructions picture this oval.
                  const IgnorePointer(
                    child: CustomPaint(
                      key: ValueKey('face-guide'),
                      painter: _FaceGuide(),
                    ),
                  ),
                ],
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
            child: Wrap(
              spacing: 12,
              runSpacing: 8,
              alignment: WrapAlignment.center,
              children: actions,
            ),
          ),
        ],
      ),
    ),
  );
}

/// An oval over the live picture, light on a dark edge so that it shows against
/// any room.
class _FaceGuide extends CustomPainter {
  const new();

  @override
  void paint(Canvas canvas, Size size) {
    final oval = Rect.fromCenter(
      center: size.center(Offset.zero),
      width: size.width * 0.68,
      height: size.height * 0.72,
    );
    for (final (color, width) in [(Colors.black45, 5.0), (Colors.white, 2.5)]) {
      canvas.drawOval(
        oval,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = width
          ..color = color,
      );
    }
  }

  @override
  bool shouldRepaint(_FaceGuide old) => false;
}
