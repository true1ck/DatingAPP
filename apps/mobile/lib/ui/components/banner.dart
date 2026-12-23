import 'package:material_ui/material_ui.dart';
import 'package:mila/ui/components/icons.dart';
import 'package:mila/ui/tokens/context.dart';

/// One line at the top with news, read out when it appears.
class MilaBanner extends StatelessWidget {
  const new({
    required this.message,
    this.onTap,
    this.onClose,
    this.closeLabel,
    super.key,
  }) : assert(onClose == null || closeLabel != null, 'Name the close button');

  final String message;
  final VoidCallback? onTap;
  final VoidCallback? onClose;
  final String? closeLabel;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return Semantics(
      liveRegion: true,
      container: true,
      child: Material(
        color: colors.ink,
        borderRadius: const BorderRadius.all(Radius.circular(14)),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 48),
            child: Row(
              children: [
                const SizedBox(width: 16),
                Container(
                  width: 8,
                  height: 8,
                  decoration: BoxDecoration(
                    color: colors.accent,
                    shape: BoxShape.circle,
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Padding(
                    padding: const EdgeInsets.symmetric(vertical: 14),
                    child: Text(
                      message,
                      style: context.type.body.copyWith(
                        color: colors.paper,
                        fontSize: 14,
                      ),
                    ),
                  ),
                ),
                if (onClose != null)
                  IconButton(
                    onPressed: onClose,
                    tooltip: closeLabel,
                    icon: MilaIcon(
                      MilaIcons.close,
                      size: 18,
                      color: colors.paper,
                    ),
                  )
                else
                  const SizedBox(width: 16),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// The quiet line under the status bar while offline or out of date.
class MilaNotice extends StatelessWidget {
  const new({required this.message, this.icon, super.key});

  final String message;
  final MilaIconData? icon;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return Semantics(
      liveRegion: true,
      container: true,
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: colors.paper,
          border: Border(bottom: BorderSide(color: colors.hairline)),
        ),
        child: Padding(
          padding: EdgeInsets.symmetric(
            horizontal: context.screenPadding,
            vertical: 8,
          ),
          child: Row(
            children: [
              if (icon case final glyph?) ...[
                MilaIcon(glyph, size: 16, color: colors.ink2),
                const SizedBox(width: 8),
              ],
              Expanded(
                child: Text(
                  message,
                  style: context.type.label.copyWith(
                    color: colors.ink2,
                    fontWeight: FontWeight.w400,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
