import 'package:flutter/widgets.dart';
import 'package:mila/ui/components/button.dart';
import 'package:mila/ui/components/icons.dart';
import 'package:mila/ui/tokens/context.dart';

/// Something could not be loaded: what happened and a way to try again.
class ErrorBlock extends StatelessWidget {
  const new({required this.message, this.retryLabel, this.onRetry, super.key});

  final String message;
  final String? retryLabel;
  final VoidCallback? onRetry;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 32),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          MilaIcon(MilaIcons.alert, size: 24, color: colors.danger),
          const SizedBox(height: 12),
          Semantics(
            liveRegion: true,
            child: Text(
              message,
              style: context.type.bodyStrong.copyWith(color: colors.ink),
            ),
          ),
          if (retryLabel case final label? when onRetry != null)
            Padding(
              padding: const EdgeInsets.only(top: 16),
              child: MilaButton(
                label: label,
                onPressed: onRetry,
                variant: MilaButtonVariant.outline,
                expand: false,
              ),
            ),
        ],
      ),
    );
  }
}
