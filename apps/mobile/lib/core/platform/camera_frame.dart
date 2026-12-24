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
            child: AspectRatio(aspectRatio: 3 / 4, child: preview),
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
