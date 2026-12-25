/// What holds introductions back, shared by the tabs that say so.
library;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:mila/core/session.dart';
import 'package:mila/data/providers.dart';

final FutureProvider<Standing> standingProvider =
    FutureProvider.autoDispose<Standing>((ref) {
      // Another member on this device starts again.
      ref.watch(sessionProvider.select((session) => session.userId));
      return ref.watch(standingRepositoryProvider).standing();
    });
