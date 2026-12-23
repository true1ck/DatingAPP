import 'package:flutter/widgets.dart';
import 'package:mila/ui/components/radio_row.dart';
import 'package:mila/ui/tokens/shape.dart';

/// A time and café to choose, with the travel for each person.
class SlotRow extends StatelessWidget {
  const new({
    required this.start,
    required this.venue,
    required this.selected,
    required this.onTap,
    this.travelForMe,
    this.travelForThem,
    super.key,
  });

  /// Already formatted, for example "Sat 27 Dec, 11:00 AM".
  final String start;
  final String venue;

  /// For example "12 min for you".
  final String? travelForMe;

  /// For example "18 for Aarav".
  final String? travelForThem;
  final bool selected;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final travel = [?travelForMe, ?travelForThem].join(', ');
    return RadioRow(
      title: start,
      subtitle: travel.isEmpty ? venue : '$venue · $travel',
      selected: selected,
      onTap: onTap,
      leading: true,
      minHeight: MilaSizes.row,
    );
  }
}
