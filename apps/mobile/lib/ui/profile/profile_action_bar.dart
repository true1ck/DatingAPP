import 'package:material_ui/material_ui.dart';
import 'package:mila/ui/components/press_scale.dart';
import 'package:mila/ui/components/yes_button.dart';
import 'package:mila/ui/tokens/context.dart';
import 'package:mila/ui/tokens/shape.dart';

/// The pinned "Pass" and "Yes to Aarav" at the foot of a profile, over a fade
/// into the page.
class ProfileActionBar extends StatelessWidget {
  const new({
    required this.passLabel,
    required this.yesLabel,
    required this.onPass,
    required this.onYes,
    super.key,
  });

  final String passLabel;
  final String yesLabel;
  final VoidCallback? onPass;
  final VoidCallback? onYes;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final side = context.screenPadding;
    final stacked = MediaQuery.textScalerOf(context).scale(10) > 15;
    final narrow = MediaQuery.sizeOf(context).width < 360;
    final pass = PressScale(
      enabled: onPass != null,
      child: OutlinedButton(
        onPressed: onPass,
        style: ButtonStyle(
          minimumSize: WidgetStatePropertyAll(
            Size(narrow ? 96 : 120, MilaSizes.yes),
          ),
          shape: const WidgetStatePropertyAll(StadiumBorder()),
        ),
        child: Text(passLabel),
      ),
    );
    final yes = YesButton(label: yesLabel, onPressed: onYes, expand: stacked);
    return DecoratedBox(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [colors.paper.withAlpha(0), colors.paper, colors.paper],
          stops: const [0, 0.38, 1],
        ),
      ),
      child: SafeArea(
        top: false,
        minimum: const EdgeInsets.only(bottom: 12),
        child: Center(
          heightFactor: 1,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: MilaSizes.content),
            child: Padding(
              padding: EdgeInsets.fromLTRB(side, 22, side, 4),
              child: stacked
                  ? Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [yes, const SizedBox(height: 8), pass],
                    )
                  : Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        pass,
                        const SizedBox(width: 12),
                        Flexible(child: yes),
                      ],
                    ),
            ),
          ),
        ),
      ),
    );
  }
}
