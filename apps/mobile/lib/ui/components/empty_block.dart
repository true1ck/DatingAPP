import 'package:flutter/widgets.dart';
import 'package:mila/ui/components/button.dart';
import 'package:mila/ui/tokens/context.dart';

/// The empty state: a short title, a sentence under it and, if there is
/// something to do, a button.
class EmptyBlock extends StatelessWidget {
  const new({
    required this.title,
    this.message,
    this.actionLabel,
    this.onAction,
    super.key,
  });

  final String title;
  final String? message;
  final String? actionLabel;
  final VoidCallback? onAction;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final type = context.type;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 32),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Semantics(
            header: true,
            child: Text(title, style: type.title.copyWith(color: colors.ink)),
          ),
          if (message case final text?)
            Padding(
              padding: const EdgeInsets.only(top: 10),
              child: Text(text, style: type.body.copyWith(color: colors.ink2)),
            ),
          if (actionLabel case final label? when onAction != null)
            Padding(
              padding: const EdgeInsets.only(top: 20),
              child: MilaButton(
                label: label,
                onPressed: onAction,
                variant: MilaButtonVariant.outline,
                expand: false,
              ),
            ),
        ],
      ),
    );
  }
}
