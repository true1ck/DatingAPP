import 'dart:math' as math;

import 'package:flutter/widgets.dart';
import 'package:mila/ui/adaptive/window.dart';
import 'package:mila/ui/tokens/context.dart';
import 'package:mila/ui/tokens/shape.dart';

/// A list with its detail: side by side on a tablet or an unfolded book-style
/// fold, one at a time otherwise. Both keep their scroll position and typed
/// text when the window changes.
class ListDetail extends StatefulWidget {
  const new({
    required this.list,
    required this.placeholder,
    this.detail,
    super.key,
  });

  final Widget list;

  /// The open item, or null when only the list is showing.
  final Widget? detail;

  /// Shown beside the list in two panes while nothing is open.
  final Widget placeholder;

  @override
  State<ListDetail> createState() => _ListDetailState();
}

class _ListDetailState extends State<ListDetail> {
  final GlobalKey _list = GlobalKey(debugLabel: 'list pane');
  final GlobalKey _detail = GlobalKey(debugLabel: 'detail pane');

  @override
  Widget build(BuildContext context) {
    final window = MilaWindow.of(context);
    final detail = widget.detail;
    final list = KeyedSubtree(key: _list, child: widget.list);
    final open = detail == null
        ? null
        : KeyedSubtree(key: _detail, child: detail);
    final size = window.size;

    if (!window.twoPane) {
      // The list stays alive, out of sight, behind an open detail.
      return Stack(
        fit: StackFit.expand,
        children: [
          Offstage(
            offstage: open != null,
            child: TickerMode(enabled: open == null, child: list),
          ),
          ?open,
        ],
      );
    }

    final hinge = window.hinge;
    final vertical = hinge != null && hinge.vertical ? hinge : null;
    final listWidth =
        vertical?.bounds.left ?? (size.width * 0.36).clamp(360.0, 420.0);
    final gap = vertical?.bounds.width ?? 0.0;
    // A hinge with width already separates; otherwise draw a hairline.
    final line = gap > 0 ? 0.0 : MilaSizes.line;
    final detailLeft = listWidth + gap + line;
    final room = size.width - detailLeft;
    // On a plain large window the detail stays readable; after a fold it
    // takes the whole second screen.
    final detailWidth = vertical == null
        ? math.min(room, MilaSizes.detail)
        : room;
    final detailStart = detailLeft + (room - detailWidth) / 2;

    return ColoredBox(
      color: context.colors.paper,
      child: Row(
        children: [
          SizedBox(
            width: listWidth,
            child: MilaSubWindow(
              rect: Rect.fromLTWH(0, 0, listWidth, size.height),
              child: list,
            ),
          ),
          if (gap > 0) SizedBox(width: gap),
          if (line > 0)
            SizedBox(
              width: line,
              height: double.infinity,
              child: ColoredBox(color: context.colors.hairline),
            ),
          Expanded(
            child: Center(
              child: SizedBox(
                width: detailWidth,
                child: MilaSubWindow(
                  rect: Rect.fromLTWH(detailStart, 0, detailWidth, size.height),
                  child: open ?? widget.placeholder,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
