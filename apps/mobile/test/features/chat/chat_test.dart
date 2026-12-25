import 'dart:ui';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mila/core/errors.dart';
import 'package:mila/domain/chat.dart';
import 'package:mila/domain/date.dart';
import 'package:mila/domain/json.dart';

import '../../support/app.dart';
import '../../support/devices.dart';
import '../../support/json.dart';
import '../dates/cards.dart';

const chatPath = '/dates/$dateId/chat';

Message theirs(String id, String body, String at, {String? tip}) =>
    Message.fromJson({...messageJson(id: id, body: body, at: at), 'tip': tip});

Message mine(String id, String body, String at) => Message.fromJson({
  ...messageJson(id: id, body: body, at: at),
  'sender_id': userId,
});

TestApp app({List<Message>? stored, Json? info, Json? date}) {
  final app = TestApp.member();
  app.chat.stored =
      stored ??
      [
        theirs('message-1', 'Hi there', '2026-12-22T15:00:00+00:00'),
        mine('message-2', 'Hello Ravi', '2026-12-23T08:00:00+00:00'),
      ];
  if (info != null) app.chat.info = Conversation.fromJson(info);
  app.dates.card = DateCard.fromJson(date ?? bookedJson());
  return app;
}

Future<void> open(WidgetTester tester, TestApp app, {Device? on}) async {
  await app.pump(tester, on: on);
  app.router.go(chatPath);
  await tester.pumpAndSettle();
}

Future<void> write(WidgetTester tester, String text) async {
  await tester.enterText(find.byType(TextField), text);
  await tester.pump();
  await tester.tap(find.byTooltip('Send'));
  await tester.pumpAndSettle();
}

int sends(TestApp app) =>
    app.chat.calls.where((call) => call.startsWith('send ')).length;

double top(WidgetTester tester, String text) =>
    tester.getTopLeft(find.text(text)).dy;

