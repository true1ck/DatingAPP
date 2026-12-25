/// Reporting and blocking against the real functions.
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:mila/core/errors.dart';
import 'package:mila/core/photo_urls.dart';
import 'package:mila/core/supabase.dart';
import 'package:mila/domain/safety.dart';
import 'package:mila/features/report/data/supabase_safety_repository.dart';

import 'date_day_support.dart';
import 'intros_support.dart';
import 'support/stack.dart';

void main() {
  group('report and block', skip: noStack, () {
    late SupabaseClient service;
    late String venue;
    final members = <Member>[];

    Future<Member> member(String name, String gender) async {
      final made = await Member.create();
      members.add(made);
      await prepare(service, made.id, name: name, gender: gender);
      return made;
    }

    SupabaseSafetyRepository repository(Member of) => SupabaseSafetyRepository(
      of.rpc,
      scratchCache(),
      PhotoUrls(SupabasePhotoSigner(of.rpc), DateTime.now),
    );

    setUpAll(() async {
      service = serviceClient();
      venue = await testVenue(service);
    });
    tearDownAll(() async {
      for (final made in members) {
        await made.remove();
      }
      await service.dispose();
    });

    test('a report gives a reference and shows in my reports', () async {
      final asha = await member('Asha', 'woman');
      final ravi = await member('Ravi', 'man');
      final date = await bookedDate(
        service,
        venue,
        asha.id,
        ravi.id,
        startsAt: DateTime.now().add(const Duration(days: 2)),
      );
      final safety = repository(asha);

      final receipt = await safety.report(
        reportedId: ravi.id,
        contextType: ContextType.date,
        contextId: date.dateId,
        category: ReportCategory.other,
        details: 'Something odd.',
        alsoBlock: false,
      );
      // The app makes the same reference from the report's id.
      expect(
        receipt.reference,
        'R-${receipt.reportId.replaceAll('-', '').substring(0, 8)}'
            .toUpperCase(),
      );
      final mine = (await safety.myReports()).single;
      expect(mine.id, receipt.reportId);
      expect(mine.category, ReportCategory.other);
      expect(mine.status, ReportStatus.open);
      expect(await safety.blocks(), isEmpty);
    });

    test('block, list, unblock', () async {
      final asha = await member('Asha', 'woman');
      final ravi = await member('Ravi', 'man');
      await bookedDate(
        service,
        venue,
        asha.id,
        ravi.id,
        startsAt: DateTime.now().add(const Duration(days: 2)),
      );
      final safety = repository(asha);

      await safety.block(ravi.id);
      final blocked = (await safety.blocks()).single;
      expect(blocked.id, ravi.id);
      expect(blocked.firstName, 'Ravi');
      await safety.unblock(ravi.id);
      expect(await safety.blocks(), isEmpty);
    });

    test(
      'those there are to report are listed with no new agreement',
      () async {
        final asha = await member('Asha', 'woman');
        final ravi = await member('Ravi', 'man');
        final date = await bookedDate(
          service,
          venue,
          asha.id,
          ravi.id,
          startsAt: DateTime.now().add(const Duration(days: 2)),
        );
        // Her agreement is to a notice older than the one now asked for.
        await service
            .from('consents')
            .update({'notice_version': 'v0'})
            .eq('user_id', asha.id);
        final safety = repository(asha);

        final person = (await safety.reportable()).single;
        expect(person.id, ravi.id);
        expect(person.firstName, 'Ravi');
        expect(person.context, ContextType.date);
        expect(person.contextId, date.dateId);
        await safety.block(ravi.id);
        expect(await safety.reportable(), isEmpty);
      },
    );

    test('a stranger cannot be reported or blocked', () async {
      final asha = await member('Asha', 'woman');
      final ravi = await member('Ravi', 'man');
      await expectLater(
        repository(asha).block(ravi.id),
        throwsA(isA<RuleError>()),
      );
    });
  });
}
