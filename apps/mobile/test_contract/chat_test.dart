/// The chat of a booked date through the app's repository: sending once, the
/// live channel, paging and reading.
library;

import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:mila/core/errors.dart';
import 'package:mila/core/ids.dart';
import 'package:mila/domain/chat.dart';
import 'package:mila/features/chat/data/supabase_chat_repository.dart';
import 'package:mila/features/dates/data/supabase_dates_repository.dart';

import 'dates_pair.dart';
import 'support/stack.dart';

void main() {
  group('a chat', skip: noStack, () {
    late Pair pair;
    late String conversationId;
    late SupabaseChatRepository asha;
    late SupabaseChatRepository ravi;

    setUpAll(() async {
      pair = await Pair.create();
      final hers = SupabaseDatesRepository(pair.asha.rpc, scratchCache());
      final his = SupabaseDatesRepository(pair.ravi.rpc, scratchCache());
      final slot = (await hers.options(pair.dateId)).options.first.slotId;
      await hers.book(pair.dateId, slot);
      conversationId = (await his.book(pair.dateId, slot)).date.conversationId!;
      asha = SupabaseChatRepository(
        pair.asha.rpc,
        scratchCache(),
        cacheMessages: true,
      );
      ravi = SupabaseChatRepository(
        pair.ravi.rpc,
        scratchCache(),
        cacheMessages: false,
      );
    });
    tearDownAll(() => pair.remove());

    test('opens with the booking', () async {
      final conversation = await asha.conversation(conversationId);
      expect(conversation.isOpen, isTrue);
      expect(conversation.dateId, pair.dateId);
      expect(conversation.other.firstName, 'Ravi');
      expect(await asha.messages(conversationId), isEmpty);
    });

    test('a message sent twice arrives once, live, and is read', () async {
      final live = <Message>[];
      // Told twice: on joining, and again once changes are being sent.
      final connected = Completer<void>();
      var connections = 0;
      final arrived = Completer<void>();
      final signals = ravi.watch(conversationId).listen((signal) {
        switch (signal) {
          case ChatConnected():
            if (++connections == 2) connected.complete();
          case ChatMessageSignal(:final message):
            live.add(message);
            if (!arrived.isCompleted) arrived.complete();
          case ChatDisconnected():
        }
      });
      addTearDown(signals.cancel);
      await connected.future.timeout(const Duration(seconds: 20));

      final id = newId();
      Future<Message> send() => asha.send(
        id: id,
        conversationId: conversationId,
        body: 'See you at the café.',
      );
      final sent = await send();
      expect((await send()).id, sent.id);
      await arrived.future.timeout(const Duration(seconds: 20));
      expect(live.first.id, id);
      expect(live.first.senderId, pair.asha.id);

      final his = await ravi.messages(conversationId);
      expect(his.map((m) => m.id), [id]);

      final dates = SupabaseDatesRepository(pair.ravi.rpc, scratchCache());
      expect((await dates.date(pair.dateId)).unread, 1);
      await ravi.markRead(conversationId);
      expect((await dates.date(pair.dateId)).unread, 0);
    });

    test('older messages come a page at a time, newest first', () async {
      for (final body in ['one', 'two', 'three']) {
        await ravi.send(
          id: newId(),
          conversationId: conversationId,
          body: body,
        );
      }
      final newest = await asha.messages(conversationId, pageSize: 2);
      expect(newest.map((m) => m.body), ['three', 'two']);
      final older = await asha.messages(
        conversationId,
        before: newest.last.createdAt,
        pageSize: 2,
      );
      expect(older.map((m) => m.body), ['one', 'See you at the café.']);
    });

    test('an asking for money is flagged to the one who receives it', () async {
      final id = newId();
      final sent = await ravi.send(
        id: id,
        conversationId: conversationId,
        body: 'Can you send me 500 rupees on my UPI today?',
      );
      // The sender sees nothing different.
      expect(sent.tip, isNull);
      final received = await asha.messages(conversationId);
      final flagged = received.where((m) => m.id == id);
      // A held message isn't shown at all; a shown one carries the tip.
      expect(flagged.every((m) => m.tip == MessageTip.neverSendMoney), isTrue);
      final mine = await ravi.messages(conversationId);
      expect(mine.firstWhere((m) => m.id == id).tip, isNull);
    });

    test('a stranger can neither read nor write', () async {
      final stranger = await Member.create();
      addTearDown(stranger.remove);
      final other = SupabaseChatRepository(
        stranger.rpc,
        scratchCache(),
        cacheMessages: false,
      );
      await expectLater(
        other.messages(conversationId),
        throwsA(isA<RuleError>()),
      );
      await expectLater(
        other.send(id: newId(), conversationId: conversationId, body: 'Hi'),
        throwsA(isA<RuleError>()),
      );
    });
  });
}
