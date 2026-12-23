/// Settings, invites, updates and privacy against the real server. The calls of
/// the data and support package are skipped until the server has them.
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:mila/core/errors.dart';
import 'package:mila/domain/account.dart';
import 'package:mila/domain/consent.dart';
import 'package:mila/domain/onboarding.dart';
import 'package:mila/features/consent/data/supabase_consent_repository.dart';
import 'package:mila/features/you/data/supabase_account_repository.dart';
import 'package:supabase/supabase.dart';

import 'intros_support.dart';
import 'support/stack.dart';

/// Runs [call], or skips the test where the server lacks the function.
Future<T?> _built<T>(Future<T> Function() call) async {
  try {
    return await call();
  } on ServerError catch (error) {
    if (error.code != 'server_outdated') rethrow;
    markTestSkipped('the server has no such function yet');
    return null;
  }
}

/// Whether an Edge Function is deployed, without acting on it.
Future<bool> _deployed(SupabaseClient client, String name) async {
  try {
    await client.functions.invoke(name, method: HttpMethod.get);
    return true;
  } on FunctionException catch (error) {
    return error.status != 404 && error.status != 503;
  }
}

void main() {
  group('the You tab', skip: noStack, () {
    late SupabaseClient service;
    late Member asha;

    SupabaseAccountRepository account() =>
        SupabaseAccountRepository(asha.rpc, scratchCache());

    setUpAll(() async {
      service = serviceClient();
      asha = await Member.create();
      await prepare(service, asha.id, name: 'Asha', gender: 'woman');
    });
    tearDownAll(() async {
      await asha.remove();
      await service.dispose();
    });

    test('pause and resume', () async {
      expect(await account().setPause(paused: true), OnboardingState.paused);
      expect(await account().setPause(paused: false), OnboardingState.active);
    });

    test('invites are made and listed', () async {
      await service
          .from('profiles')
          .update({'invites_left': 2})
          .eq('id', asha.id);
      final made = await account().createInvite();
      final mine = await account().invites();
      expect(mine.first.code, made.code);
      expect(mine.first.redeemedAt, isNull);
    });

    test('updates are listed and marked read', () async {
      await service.from('notifications').insert({
        'user_id': asha.id,
        'kind': 'staff_message',
        'channel': 'in_app',
        'payload': <String, Object>{},
        'title': 'Hello',
        'body': 'A note.',
        'route': '/you/updates',
      });
      final items = await account().notifications();
      expect(items.first.title, 'Hello');
      expect(items.first.read, isFalse);
      expect(await account().markNotificationsRead(), 0);
      expect((await account().notifications()).first.read, isTrue);
    });

    test('notification settings and private photos are saved', () async {
      await account().saveNotificationSettings(
        const NotificationSettings(reminders: false),
      );
      final settings = await account().notificationSettings();
      expect(settings.reminders, isFalse);
      expect(settings.events, isTrue);

      await account().setPrivatePhotos(private: true);
      final row = await service
          .from('profiles')
          .select('private_photos')
          .eq('id', asha.id)
          .single();
      expect(row['private_photos'], isTrue);
    });

    test('consents are read and changed', () async {
      final consents = SupabaseConsentRepository(asha.rpc);
      final records = await _built(consents.consents);
      if (records == null) return;
      await consents.setConsent(ConsentPurpose.research, granted: true);
      final after = await consents.consents();
      expect(
        after.where((c) => c.purpose == ConsentPurpose.research).first.granted,
        isTrue,
      );
    });

    test('support gives a reference', () async {
      final reference = await _built(
        () => account().contactSupport(SupportTopic.help, 'A contract test.'),
      );
      if (reference != null) expect(reference, isNotEmpty);
    });

    test('a data export is asked for', () async {
      if (!await _deployed(asha.caller.client, 'export-my-data')) {
        markTestSkipped('export-my-data is not deployed yet');
        return;
      }
      final asked = await account().requestExport();
      final latest = await account().exportStatus();
      expect(latest?.requestId, asked.requestId);
    });

    test('deleting the account names the erase date', () async {
      if (!await _deployed(asha.caller.client, 'delete-my-account')) {
        markTestSkipped('delete-my-account is not deployed yet');
        return;
      }
      expect(await account().deleteAccount(), matches(r'^\d{4}-\d{2}-\d{2}$'));
    });
  });
}
