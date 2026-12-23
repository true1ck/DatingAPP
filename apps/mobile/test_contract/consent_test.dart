/// Consent records, against the real functions.
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:mila/domain/consent.dart';
import 'package:mila/features/consent/data/supabase_consent_repository.dart';
import 'package:mila/features/system/data/supabase_config_repository.dart';

import 'onboarding_support.dart';
import 'support/stack.dart';

void main() {
  group('consent', skip: noStack, () {
    late Member member;
    late SupabaseConsentRepository consent;
    late String version;
    setUp(() async {
      member = await Member.create();
      consent = SupabaseConsentRepository(member.rpc);
      version = (await SupabaseConfigRepository(
        member.rpc,
      ).publicConfig()).consentNoticeVersion;
    });
    tearDown(() => member.remove());

    Future<Set<ConsentPurpose?>> granted() async => {
      for (final record in await consent.consents())
        if (record.granted) record.purpose,
    };

    test('accepting records each purpose against the notice', () async {
      await consent.accept(
        noticeVersion: version,
        purposes: {ConsentPurpose.coreService, ConsentPurpose.analytics},
      );

      expect(await granted(), {
        ConsentPurpose.coreService,
        ConsentPurpose.analytics,
      });
      final records = await consent.consents();
      expect(records, hasLength(ConsentPurpose.values.length));
      expect({for (final record in records) record.noticeVersion}, {version});
    });

    test('an old notice and a missing core purpose are refused', () async {
      await expectLater(
        consent.accept(
          noticeVersion: 'v0',
          purposes: {ConsentPurpose.coreService},
        ),
        rule('notice_outdated'),
      );
      await expectLater(
        consent.accept(
          noticeVersion: version,
          purposes: {ConsentPurpose.marketing},
        ),
        rule('core_service_required'),
      );
      expect(await consent.consents(), isEmpty);
    });

    test('one purpose changes and the others stay as they were', () async {
      await consent.accept(
        noticeVersion: version,
        purposes: {ConsentPurpose.coreService, ConsentPurpose.research},
      );

      await consent.setConsent(ConsentPurpose.marketing, granted: true);
      expect(await granted(), {
        ConsentPurpose.coreService,
        ConsentPurpose.research,
        ConsentPurpose.marketing,
      });

      await consent.setConsent(ConsentPurpose.marketing, granted: false);
      expect(await granted(), {
        ConsentPurpose.coreService,
        ConsentPurpose.research,
      });

      await expectLater(
        consent.setConsent(ConsentPurpose.coreService, granted: false),
        rule('core_service_required'),
      );
    });
  });
}
