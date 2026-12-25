/// What a closed account wrote to us, and what was answered.
library;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:mila/data/providers.dart';

/// The server lets a closed account read its own messages, so the answer to an
/// appeal has somewhere to arrive.
final FutureProvider<List<SupportThread>> closedThreadsProvider =
    FutureProvider.autoDispose<List<SupportThread>>(
      (ref) => ref.watch(accountRepositoryProvider).supportThreads(),
    );
