/// What has changed for the member who is asked to agree again.
library;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:mila/core/config.dart';
import 'package:mila/core/session.dart';
import 'package:mila/data/providers.dart';

/// The server's sentences, read again when a new round of agreement starts.
/// Empty before sign-in and for someone who never agreed.
final FutureProvider<List<String>> noticeChangesProvider =
    FutureProvider.autoDispose((ref) async {
      ref.watch(
        configProvider.select((config) => config.value?.consentNoticeVersion),
      );
      final signedIn = ref.watch(
        sessionProvider.select((session) => session is SignedIn),
      );
      if (!signedIn) return const [];
      return await ref.watch(consentRepositoryProvider).noticeChanges();
    });
