/// Consent records, against the real functions.
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:mila/core/errors.dart';
import 'package:mila/domain/consent.dart';
import 'package:mila/features/consent/data/supabase_consent_repository.dart';
import 'package:mila/features/system/data/supabase_config_repository.dart';

import 'onboarding_support.dart';
import 'support/stack.dart';

void main() {
  group('consent', skip: noStack, () {
    late Member member;
    setUp(() async => member = await Member.create());
    tearDown(() => member.remove());

    /// What the consent screen's answer left behind, newest first.
    Future<List<Map<String, dynamic>>> recorded() => asAdmin(
      (admin) => admin
          .from('consents')
          .select('purpose,granted,notice_version')
          .eq('user_id', member.id),
    );

    test('accepting records each purpose against the notice', () async {
      final config = await SupabaseConfigRepository(member.rpc).publicConfig();
      await SupabaseConsentRepository(member.rpc).accept(
        noticeVersion: config.consentNoticeVersion,
        purposes: {ConsentPurpose.coreService, ConsentPurpose.analytics},
      );

      final rows = await recorded();
      expect([
        for (final row in rows)
          if (row['granted'] == true) row['purpose'],
      ], unorderedEquals(['core_service', 'analytics']));
      expect(
        {for (final row in rows) row['notice_version']},
        {config.consentNoticeVersion},
      );
    });

    test('an old notice and a missing core purpose are refused', () async {
      final consent = SupabaseConsentRepository(member.rpc);
      await expectLater(
        consent.accept(
          noticeVersion: 'v0',
          purposes: {ConsentPurpose.coreService},
        ),
        rule('notice_outdated'),
      );
      await expectLater(
        consent.accept(
          noticeVersion: (await SupabaseConfigRepository(
            member.rpc,
          ).publicConfig()).consentNoticeVersion,
          purposes: {ConsentPurpose.marketing},
        ),
        rule('core_service_required'),
      );
      expect(await recorded(), isEmpty);
    });

    test('each purpose is read back and can be changed', () async {
      final consent = SupabaseConsentRepository(member.rpc);
      final List<ConsentRecord> before;
      try {
        before = await consent.consents();
      } on ServerError catch (error) {
        if (error.code != 'server_outdated') rethrow;
        markTestSkipped('this server has no get_consents yet');
        return;
      }
      expect(before.where((r) => r.granted), isEmpty);
      final config = await SupabaseConfigRepository(member.rpc).publicConfig();
      await consent.accept(
        noticeVersion: config.consentNoticeVersion,
        purposes: {ConsentPurpose.coreService},
      );
      await consent.setConsent(ConsentPurpose.marketing, granted: true);
      final after = await consent.consents();
      expect(
        after.any((r) => r.purpose == ConsentPurpose.marketing && r.granted),
        isTrue,
      );
    });
  });
}
