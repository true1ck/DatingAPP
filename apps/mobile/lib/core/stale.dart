/// Tells lists that keep their own copy to read again, after something done
/// elsewhere changed what they should show: a block, a report or a pause.
library;

import 'package:flutter_riverpod/flutter_riverpod.dart';

final listsStaleProvider = NotifierProvider<ListsStale, int>(ListsStale.new);

class ListsStale extends Notifier<int> {
  @override
  int build() => 0;

  void mark() => state++;
}