void main() {
  testWidgets('shows who, when and what was said, newest at the bottom', (
    tester,
  ) async {
    final t = app();
    await open(tester, t);
    expect(find.text('Ravi'), findsOneWidget);
    expect(find.text('Sun, 27 Dec, 5:00 PM · Corner Cafe'), findsOneWidget);
    expect(top(tester, 'Yesterday'), lessThan(top(tester, 'Hi there')));
    expect(top(tester, 'Hi there'), lessThan(top(tester, 'Today')));
    expect(top(tester, 'Today'), lessThan(top(tester, 'Hello Ravi')));
    expect(find.textContaining('money or codes'), findsOneWidget);
    expect(t.chat.calls, contains('markRead conversation-1'));
  });

  testWidgets('invites the first word', (tester) async {
    final t = app(stored: []);
    await open(tester, t);
    expect(find.text('Say hello to Ravi.'), findsOneWidget);
  });

  testWidgets('sends once and clears the box', (tester) async {
    final t = app();
    await open(tester, t);
    await write(tester, '  See you Sunday  ');
    expect(t.chat.calls, contains('send See you Sunday'));
    expect(sends(t), 1);
    expect(find.text('See you Sunday'), findsOneWidget);
    expect(find.text('Sending…'), findsNothing);
    expect(
      tester.widget<TextField>(find.byType(TextField)).controller!.text,
      isEmpty,
    );
  });

  testWidgets('Enter sends from a keyboard', (tester) async {
    final t = app();
    await open(tester, t);
    await tester.enterText(find.byType(TextField), 'With the keyboard');
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(t.chat.calls, contains('send With the keyboard'));
  });

  // In a browser a button pressed through the accessibility tree counts as a
  // tap outside a field, unless the button belongs to it.
  testWidgets('Send leaves the field focused, so the keyboard stays', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    final t = app();
    await open(tester, t);
    await tester.enterText(find.byType(TextField), 'On my way');
    await tester.pump();
    // The way the engine delivers it; `tester.semantics` goes around the
    // listeners that tap regions use.
    tester.platformDispatcher.onSemanticsActionEvent!(
      SemanticsActionEvent(
        type: SemanticsAction.tap,
        viewId: tester.view.viewId,
        nodeId: find.semantics
            .byPredicate((node) => node.tooltip == 'Send')
            .evaluate()
            .single
            .id,
      ),
    );
    await tester.pumpAndSettle();
    expect(sends(t), 1);
    expect(
      tester.widget<EditableText>(find.byType(EditableText)).focusNode.hasFocus,
      isTrue,
    );
    semantics.dispose();
  }, variant: TargetPlatformVariant.only(TargetPlatform.linux));

  testWidgets('waits for a connection and then sends', (tester) async {
    final t = app();
    await open(tester, t);
    t.chat.failWith = const NetworkError();
    t.network.add(false);
    await write(tester, 'Running late');
    expect(find.text('Waiting for a connection'), findsOneWidget);
    expect(t.chat.stored, hasLength(2));
    t.chat.failWith = null;
    t.network.add(true);
    await tester.pumpAndSettle();
    expect(find.text('Waiting for a connection'), findsNothing);
    expect(find.text('Running late'), findsOneWidget);
    expect(t.chat.stored.where((m) => m.body == 'Running late'), hasLength(1));
  });

  testWidgets('keeps what was not sent across a restart', (tester) async {
    final t = app();
    await open(tester, t);
    t.chat.failWith = const NetworkError();
    await write(tester, 'Still here?');
    expect(find.text('Waiting for a connection'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
    t.chat.failWith = null;
    await t.pump(tester);
    expect(t.chat.stored.where((m) => m.body == 'Still here?'), hasLength(1));
  });

  testWidgets('a refused message can be tried again', (tester) async {
    final t = app();
    await open(tester, t);
    t.chat.failWith = const RuleError('rate_limited', message: 'Slow down.');
    await write(tester, 'Again');
    expect(find.text('Not sent. Tap to try again.'), findsOneWidget);
    t.chat.failWith = null;
    await tester.tap(find.text('Not sent. Tap to try again.'));
    await tester.pumpAndSettle();
    expect(find.text('Not sent. Tap to try again.'), findsNothing);
    expect(t.chat.stored.where((m) => m.body == 'Again'), hasLength(1));
  });

  testWidgets('says when the chat no longer takes it', (tester) async {
    final t = app();
    await open(tester, t);
    t.chat.failWith = const RuleError('chat_closed');
    await write(tester, 'Too late');
    expect(
      find.text("Not sent. This chat doesn't take messages now."),
      findsOneWidget,
    );
  });

  testWidgets('adds what arrives, once, in its place', (tester) async {
    final t = app();
    await open(tester, t);
    final held = theirs(
      'message-0',
      'Released later',
      '2026-12-23T07:00:00+00:00',
    );
    t.chat.signals
      ..add(ChatMessageSignal(held))
      ..add(ChatMessageSignal(held));
    await tester.pumpAndSettle();
    expect(find.text('Released later'), findsOneWidget);
    expect(top(tester, 'Released later'), lessThan(top(tester, 'Hello Ravi')));
    // Nothing on either side speaks of delivery or of being held.
    expect(find.textContaining('eliver'), findsNothing);
    expect(find.textContaining('eld'), findsNothing);
  });

  testWidgets('reads the safety tip a live row does not carry', (tester) async {
    final t = app();
    await open(tester, t);
    const at = '2026-12-23T08:30:00+00:00';
    t.chat.stored.add(
      theirs('message-3', 'Send me 500', at, tip: 'never_send_money'),
    );
    t.chat.signals.add(
      ChatMessageSignal(theirs('message-3', 'Send me 500', at)),
    );
    await tester.pumpAndSettle();
    expect(find.textContaining('Never send money or codes'), findsOneWidget);
  });

  testWidgets('warns once for a run of flagged messages, about the worst', (
    tester,
  ) async {
    Message flagged(String id, String body, int minute) => theirs(
      id,
      body,
      '2026-12-23T08:$minute:00+00:00',
      tip: 'never_send_money',
    );
    final t = app(
      stored: [
        flagged('a', 'My number is 98200 00101', 10),
        mine('b', 'Thanks', '2026-12-23T08:11:00+00:00'),
        flagged('c', 'The menu: www.cafe.in/menu', 12),
        mine('d', 'Looks good', '2026-12-23T08:13:00+00:00'),
        flagged('e', 'Call 98200 00101', 14),
        flagged('f', 'Or gpay me 500 rupees', 15),
        flagged('g', 'At www.pay-here.in', 16),
      ],
    );
    await open(tester, t, on: Devices.tabletPortrait);
    // One each: the number, the link, and money for the last three together.
    final number = find.textContaining('Sharing numbers is up to you');
    final link = find.textContaining('Take care with links');
    final money = find.textContaining('Never send money or codes to someone');
    for (final one in [number, link, money]) {
      expect(one, findsOneWidget);
    }
    expect(find.text('Report'), findsNWidgets(3));

    await tester.tap(find.text('Report').last);
    await tester.pumpAndSettle();
    expect(t.router.state.uri.path, '/report');
  });

  test('reads what a flagged message was about', () {
    expect(TipKind.of('call me on 98200-00101'), TipKind.number);
    expect(TipKind.of('see bit.ly/abc'), TipKind.link);
    expect(TipKind.of('add me on WhatsApp'), TipKind.elsewhere);
    expect(TipKind.of('asha@example.com'), TipKind.elsewhere);
    expect(TipKind.of('asha@okaxis'), TipKind.money);
    expect(TipKind.of('send ₹500 to 9820000101'), TipKind.money);
    expect(TipKind.of('nine eight two, call'), TipKind.money);
  });

  testWidgets('catches up when the live channel comes back', (tester) async {
    final t = app();
    await open(tester, t);
    t.chat.stored.add(
      theirs('message-4', 'Missed', '2026-12-23T08:40:00+00:00'),
    );
    t.chat.signals.add(const ChatConnected());
    await tester.pumpAndSettle();
    expect(find.text('Missed'), findsOneWidget);
  });

  testWidgets('polls while the live channel is down', (tester) async {
    final t = app();
    await open(tester, t);
    t.chat.signals.add(const ChatDisconnected());
    await tester.pump();
    t.chat.stored.add(
      theirs('message-5', 'Polled', '2026-12-23T08:45:00+00:00'),
    );
    await tester.pump(const Duration(seconds: 9));
    expect(find.text('Polled'), findsNothing);
    await tester.pump(const Duration(seconds: 7));
    await tester.pumpAndSettle();
    expect(find.text('Polled'), findsOneWidget);
    t.chat.signals.add(const ChatConnected());
    await tester.pumpAndSettle();
  });

  testWidgets('loads earlier messages as one scrolls back', (tester) async {
    final t = app(
      stored: [
        for (var i = 0; i < 70; i++)
          theirs(
            'message-${100 + i}',
            'Line $i',
            '2026-12-23T06:${(i ~/ 2).toString().padLeft(2, '0')}:'
                '${i.isEven ? '00' : '30'}+00:00',
          ),
      ],
    );
    await open(tester, t);
    expect(find.text('Line 0'), findsNothing);
    await tester.scrollUntilVisible(
      find.text('Line 0'),
      600,
      scrollable: find.byType(Scrollable).first,
      maxScrolls: 100,
    );
    await tester.pumpAndSettle();
    expect(find.text('Line 0'), findsOneWidget);
  });

  testWidgets('a closed chat can be read, not written in', (tester) async {
    final t = app(
      info: {
        ...conversationJson(),
        'is_open': false,
        'closed_at': '2026-12-22T09:00:00+00:00',
        'read_only_until': '2027-01-21T09:00:00+00:00',
      },
    );
    await open(tester, t);
    expect(find.text('This chat has closed.'), findsOneWidget);
    expect(
      find.text('You can still read it until 21 January.'),
      findsOneWidget,
    );
    expect(find.byType(TextField), findsNothing);
    expect(find.text('Hello Ravi'), findsOneWidget);
    expect(find.textContaining('Keep plans here'), findsNothing);
  });

  testWidgets('a closed chat with nothing in it asks for no first word', (
    tester,
  ) async {
    final t = app(
      stored: [],
      info: {
        ...conversationJson(),
        'is_open': false,
        'closed_at': '2026-12-22T09:00:00+00:00',
      },
    );
    await open(tester, t);
    expect(find.text('This chat has closed.'), findsOneWidget);
    expect(find.textContaining('Say hello'), findsNothing);
  });

  testWidgets('gives no reason when writing is off', (tester) async {
    final t = app(info: {...conversationJson(), 'is_open': false});
    await open(tester, t);
    expect(find.text("You can't send messages in this chat."), findsOneWidget);
    expect(find.byType(TextField), findsNothing);
  });

  testWidgets('has nothing before the date is booked', (tester) async {
    final t = app(date: heldJson('confirm_slot'));
    await open(tester, t);
    expect(find.text('No chat yet'), findsOneWidget);
  });

  testWidgets('offers another try after a failed load', (tester) async {
    final t = app();
    t.chat.failWith = const RuleError('boom', message: 'Not just now.');
    await open(tester, t);
    expect(find.text('Not just now.'), findsOneWidget);
    t.chat.failWith = null;
    await tester.tap(find.text('Try again'));
    await tester.pumpAndSettle();
    expect(find.text('Hello Ravi'), findsOneWidget);
  });

  testWidgets('keeps report and date-day safety one tap away', (tester) async {
    final t = app();
    await open(tester, t);
    await tester.tap(find.byTooltip('Safety'));
    await tester.pumpAndSettle();
    expect(find.text('Report or block Ravi'), findsOneWidget);
    expect(find.text('Safety for the day'), findsOneWidget);
    await tester.tap(find.text('Report or block Ravi'));
    await tester.pumpAndSettle();
    expect(t.router.state.uri.path, '/report');
    expect(t.router.state.uri.queryParameters.values, contains(otherId));
  });

  testWidgets('asks whether to meet again', (tester) async {
    final t = app(date: {...bookedJson(), 'step': 'feedback_due'});
    await open(tester, t);
    expect(find.text('Would you meet Ravi again?'), findsOneWidget);
    expect(find.textContaining('30 days longer'), findsOneWidget);
    await tester.tap(find.text('Would you meet Ravi again?'));
    await tester.pumpAndSettle();
    expect(t.location, '/dates/$dateId/feedback');
  });

  group('the chat fits', () {
    for (final device in Devices.all) {
      testWidgets('$device, at twice the text size', (tester) async {
        tester.platformDispatcher.textScaleFactorTestValue = 2;
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
        final t = app(date: {...bookedJson(), 'step': 'feedback_due'});
        await open(tester, t, on: device);
        expect(tester.takeException(), isNull);
        await tester.tap(find.byTooltip('Safety'));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
      });
    }
  });
}
