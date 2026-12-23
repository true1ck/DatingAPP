import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:mila/data/providers.dart';

/// Where the signed-in person stands, or null if they haven't joined the list.
final FutureProvider<WaitlistEntry?> waitlistProvider =
    FutureProvider.autoDispose<WaitlistEntry?>(
      (ref) => ref.watch(joinRepositoryProvider).waitlist(),
    );

/// Whether they asked for news about events (the `marketing` consent).
final FutureProvider<bool> eventNewsProvider = FutureProvider.autoDispose<bool>(
  (ref) async {
    final records = await ref.watch(consentRepositoryProvider).consents();
    return records.any(
      (record) => record.purpose == ConsentPurpose.marketing && record.granted,
    );
  },
);

/// Codes are case-blind and typed with or without spaces.
String normaliseCode(String text) =>
    text.replaceAll(RegExp(r'\s'), '').toUpperCase();
