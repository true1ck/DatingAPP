import 'package:flutter/widgets.dart';
import 'package:mila/ui/tokens/context.dart';
import 'package:mila/ui/tokens/shape.dart';

/// The thin ink and persimmon line showing women and men at an event.
class BalanceLine extends StatelessWidget {
  const new({
    required this.women,
    required this.men,
    required this.womenLabel,
    required this.menLabel,
    this.capacity,
    super.key,
  });

  final int women;
  final int men;

  /// Already formatted, for example "11 women".
  final String womenLabel;
  final String menLabel;

  /// Places in all; the unfilled part stays grey. Defaults to those going.
  final int? capacity;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final going = women + men;
    final total = (capacity ?? going) < going ? going : capacity ?? going;
    final empty = total - going;
    final label = context.type.label.copyWith(
      color: colors.ink2,
      fontWeight: FontWeight.w400,
    );
    Widget part(int flex, Color color) => Expanded(
      flex: flex,
      child: ColoredBox(color: color),
    );
    return Semantics(
      label: '$womenLabel, $menLabel',
      container: true,
      excludeSemantics: true,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SizedBox(
            height: MilaSizes.balance,
            child: going == 0
                ? ColoredBox(color: colors.hairline)
                : Row(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      if (women > 0) part(women, colors.ink),
                      if (women > 0 && men > 0) const SizedBox(width: 3),
                      if (men > 0) part(men, colors.accent),
                      if (empty > 0) part(empty, colors.hairline),
                    ],
                  ),
          ),
          const SizedBox(height: 6),
          Wrap(
            alignment: WrapAlignment.spaceBetween,
            spacing: 12,
            children: [
              Text(womenLabel, style: label),
              Text(menLabel, style: label),
            ],
          ),
        ],
      ),
    );
  }
}
