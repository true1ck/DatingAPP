import 'package:flutter/widgets.dart';
import 'package:mila/ui/components/icons.dart';
import 'package:mila/ui/tokens/context.dart';
import 'package:mila/ui/tokens/type.dart';

/// Stands in for a private photo. No picture is downloaded, so none can leak.
class LockedPhoto extends StatelessWidget {
  const new({
    required this.initial,
    required this.message,
    this.aspectRatio = 4 / 5,
    super.key,
  });

  /// The person's initial.
  final String initial;

  /// For example "Shows when Aarav says yes".
  final String message;
  final double aspectRatio;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return Semantics(
      label: message,
      image: true,
      excludeSemantics: true,
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 120),
        child: AspectRatio(
          aspectRatio: aspectRatio,
          child: ColoredBox(
            color: colors.soft,
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                children: [
                  Expanded(
                    child: Center(
                      child: FittedBox(
                        fit: BoxFit.scaleDown,
                        child: Text(
                          initial.characters.take(1).toString(),
                          textScaler: TextScaler.noScaling,
                          style: MilaType.numeral.copyWith(
                            fontSize: 112,
                            color: colors.ink2,
                          ),
                        ),
                      ),
                    ),
                  ),
                  MilaIcon(MilaIcons.lock, size: 20, color: colors.ink2),
                  const SizedBox(height: 8),
                  Flexible(
                    child: FittedBox(
                      fit: BoxFit.scaleDown,
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 240),
                        child: Text(
                          message,
                          textAlign: TextAlign.center,
                          style: context.type.small.copyWith(
                            color: colors.ink2,
                          ),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
