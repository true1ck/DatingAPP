/// Events, tickets, check-in and picks against the real functions.
library;

import 'dart:math';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:mila/core/errors.dart';
import 'package:mila/core/photo_urls.dart';
import 'package:mila/core/supabase.dart';
import 'package:mila/domain/event.dart';
import 'package:mila/domain/safety.dart';
import 'package:mila/features/events/data/supabase_events_repository.dart';
import 'package:mila/features/report/data/supabase_safety_repository.dart';
import 'package:supabase/supabase.dart' show FileOptions;

import 'date_day_support.dart';
import 'intros_support.dart';
import 'support/stack.dart';

Matcher _refused(String code) =>
    throwsA(isA<RuleError>().having((e) => e.code, 'code', code));

void main() {
  group('events', skip: noStack, () {
    late SupabaseClient service;
    late String venue;
    late String partner;
    final members = <Member>[];

    Future<Member> member(String name, String gender) async {
      final made = await Member.create();
      members.add(made);
      await prepare(service, made.id, name: name, gender: gender);
      return made;
    }

    /// An approved event of a vetted host, [startsIn] from now.
    Future<String> event({
      Duration startsIn = const Duration(days: 5),
      int capacity = 20,
      int ageMin = 21,
      int ageMax = 45,
    }) async {
      final starts = DateTime.now().toUtc().add(startsIn);
      final row = await service
          .from('events')
          .insert({
            'partner_id': partner,
            'city_code': 'blr',
            'venue_id': venue,
            'title': 'Contract evening ${Random().nextInt(1 << 30)}',
            'description': 'Five easy games.',
            'starts_at': starts.toIso8601String(),
            'ends_at': starts.add(const Duration(hours: 3)).toIso8601String(),
            'capacity': capacity,
            'age_min': ageMin,
            'age_max': ageMax,
            'target_women_share': null,
            'price_paise': 30000,
            'approved_at': DateTime.now().toUtc().toIso8601String(),
            'is_test': true,
          })
          .select('id')
          .single();
      return row['id'] as String;
    }

    Future<void> move(String id, Duration startsIn) async {
      final starts = DateTime.now().toUtc().add(startsIn);
      await service
          .from('events')
          .update({
            'starts_at': starts.toIso8601String(),
            'ends_at': starts.add(const Duration(hours: 3)).toIso8601String(),
          })
          .eq('id', id);
    }

    Future<void> checkIn(String id, Member of) => service
        .from('event_rsvps')
        .update({'checked_in_at': DateTime.now().toUtc().toIso8601String()})
        .eq('event_id', id)
        .eq('user_id', of.id);

    /// An approved photo, so there is something to sign.
    Future<void> addPhoto(Member of) async {
      final path = '${of.id}/checked/${Random().nextInt(1 << 30)}.jpg';
      await service.storage
          .from('photos')
          .uploadBinary(
            path,
            Uint8List.fromList([0xFF, 0xD8, 0xFF, 0xD9]),
            fileOptions: const FileOptions(contentType: 'image/jpeg'),
          );
      await service.from('photos').insert({
        'user_id': of.id,
        'storage_path': path,
        'position': 0,
        'moderation': 'approved',
        'width': 1080,
        'height': 1350,
      });
    }

    PhotoUrls urls(Member of) =>
        PhotoUrls(SupabasePhotoSigner(of.rpc), DateTime.now);

    SupabaseEventsRepository repository(Member of) =>
        SupabaseEventsRepository(of.rpc, scratchCache());

    setUpAll(() async {
      service = serviceClient();
      venue = await testVenue(service);
      final row = await service
          .from('partners')
          .insert({
            'name': 'Contract Hosts ${Random().nextInt(1 << 30)}',
            'kind': 'event_host',
            'city_code': 'blr',
            'contact_email': 'host@contract.test',
            'vetted_at': DateTime.now().toUtc().toIso8601String(),
            'vetting': {
              'video_call': true,
              'two_references': true,
              'venue_permission': true,
              'code_of_conduct': true,
            },
          })
          .select('id')
          .single();
      partner = row['id'] as String;
    });
    tearDownAll(() async {
      for (final made in members) {
        await made.remove();
      }
      await service.dispose();
    });

    test('list, open, take a place and give it up', () async {
      final asha = await member('Asha', 'woman');
      final events = repository(asha);
      final id = await event();

      final listed = (await events.events()).upcoming.firstWhere(
        (e) => e.eventId == id,
      );
      expect(listed.myRsvp, isNull);
      expect(listed.venue?.name, startsWith('Contract Cafe'));
      expect(listed.host, startsWith('Contract Hosts'));
      expect(listed.pricePaise, 30000);
      expect(listed.spotsLeft, 20);
      expect(listed.cancelled, isFalse);

      final reserved = await events.rsvp(id, going: true);
      expect(reserved.myRsvp?.status, RsvpStatus.going);
      expect(reserved.myRsvp?.ticketCode, isNotEmpty);
      expect(reserved.going, 1);
      expect((await events.event(id)).picks, isNull);

      final given = await events.rsvp(id, going: false);
      expect(given.myRsvp?.status, RsvpStatus.cancelled);
      expect(given.myRsvp?.ticketCode, isNull);
      expect(given.spotsLeft, 20);
    });

    test('a full event answers with the waitlist', () async {
      final first = await member('Bela', 'woman');
      final second = await member('Chitra', 'woman');
      final id = await event(capacity: 1);
      await repository(first).rsvp(id, going: true);

      final waiting = await repository(second).rsvp(id, going: true);
      expect(waiting.myRsvp?.status, RsvpStatus.waitlisted);
      expect(waiting.myRsvp?.ticketCode, isNull);
      expect(waiting.spotsLeft, 0);
    });

    test('refusals carry their codes and sentences', () async {
      final asha = await member('Asha', 'woman');
      final events = repository(asha);

      await expectLater(
        events.rsvp(await event(ageMin: 50, ageMax: 60), going: true),
        _refused('age_out_of_range'),
      );
      await expectLater(
        events.rsvp(
          await event(startsIn: const Duration(minutes: -30)),
          going: true,
        ),
        _refused('too_late'),
      );
      await expectLater(
        events.event('00000000-0000-4000-8000-00000000dead'),
        _refused('not_found'),
      );
    });

    test('a cancelled event is still shown to who had a place', () async {
      final asha = await member('Asha', 'woman');
      final events = repository(asha);
      final id = await event();
      await events.rsvp(id, going: true);
      await service.rpc<void>(
        'cancel_event',
        params: {'p_event_id': id, 'p_reason': 'Rained off.'},
      );

      final seen = await events.event(id);
      expect(seen.cancelled, isTrue);
      expect(seen.myRsvp?.ticketCode, isNull);
      expect(
        (await events.events()).upcoming.map((e) => e.eventId),
        isNot(contains(id)),
      );
    });

    test('check-in, picks, report and block', () async {
      final asha = await member('Asha', 'woman');
      final ravi = await member('Ravi', 'man');
      final kiran = await member('Kiran', 'man');
      final dev = await member('Dev', 'man');
      final events = repository(asha);
      final id = await event();
      for (final each in [asha, ravi, kiran, dev]) {
        await repository(each).rsvp(id, going: true);
      }

      await expectLater(events.people(id), _refused('not_attended'));
      await checkIn(id, asha);
      expect((await events.event(id)).myRsvp?.checkedIn, isTrue);
      await expectLater(events.people(id), _refused('picks_closed'));
      await checkIn(id, ravi);
      await checkIn(id, kiran);
      await addPhoto(ravi);
      await addPhoto(kiran);
      await service
          .from('profiles')
          .update({'private_photos': true})
          .eq('id', kiran.id);

      // Over an hour ago: picks are open.
      await move(id, const Duration(hours: -4));
      final open = await events.event(id);
      expect(open.picks?.open, isTrue);
      expect(open.picks?.submitted, 0);
      expect((await events.events()).past.map((e) => e.eventId), contains(id));

      var people = await events.people(id);
      expect([for (final p in people) p.person.firstName], ['Kiran', 'Ravi']);
      expect(people.every((p) => !p.picked), isTrue);

      // With no introduction between them, having both been there is what lets
      // one see the other's photo. Private photos stay locked.
      expect(people.first.person.photo?.locked, isTrue);
      final path = people.last.person.photo!.path!;
      final link = await urls(asha).large(path);
      expect((await http.get(Uri.parse(link!))).statusCode, 200);
      expect(await urls(dev).large(path), isNull);

      await expectLater(
        events.submitPicks(id, [dev.id]),
        _refused('invalid_pick'),
      );
      expect(await events.submitPicks(id, [ravi.id]), 1);
      people = await events.people(id);
      expect(
        {for (final p in people) p.person.firstName: p.picked},
        {'Kiran': false, 'Ravi': true},
      );
      expect((await events.event(id)).picks?.submitted, 1);
      expect(await events.submitPicks(id, []), 0);

      final safety = SupabaseSafetyRepository(
        asha.rpc,
        scratchCache(),
        PhotoUrls(SupabasePhotoSigner(asha.rpc), DateTime.now),
      );
      await safety.report(
        reportedId: kiran.id,
        contextType: ContextType.event,
        contextId: id,
        category: ReportCategory.other,
      );
      people = await events.people(id);
      expect([for (final p in people) p.person.firstName], ['Ravi']);

      // Three days on, they have closed.
      await move(id, const Duration(days: -3));
      expect((await events.event(id)).picks?.open, isFalse);
      await expectLater(events.people(id), _refused('picks_closed'));
    });
  });
}
