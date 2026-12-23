/// Sign-up and the plain reads, against the real functions and tables. Each
/// feature adds its own file here for the calls it uses.
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:mila/core/errors.dart';
import 'package:mila/core/photo_urls.dart';
import 'package:mila/core/supabase.dart';
import 'package:mila/domain/account.dart';
import 'package:mila/domain/consent.dart';
import 'package:mila/domain/enums.dart';
import 'package:mila/domain/onboarding.dart';
import 'package:mila/features/consent/data/supabase_consent_repository.dart';
import 'package:mila/features/interview/data/supabase_onboarding_repository.dart';
import 'package:mila/features/join/data/supabase_join_repository.dart';
import 'package:mila/features/payments/data/supabase_payments_repository.dart';
import 'package:mila/features/profile_builder/data/supabase_profile_repository.dart';
import 'package:mila/features/report/data/supabase_safety_repository.dart';
import 'package:mila/features/system/data/supabase_config_repository.dart';
import 'package:mila/features/system/data/supabase_device_repository.dart';
import 'package:mila/features/you/data/supabase_account_repository.dart';

import 'support/stack.dart';

Matcher _rule(String code) =>
    throwsA(isA<RuleError>().having((e) => e.code, 'code', code));

void main() {
  group('signed out', skip: noStack, () {
    late Caller anonymous;
    setUp(() => anonymous = Caller.anonymous());
    tearDown(() => anonymous.close());

    test('the public settings and cities parse', () async {
      final config = SupabaseConfigRepository(anonymous.rpc);
      final settings = await config.publicConfig();
      expect(settings.consentNoticeVersion, isNotEmpty);
      expect(settings.minJoinAge, greaterThanOrEqualTo(18));
      expect(await config.cities(), isNotEmpty);
    });

    test('a code nobody issued is refused', () async {
      await expectLater(
        SupabaseJoinRepository(anonymous.rpc).checkCode('NOT-A-CODE'),
        _rule('code_invalid'),
      );
    });
  });

  group('a new member', skip: noStack, () {
    late Member member;
    setUpAll(() async => member = await Member.create());
    tearDownAll(() => member.remove());

    test('walks from consent to the waiting list', () async {
      final onboarding = SupabaseOnboardingRepository(
        member.rpc,
        scratchCache(),
      );
      final consent = SupabaseConsentRepository(member.rpc);
      final join = SupabaseJoinRepository(member.rpc);
      final config = SupabaseConfigRepository(member.rpc);

      var now = await onboarding.onboarding();
      expect(now.state, OnboardingState.phoneVerified);
      expect(now.nextRoute, '/consent');

      await expectLater(
        consent.accept(
          noticeVersion: 'no-such-version',
          purposes: {ConsentPurpose.coreService},
        ),
        _rule('notice_outdated'),
      );
      await consent.accept(
        noticeVersion: (await config.publicConfig()).consentNoticeVersion,
        purposes: {ConsentPurpose.coreService},
      );
      now = await onboarding.onboarding();
      expect(now.nextRoute, '/join');

      expect(await join.waitlist(), isNull);
      final city = (await config.cities()).first.code;
      await join.joinWaitlist(cityCode: city, gender: Gender.woman);
      final entry = await join.waitlist();
      expect(entry?.cityCode, city);
    });

    test('the reads behind the screens parse', () async {
      final onboarding = SupabaseOnboardingRepository(
        member.rpc,
        scratchCache(),
      );
      final profile = SupabaseProfileRepository(member.rpc, scratchCache());
      final account = SupabaseAccountRepository(member.rpc, scratchCache());
      final payments = SupabasePaymentsRepository(member.rpc);

      final city = (await SupabaseConfigRepository(
        member.rpc,
      ).cities()).first.code;
      expect(await onboarding.areas(city), isNotEmpty);
      expect(await onboarding.questions(), isNotEmpty);
      expect(await onboarding.answers(), isEmpty);
      expect(await onboarding.preferences(), isEmpty);
      expect((await profile.me()).id, member.id);
      expect(await profile.photos(), isEmpty);
      expect(await profile.prompts(), isNotEmpty);
      expect(await profile.myPrompts(), isEmpty);
      expect(await account.invites(), isEmpty);
      expect(await account.notifications(), isA<List<Object>>());
      await account.notificationSettings();
      await account.privateDetails();
      expect(await payments.history(), isEmpty);
      final safety = SupabaseSafetyRepository(
        member.rpc,
        scratchCache(),
        PhotoUrls(SupabasePhotoSigner(member.rpc), DateTime.now),
      );
      expect(await safety.myReports(), isEmpty);
    });

    test('can register and drop a push token', () async {
      final devices = SupabaseDeviceRepository(member.rpc);
      final token = 'contract-${member.id}';
      await devices.register(
        token: token,
        platform: 'android',
        appVersion: '1.0.0',
      );
      await devices.unregister(token);
    });

    test('reads notifications and changes what it is told about', () async {
      final account = SupabaseAccountRepository(member.rpc, scratchCache());
      final list = await account.notifications(before: DateTime.now());
      expect(list, isEmpty);
      expect(await account.markNotificationsRead(), 0);

      final defaults = await account.notificationSettings();
      expect((defaults.reminders, defaults.events), (true, true));
      await account.saveNotificationSettings(
        const NotificationSettings(events: false),
      );
      final saved = await account.notificationSettings();
      expect((saved.reminders, saved.events), (true, false));
    });
  });
}
