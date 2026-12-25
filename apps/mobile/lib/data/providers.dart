/// One provider per repository interface. Features watch these; tests override
/// them with fakes.
library;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:mila/core/cache.dart';
import 'package:mila/core/photo_urls.dart';
import 'package:mila/core/platform/platform.dart';
import 'package:mila/core/rpc.dart';
import 'package:mila/data/contracts/account_repository.dart';
import 'package:mila/data/contracts/auth_repository.dart';
import 'package:mila/data/contracts/chat_repository.dart';
import 'package:mila/data/contracts/config_repository.dart';
import 'package:mila/data/contracts/consent_repository.dart';
import 'package:mila/data/contracts/dates_repository.dart';
import 'package:mila/data/contracts/device_repository.dart';
import 'package:mila/data/contracts/events_repository.dart';
import 'package:mila/data/contracts/intros_repository.dart';
import 'package:mila/data/contracts/join_repository.dart';
import 'package:mila/data/contracts/onboarding_repository.dart';
import 'package:mila/data/contracts/payments_repository.dart';
import 'package:mila/data/contracts/profile_repository.dart';
import 'package:mila/data/contracts/safety_repository.dart';
import 'package:mila/data/contracts/standing_repository.dart';
import 'package:mila/data/contracts/verification_repository.dart';
import 'package:mila/features/auth/data/supabase_auth_repository.dart';
import 'package:mila/features/chat/data/supabase_chat_repository.dart';
import 'package:mila/features/consent/data/supabase_consent_repository.dart';
import 'package:mila/features/dates/data/supabase_dates_repository.dart';
import 'package:mila/features/events/data/supabase_events_repository.dart';
import 'package:mila/features/interview/data/supabase_onboarding_repository.dart';
import 'package:mila/features/intros/data/supabase_intros_repository.dart';
import 'package:mila/features/intros/data/supabase_standing_repository.dart';
import 'package:mila/features/join/data/supabase_join_repository.dart';
import 'package:mila/features/payments/data/supabase_payments_repository.dart';
import 'package:mila/features/profile_builder/data/supabase_profile_repository.dart';
import 'package:mila/features/report/data/supabase_safety_repository.dart';
import 'package:mila/features/system/data/supabase_config_repository.dart';
import 'package:mila/features/system/data/supabase_device_repository.dart';
import 'package:mila/features/verification/data/supabase_verification_repository.dart';
import 'package:mila/features/you/data/supabase_account_repository.dart';

export 'package:mila/data/contracts/account_repository.dart';
export 'package:mila/data/contracts/auth_repository.dart';
export 'package:mila/data/contracts/chat_repository.dart';
export 'package:mila/data/contracts/config_repository.dart';
export 'package:mila/data/contracts/consent_repository.dart';
export 'package:mila/data/contracts/dates_repository.dart';
export 'package:mila/data/contracts/device_repository.dart';
export 'package:mila/data/contracts/events_repository.dart';
export 'package:mila/data/contracts/intros_repository.dart';
export 'package:mila/data/contracts/join_repository.dart';
export 'package:mila/data/contracts/onboarding_repository.dart';
export 'package:mila/data/contracts/payments_repository.dart';
export 'package:mila/data/contracts/profile_repository.dart';
export 'package:mila/data/contracts/safety_repository.dart';
export 'package:mila/data/contracts/standing_repository.dart';
export 'package:mila/data/contracts/verification_repository.dart';

final configRepositoryProvider = Provider<ConfigRepository>(
  (ref) => SupabaseConfigRepository(ref.watch(rpcProvider)),
);
final deviceRepositoryProvider = Provider<DeviceRepository>(
  (ref) => SupabaseDeviceRepository(ref.watch(rpcProvider)),
);
final authRepositoryProvider = Provider<AuthRepository>(
  (ref) => SupabaseAuthRepository(ref.watch(rpcProvider)),
);
final joinRepositoryProvider = Provider<JoinRepository>(
  (ref) => SupabaseJoinRepository(ref.watch(rpcProvider)),
);
final consentRepositoryProvider = Provider<ConsentRepository>(
  (ref) => SupabaseConsentRepository(ref.watch(rpcProvider)),
);
final verificationRepositoryProvider = Provider<VerificationRepository>(
  (ref) => SupabaseVerificationRepository(ref.watch(rpcProvider)),
);
final onboardingRepositoryProvider = Provider<OnboardingRepository>(
  (ref) => SupabaseOnboardingRepository(
    ref.watch(rpcProvider),
    ref.watch(offlineCacheProvider),
  ),
);
final profileRepositoryProvider = Provider<ProfileRepository>(
  (ref) => SupabaseProfileRepository(
    ref.watch(rpcProvider),
    ref.watch(offlineCacheProvider),
  ),
);
final introsRepositoryProvider = Provider<IntrosRepository>(
  (ref) => SupabaseIntrosRepository(
    ref.watch(rpcProvider),
    ref.watch(offlineCacheProvider),
  ),
);
final standingRepositoryProvider = Provider<StandingRepository>(
  (ref) => SupabaseStandingRepository(ref.watch(rpcProvider)),
);
final datesRepositoryProvider = Provider<DatesRepository>(
  (ref) => SupabaseDatesRepository(
    ref.watch(rpcProvider),
    ref.watch(offlineCacheProvider),
  ),
);
final paymentsRepositoryProvider = Provider<PaymentsRepository>(
  (ref) => SupabasePaymentsRepository(ref.watch(rpcProvider)),
);
final chatRepositoryProvider = Provider<ChatRepository>(
  (ref) => SupabaseChatRepository(
    ref.watch(rpcProvider),
    ref.watch(offlineCacheProvider),
    cacheMessages: cachesMessages,
  ),
);
final safetyRepositoryProvider = Provider<SafetyRepository>(
  (ref) => SupabaseSafetyRepository(
    ref.watch(rpcProvider),
    ref.watch(offlineCacheProvider),
    ref.watch(photoUrlsProvider),
  ),
);
final eventsRepositoryProvider = Provider<EventsRepository>(
  (ref) => SupabaseEventsRepository(
    ref.watch(rpcProvider),
    ref.watch(offlineCacheProvider),
  ),
);
final accountRepositoryProvider = Provider<AccountRepository>(
  (ref) => SupabaseAccountRepository(
    ref.watch(rpcProvider),
    ref.watch(offlineCacheProvider),
  ),
);
