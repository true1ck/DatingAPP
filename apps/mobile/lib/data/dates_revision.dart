/// A nudge that the member's dates have changed, for the screens that show
/// them. Whoever changes a date, or hears that one changed, bumps it.
library;

import 'package:flutter_riverpod/flutter_riverpod.dart';

final datesRevisionProvider = NotifierProvider<DatesRevision, int>(
  DatesRevision.new,
);

class DatesRevision extends Notifier<int> {
  @override
  int build() => 0;

  void bump() => state++;
}
