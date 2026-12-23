import 'package:material_ui/material_ui.dart';
import 'package:mila/ui/adaptive/window.dart';
import 'package:mila/ui/components/icons.dart';
import 'package:mila/ui/theme.dart';
import 'package:mila/ui/tokens/context.dart';
import 'package:mila/ui/tokens/motion.dart';
import 'package:mila/ui/tokens/shape.dart';

/// For a page that starts with an edge-to-edge picture: once the picture has
/// scrolled away, a plain bar fades in. It keeps the status bar legible and the
/// way back within reach.
class CollapsingHeader extends StatefulWidget {
  const new({
    required this.child,
    required this.pictureExtent,
    this.title,
    this.onBack,
    this.backLabel,
    this.trailing,
    super.key,
  });

  /// Holds the scroll view whose top is the picture.
  final Widget child;

  /// Height of the picture, read while scrolling.
  final double Function() pictureExtent;
  final String? title;
  final VoidCallback? onBack;
  final String? backLabel;
  final Widget? trailing;

  @override
  State<CollapsingHeader> createState() => _CollapsingHeaderState();
}

class _CollapsingHeaderState extends State<CollapsingHeader> {
  bool _collapsed = false;

  bool get _hasRow => widget.onBack != null || widget.trailing != null;

  void _update(ScrollMetrics metrics) {
    if (metrics.axis != Axis.vertical) return;
    final bar = MediaQuery.paddingOf(context).top + (_hasRow ? 48 : 0);
    final collapsed = metrics.pixels > widget.pictureExtent() - bar;
    if (collapsed != _collapsed) setState(() => _collapsed = collapsed);
  }

  @override
  Widget build(BuildContext context) =>
      NotificationListener<ScrollMetricsNotification>(
        onNotification: (notification) {
          if (notification.depth == 0) {
            // Sent during layout, when rebuilding is not allowed yet.
            WidgetsBinding.instance.addPostFrameCallback((_) {
              if (mounted) _update(notification.metrics);
            });
          }
          return false;
        },
        child: NotificationListener<ScrollNotification>(
          onNotification: (notification) {
            if (notification.depth == 0) _update(notification.metrics);
            return false;
          },
          child: Stack(
            fit: StackFit.expand,
            children: [
              widget.child,
              Positioned(left: 0, right: 0, top: 0, child: _bar(context)),
            ],
          ),
        ),
      );

  Widget _bar(BuildContext context) {
    final colors = context.colors;
    return IgnorePointer(
      ignoring: !_collapsed,
      child: ExcludeSemantics(
        excluding: !_collapsed,
        child: AnimatedOpacity(
          opacity: _collapsed ? 1 : 0,
          duration: MilaMotion.of(context, MilaMotion.toggle),
          child: AnnotatedRegion(
            value: milaOverlayStyle(colors),
            child: Material(
              color: colors.paper,
              child: DecoratedBox(
                decoration: BoxDecoration(
                  border: Border(bottom: BorderSide(color: colors.hairline)),
                ),
                child: SafeArea(
                  bottom: false,
                  child: _hasRow ? _row(context) : const SizedBox.shrink(),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _row(BuildContext context) {
    final colors = context.colors;
    final side = context.screenPadding;
    return ContentColumn(
      child: Padding(
        padding: EdgeInsets.symmetric(horizontal: side - 14),
        child: SizedBox(
          height: MilaSizes.touch,
          child: Row(
            children: [
              if (widget.onBack != null)
                IconButton(
                  onPressed: widget.onBack,
                  tooltip: widget.backLabel,
                  icon: MilaIcon(MilaIcons.back, size: 24, color: colors.ink),
                )
              else
                const SizedBox(width: 14),
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 4),
                  child: Text(
                    widget.title ?? '',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    textScaler: MediaQuery.textScalerOf(context)
                        .clamp(maxScaleFactor: 1.3),
                    style: context.type.bodyStrong.copyWith(color: colors.ink),
                  ),
                ),
              ),
              ?widget.trailing,
            ],
          ),
        ),
      ),
    );
  }
}
