/// Settings, invites and updates against the real server. The data copy,
/// deletion and support are in `you_privacy_test.dart`.
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:mila/domain/account.dart';
import 'package:mila/domain/onboarding.dart';
import 'package:mila/features/you/data/supabase_account_repository.dart';
import 'package:supabase/supabase.dart';

import 'intros_support.dart';
import 'support/stack.dart';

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
  });
}
