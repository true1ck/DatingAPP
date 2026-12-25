/// The copy of a member's data, deleting and restoring the account, and writing
/// to the team, against the real functions.
library;

import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:mila/domain/account.dart';
import 'package:mila/domain/consent.dart';
import 'package:mila/domain/onboarding.dart';
import 'package:mila/features/consent/data/supabase_consent_repository.dart';
import 'package:mila/features/interview/data/supabase_onboarding_repository.dart';
import 'package:mila/features/you/data/supabase_account_repository.dart';
import 'package:supabase/supabase.dart';

import 'date_day_support.dart';
import 'intros_support.dart';
import 'onboarding_support.dart' show rule;
import 'support/stack.dart';

/// What `supabase/functions/.env.example` sets for a local stack. The nightly
/// and by-the-minute jobs are run by hand here.
const _cronSecret = String.fromEnvironment(
  'CRON_SECRET',
  defaultValue: 'local-only-cron-secret',
);

final Matcher _reference = matches(r'^ML-[A-Z0-9]{6}$');

SupabaseAccountRepository _account(Member member) =>
    SupabaseAccountRepository(member.rpc, scratchCache());

SupabaseOnboardingRepository _onboarding(Member member) =>
    SupabaseOnboardingRepository(member.rpc, scratchCache());

void main() {
  group('privacy', skip: noStack, () {
    late SupabaseClient service;
    late Member member;

    setUpAll(() => service = serviceClient());
    tearDownAll(() => service.dispose());
    setUp(() async {
      member = await Member.create();
      await prepare(service, member.id, name: 'Meera', gender: 'woman');
    });
    tearDown(() => member.remove());

    test('a message for every topic gets a reference, then no more', () async {
      // Appeal is offered only where there is a decision to appeal.
      for (final topic in SupportTopic.values.where(
        (t) => t != SupportTopic.appeal,
      )) {
        expect(
          await _account(member).contactSupport(topic, 'A question for you.'),
          _reference,
          reason: topic.wire,
        );
      }
      // Five a day, which is one of each.
      await expectLater(
        _account(member).contactSupport(SupportTopic.help, 'And one more.'),
        rule('rate_limited'),
      );
    });

    test('a message must say something, and not too much', () async {
      await expectLater(
        _account(member).contactSupport(SupportTopic.help, '  hi  '),
        rule('too_short'),
      );
      await expectLater(
        _account(member).contactSupport(SupportTopic.help, 'a' * 2001),
        rule('too_long'),
      );
    });

    test('a closed account can still write, to appeal', () async {
      await service
          .from('profiles')
          .update({'onboarding_state': 'banned'})
          .eq('id', member.id);
      expect(
        await _account(member)
            .contactSupport(SupportTopic.help, 'Please look at this again.'),
        _reference,
      );
      await expectLater(
        _account(member).deleteAccount(),
        rule('account_closed'),
      );
    });

    test('consents are read and changed by the server', () async {
      final consent = SupabaseConsentRepository(member.rpc);
      await consent.setConsent(ConsentPurpose.marketing, granted: true);
      final records = await consent.consents();
      expect(
        {for (final record in records) record.purpose: record.granted},
        {ConsentPurpose.coreService: true, ConsentPurpose.marketing: true},
      );
      final row = await service
          .from('private_details')
          .select('marketing_opt_in')
          .eq('user_id', member.id)
          .single();
      expect(row['marketing_opt_in'], isTrue);
    });

    test('a data copy is asked for, built and downloaded', () async {
      final account = _account(member);
      expect(await account.exportStatus(), isNull);

      final asked = await account.requestExport();
      expect(asked.status, ExportState.pending);
      final waiting = await account.exportStatus();
      expect(waiting?.requestId, asked.requestId);
      expect(waiting?.requestedAt, isNotNull);
      expect(waiting?.expiresAt, isNull);
      await expectLater(account.requestExport(), rule('request_pending'));
      await expectLater(
        account.exportDownloadUrl(asked.requestId),
        rule('not_ready'),
      );

      final other = await Member.create();
      addTearDown(other.remove);
      await expectLater(
        _account(other).exportDownloadUrl(asked.requestId),
        rule('not_found'),
      );

      // The database's schedule runs this every minute.
      await service.functions.invoke(
        'export-build',
        headers: {'x-cron-secret': _cronSecret},
      );
      var done = await account.exportStatus();
      for (var i = 0; i < 60 && done?.status != ExportState.done; i++) {
        await Future<void>.delayed(const Duration(seconds: 1));
        done = await account.exportStatus();
      }
      expect(done?.status, ExportState.done);
      expect(done!.expiresAt!.isAfter(DateTime.now()), isTrue);

      final url = Uri.parse(await account.exportDownloadUrl(asked.requestId));
      final file = await http.get(url);
      expect(file.statusCode, 200);
      // A page to read, with the same data inside it for another program.
      final data = RegExp(
        '<script type="application/json" id="data">(.*?)</script>',
        dotAll: true,
      ).firstMatch(file.body)!.group(1)!;
      final copy = jsonDecode(data) as Map<String, Object?>;
      expect((copy['profile']! as Map)['first_name'], 'Meera');

      await expectLater(account.requestExport(), rule('rate_limited'));
    }, timeout: const Timeout(Duration(minutes: 2)));

    test('a deleted account is closed, and can be brought back', () async {
      final date = await _account(member).deleteAccount();
      expect(date, matches(r'^\d{4}-\d{2}-\d{2}$'));

      // The old session opens nothing.
      await expectLater(
        _account(member).exportStatus(),
        rule('account_closed'),
      );

      await member.signInAgain();
      final deleted = await _onboarding(member).onboarding();
      expect(deleted.state, OnboardingState.deleted);
      expect(deleted.nextRoute, '/restore');
      expect(deleted.hardDeleteOn, date);

      expect(
        await _onboarding(member).restoreAccount(),
        OnboardingState.active,
      );
      final back = await _onboarding(member).onboarding();
      expect(back.nextRoute, '/intros');
      expect(back.hardDeleteOn, isNull);
      await expectLater(
        _onboarding(member).restoreAccount(),
        rule('not_deleted'),
      );
    });

    test('a booked date is named before the account closes', () async {
      final other = await Member.create();
      addTearDown(other.remove);
      await prepare(service, other.id, name: 'Kabir', gender: 'man');
      final booked = await bookedDate(
        service,
        await testVenue(service),
        member.id,
        other.id,
        startsAt: DateTime.now().add(const Duration(days: 2)),
      );

      await expectLater(
        _account(member).deleteAccount(),
        rule('active_date_soon'),
      );
      expect(
        await _account(member).deleteAccount(evenWithDate: true),
        matches(r'^\d{4}-\d{2}-\d{2}$'),
      );
      final row = await service
          .from('dates')
          .select('status')
          .eq('id', booked.dateId)
          .single();
      expect(row['status'], 'cancelled');
    });
  });
}
