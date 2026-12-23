import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart';
import 'package:mila/core/session.dart';
import 'package:mila/data/providers.dart';
import 'package:mila/features/basics/data/intro_rules.dart';

/// The member's own row, which every step starts from.
final FutureProvider<OwnProfile> ownProfileProvider =
    FutureProvider.autoDispose<OwnProfile>(
      (ref) => ref.watch(profileRepositoryProvider).me(),
    );

final FutureProviderFamily<List<Area>, String> areasProvider = FutureProvider
    .autoDispose
    .family<List<Area>, String>(
      (ref, cityCode) =>
          ref.watch(onboardingRepositoryProvider).areas(cityCode),
    );

final FutureProviderFamily<bool, String?> sameGenderProvider = FutureProvider
    .autoDispose
    .family<bool, String?>(
      (ref, cityCode) => ref.watch(introRulesProvider).sameGenderOpen(cityCode),
    );

/// Saves and reads onboarding again, so that the router allows what comes next.
Future<void> saveBasics(WidgetRef ref, ProfileChanges changes) async {
  await ref.read(onboardingRepositoryProvider).updateProfile(changes);
  await ref.read(sessionProvider.notifier).refresh();
  if (ref.context.mounted) ref.invalidate(ownProfileProvider);
}
