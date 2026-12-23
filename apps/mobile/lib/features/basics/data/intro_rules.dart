/// What the server says about who can be introduced to whom, for the screen
/// that asks.
library;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:mila/core/rpc.dart';
import 'package:mila/features/basics/data/supabase_intro_rules.dart';

/// The seam that tests replace.
abstract interface class IntroRules {
  /// Whether people of the same gender are introduced in [cityCode]. A city
  /// without its own setting, or no city yet, follows the general one.
  Future<bool> sameGenderOpen(String? cityCode);
}

final introRulesProvider = Provider<IntroRules>(
  (ref) => SupabaseIntroRules(ref.watch(rpcProvider)),
);
