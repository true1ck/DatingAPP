/// Date cards in each state, shaped as the server sends them.
library;

import 'package:mila/domain/date.dart';
import 'package:mila/domain/json.dart';

import '../../support/json.dart';

Json cardJson(
  String step, {
  String status = 'pending_slot',
  Map<String, Object?> more = const {},
}) => {
  ...dateCardJson(step: step, status: status),
  'slot': null,
  'payment': null,
  'conversation_id': null,
  'chat_open': false,
  'book_by': '2026-12-24T14:30:00+00:00',
  'cancel_policy': {
    'can_cancel': true,
    'refund_if_i_cancel_now': 'not_applicable',
    'free_until': null,
  },
  ...more,
};

/// A time is held for one of the two.
Json heldJson(
  String step, {
  String payer = 'nobody',
  String status = 'pending_slot',
}) => cardJson(
  step,
  status: status,
  more: {
    'slot': slotJson(),
    'held_by_me': step == 'wait_for_other',
    'held_until': '2026-12-23T14:30:00+00:00',
    'payer': payer,
  },
);

Json bookedJson({bool paid = false}) => {
  ...dateCardJson(),
  'payer': 'nobody',
  'payment': paid
      ? {
          'payment_id': 'payment-1',
          'amount_paise': 39900,
          'currency': 'INR',
          'status': 'captured',
          'receipt_number': 'M-1',
          'refund': null,
        }
      : null,
  'cancel_policy': {
    'can_cancel': true,
    'refund_if_i_cancel_now': paid ? 'full' : 'not_applicable',
    'free_until': paid ? '2026-12-27T05:30:00+00:00' : null,
  },
};

DateCard card(Json json) => DateCard.fromJson(json);

DateList dateList({
  List<Json> upcoming = const [],
  List<Json> past = const [],
}) => DateList.fromJson({'upcoming': upcoming, 'past': past});

DateOptions options(Json date, [List<Json>? slots]) => DateOptions.fromJson({
  'date': date,
  'options':
      slots ??
      [
        slotJson(),
        {
          ...slotJson(startsAt: '2026-12-28T13:00:00+00:00'),
          'slot_id': 'slot-2',
          'venue': {
            ...venueJson(),
            'id': 'venue-2',
            'name': 'Leaf and Bean',
            'first_date_menu': 'Two coffees and a shared plate',
          },
          'my_travel_minutes': 35,
        },
      ],
});
