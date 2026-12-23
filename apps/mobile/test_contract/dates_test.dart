/// A date from a mutual yes to a cancellation, through the app's repository
/// against the real functions, with payments off.
library;

import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:mila/core/errors.dart';
import 'package:mila/domain/date.dart';
import 'package:mila/features/dates/data/supabase_dates_repository.dart';

import 'dates_pair.dart';
import 'support/stack.dart';

Matcher _rule(String code) =>
    throwsA(isA<RuleError>().having((e) => e.code, 'code', code));

void main() {
  group('a date', skip: noStack, () {
    late Pair pair;
    late SupabaseDatesRepository asha;
    late SupabaseDatesRepository ravi;

    setUpAll(() async {
      pair = await Pair.create();
      asha = SupabaseDatesRepository(pair.asha.rpc, scratchCache());
      ravi = SupabaseDatesRepository(pair.ravi.rpc, scratchCache());
    });
    tearDownAll(() => pair.remove());

    test('is picked, confirmed, seen by both and cancelled', () async {
      final list = await asha.dates();
      final card = list.upcoming.singleWhere((d) => d.dateId == pair.dateId);
      expect(card.step, DateStep.chooseSlot);
      expect(card.introId, pair.introId);
      expect(card.other.firstName, 'Ravi');
      expect(card.payer, Payer.nobody);
      expect(card.payment, isNull);

      final offered = await asha.options(pair.dateId);
      expect(offered.options, isNotEmpty);
      final first = offered.options.first;
      expect(first.available, isTrue);
      expect(first.myTravelMinutes, isNotNull);
      expect(first.venue.address, isNotEmpty);

      final held = await asha.book(pair.dateId, first.slotId);
      expect(held.needsPayment, isFalse);
      expect(held.date.step, DateStep.waitForOther);
      expect(held.date.heldByMe, isTrue);
      expect(held.date.heldUntil, isNotNull);

      final released = await asha.releaseSlot(pair.dateId);
      expect(released.step, DateStep.chooseSlot);
      // Letting go draws the offers again, so the app reads them again.
      final slot = (await asha.options(pair.dateId)).options.first.slotId;
      await asha.book(pair.dateId, slot);

      final his = await ravi.date(pair.dateId);
      expect(his.step, DateStep.confirmSlot);
      expect(his.slot?.slotId, slot);

      // Her screen hears about his answer over Realtime. It is told twice on
      // connecting, the second time once changes are being sent.
      final ready = Completer<void>();
      final nudged = Completer<void>();
      var signals = 0;
      final changes = asha.changes().listen((_) {
        signals++;
        if (signals == 2) ready.complete();
        if (signals == 3) nudged.complete();
      });
      addTearDown(changes.cancel);
      await ready.future.timeout(const Duration(seconds: 20));
      final booked = await ravi.book(pair.dateId, slot);
      expect(booked.date.step, anyOf(DateStep.booked, DateStep.today));
      expect(booked.date.conversationId, isNotNull);
      expect(booked.date.chatOpen, isTrue);
      await nudged.future.timeout(const Duration(seconds: 20));

      final mine = await asha.date(pair.dateId);
      expect(mine.cancelPolicy.canCancel, isTrue);
      expect(
        mine.cancelPolicy.refundIfICancelNow,
        RefundIfCancel.notApplicable,
      );
      await expectLater(
        asha.cancel(pair.dateId, expectedRefund: RefundIfCancel.full),
        _rule('refund_changed'),
      );
      final cancelled = await asha.cancel(
        pair.dateId,
        expectedRefund: RefundIfCancel.notApplicable,
        reason: 'A work trip.',
      );
      expect(cancelled.refund, RefundIfCancel.notApplicable);
      expect(cancelled.date.cancelledBy, CancelledBy.me);
      expect((await ravi.date(pair.dateId)).cancelledBy, CancelledBy.other);
    });

    test('a stranger reads nothing', () async {
      final stranger = await Member.create();
      addTearDown(stranger.remove);
      await expectLater(
        SupabaseDatesRepository(stranger.rpc, scratchCache()).date(pair.dateId),
        throwsA(isA<RuleError>()),
      );
    });
  });
}
