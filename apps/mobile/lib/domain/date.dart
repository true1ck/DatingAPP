/// Cafés, slots and dates (api.md section 5).
library;

import 'package:mila/domain/json.dart';
import 'package:mila/domain/person.dart';
import 'package:mila/domain/safety.dart';

export 'package:mila/domain/person.dart' show Person, Picture;
export 'package:mila/domain/safety.dart' show Checkin, CheckinAnswer;

final class Venue {
  new fromJson(Json json)
    : id = json['id']! as String,
      name = json['name']! as String,
      address = json['address'] as String? ?? '',
      area = json['area'] as String? ?? '',
      lat = asDoubleOrNull(json['lat']),
      lng = asDoubleOrNull(json['lng']),
      firstDateMenu = json['first_date_menu'] as String?,
      photoUrl = json['photo_url'] as String?;

  final String id;
  final String name;
  final String address;
  final String area;
  final double? lat;
  final double? lng;
  final String? firstDateMenu;

  /// An absolute public URL.
  final String? photoUrl;

  /// The street address, with the area when the address doesn't already say it.
  String get fullAddress {
    if (area.isEmpty || address.toLowerCase().contains(area.toLowerCase())) {
      return address;
    }
    return address.isEmpty ? area : '$address, $area';
  }
}

final class Slot {
  new fromJson(Json json)
    : slotId = json['slot_id']! as String,
      venue = Venue.fromJson(asJson(json['venue'])),
      startsAt = asTime(json['starts_at']),
      durationMin = asInt(json['duration_min']),
      myTravelMinutes = asIntOrNull(json['my_travel_minutes']),
      available = json['available'] == true,
      busy = json['busy'] == true;

  final String slotId;
  final Venue venue;
  final DateTime startsAt;
  final int durationMin;
  final int? myTravelMinutes;
  final bool available;

  /// The member has another date around then.
  final bool busy;
}

enum DateStatus implements Wire {
  pendingSlot('pending_slot'),
  pendingPayment('pending_payment'),
  booked('booked'),
  cancelled('cancelled'),
  completed('completed'),
  noShow('no_show'),
  unknown('unknown');

  new(this.wire);

  @override
  final String wire;
}

/// Every date screen is driven by this; `status` is for display only.
enum DateStep implements Wire {
  chooseSlot('choose_slot'),
  waitForOther('wait_for_other'),
  confirmSlot('confirm_slot'),
  pay('pay'),
  waitForPayment('wait_for_payment'),
  noSlotsYet('no_slots_yet'),
  booked('booked'),
  today('today'),
  feedbackDue('feedback_due'),
  completed('completed'),
  noShow('no_show'),
  cancelled('cancelled'),
  unknown('unknown');

  new(this.wire);

  @override
  final String wire;
}

enum Payer implements Wire {
  me('me'),
  other('other'),
  nobody('nobody'),
  firstToPick('first_to_pick'),
  unknown('unknown');

  new(this.wire);

  @override
  final String wire;
}

enum PaymentStatus implements Wire {
  created('created'),
  authorized('authorized'),
  captured('captured'),
  failed('failed'),
  refunded('refunded'),
  partiallyRefunded('partially_refunded'),
  unknown('unknown');

  new(this.wire);

  @override
  final String wire;
}

enum RefundStatus implements Wire {
  pending,
  processed,
  failed,
  unknown;

  @override
  String get wire => name;
}

final class RefundSummary {
  new fromJson(Json json)
    : amountPaise = asInt(json['amount_paise']),
      status = wire(RefundStatus.values, json['status'], RefundStatus.unknown);

  final int amountPaise;
  final RefundStatus status;
}

/// The member's own payment for a date.
final class DatePayment {
  new fromJson(Json json)
    : paymentId = json['payment_id'] as String?,
      amountPaise = asInt(json['amount_paise']),
      currency = json['currency'] as String? ?? 'INR',
      status = wireOrNull(PaymentStatus.values, json['status']),
      receiptNumber = json['receipt_number'] as String?,
      refund = json['refund'] == null
          ? null
          : RefundSummary.fromJson(asJson(json['refund']));

  final String? paymentId;
  final int amountPaise;
  final String currency;
  final PaymentStatus? status;
  final String? receiptNumber;
  final RefundSummary? refund;
}

/// What `cancel_date` will do, and what the app must tell it back as
/// `expected_refund`.
enum RefundIfCancel implements Wire {
  full('full'),
  none('none'),
  notApplicable('not_applicable'),
  unknown('unknown');

  new(this.wire);

  @override
  final String wire;
}

final class CancelPolicy {
  new fromJson(Json json)
    : canCancel = json['can_cancel'] == true,
      refundIfICancelNow = wire(
        RefundIfCancel.values,
        json['refund_if_i_cancel_now'],
        RefundIfCancel.unknown,
      ),
      freeUntil = asTimeOrNull(json['free_until']);

  final bool canCancel;
  final RefundIfCancel refundIfICancelNow;
  final DateTime? freeUntil;
}

enum CancelledBy implements Wire {
  me('me'),
  other('other'),
  venue('venue'),
  mila('mila'),
  lapsed('lapsed'),

  /// The member's own account was closed.
  myAccount('my_account'),

  /// The introduction closed before any time was agreed.
  closed('closed'),
  unknown('unknown');

  new(this.wire);

  @override
  final String wire;
}

/// The time a café took back, while another is being chosen.
final class WithdrawnTime {
  new fromJson(Json json)
    : startsAt = asTime(json['starts_at']),
      venue = json['venue'] as String? ?? '';

  final DateTime startsAt;
  final String venue;
}

/// How the time that was held came to be free again.
enum ReleasedHow implements Wire {
  /// The other said it did not work.
  declined,

  /// The other took back their own pick.
  tookBack,
  lapsed,
  unknown;

  @override
  String get wire => this == tookBack ? 'took_back' : name;
}

/// A time the other person let go, or that ran out, while another is chosen.
final class ReleasedTime {
  new fromJson(Json json)
    : startsAt = asTime(json['starts_at']),
      venue = json['venue'] as String? ?? '',
      how = wire(ReleasedHow.values, json['how'], ReleasedHow.unknown);

  final DateTime startsAt;
  final String venue;
  final ReleasedHow how;
}

/// Who did not come.
enum MissedBy implements Wire {
  them,
  me,
  unknown;

  @override
  String get wire => name;
}

/// What became of saying so.
enum MissedState implements Wire {
  /// Said of the member, and their side is awaited.
  asked,
  checking,
  confirmed,

  /// Looked into, and nothing was held against them.
  closed,
  unknown;

  @override
  String get wire => name;
}

/// A date that did not happen as planned (`step` is then `no_show`).
final class Missed {
  new fromJson(Json json)
    : by = wire(MissedBy.values, json['by'], MissedBy.unknown),
      state = wire(MissedState.values, json['state'], MissedState.unknown),
      canContest = json['can_contest'] == true,
      answerBy = asTimeOrNull(json['answer_by']),
      answered = json['answered'] == true,
      wasThere = json['was_there'] as bool?,
      checkedIn = json['checked_in'] == true,
      pausedUntil = asTimeOrNull(json['paused_until']);

  final MissedBy by;
  final MissedState state;

  /// Until when an `asked` member can give their side.
  final DateTime? answerBy;

  /// The member can still say whether they were there.
  final bool canContest;

  /// They have told us about this date.
  final bool answered;

  /// What they said of themselves, when asked.
  final bool? wasThere;

  /// They checked in on the day.
  final bool checkedIn;

  /// New introductions are paused until then because of this date.
  final DateTime? pausedUntil;
}

final class DateCard {
  new fromJson(Json json)
    : dateId = json['date_id']! as String,
      introId = json['intro_id']! as String,
      other = Person.fromJson(asJson(json['other'])),
      status = wire(DateStatus.values, json['status'], DateStatus.unknown),
      step = wire(DateStep.values, json['step'], DateStep.unknown),
      slot = json['slot'] == null ? null : Slot.fromJson(asJson(json['slot'])),
      heldByMe = json['held_by_me'] as bool?,
      heldUntil = asTimeOrNull(json['held_until']),
      bookBy = asTimeOrNull(json['book_by']),
      payer = wire(Payer.values, json['payer'], Payer.unknown),
      payment = json['payment'] == null
          ? null
          : DatePayment.fromJson(asJson(json['payment'])),
      conversationId = json['conversation_id'] as String?,
      chatOpen = json['chat_open'] == true,
      unread = asIntOrNull(json['unread']) ?? 0,
      cancelledBy = json['cancelled_by'] == null
          ? null
          : wire(CancelledBy.values, json['cancelled_by'], CancelledBy.unknown),
      withdrawn = json['withdrawn'] == null
          ? null
          : WithdrawnTime.fromJson(asJson(json['withdrawn'])),
      released = json['released'] == null
          ? null
          : ReleasedTime.fromJson(asJson(json['released'])),
      onHold = json['on_hold'] == true,
      missed = json['missed'] == null
          ? null
          : Missed.fromJson(asJson(json['missed'])),
      cancelPolicy = CancelPolicy.fromJson(asJson(json['cancel_policy'])),
      checkin = json['checkin'] == null
          ? null
          : Checkin.fromJson(asJson(json['checkin'])),
      feedbackGiven = json['feedback_given'] == true,
      meetAgain = json['meet_again'] == true,
      createdAt = asTime(json['created_at']);

  /// Met, missed or cancelled: nothing more happens with it.
  bool get isOver =>
      step == DateStep.completed ||
      step == DateStep.noShow ||
      step == DateStep.cancelled;

  /// Still to be arranged: no time, café or payment is settled.
  bool get isBeingArranged => switch (step) {
    DateStep.chooseSlot ||
    DateStep.waitForOther ||
    DateStep.confirmSlot ||
    DateStep.pay ||
    DateStep.waitForPayment ||
    DateStep.noSlotsYet => true,
    _ => false,
  };

  final String dateId;
  final String introId;
  final Person other;
  final DateStatus status;
  final DateStep step;
  final Slot? slot;
  final bool? heldByMe;
  final DateTime? heldUntil;
  final DateTime? bookBy;
  final Payer payer;
  final DatePayment? payment;
  final String? conversationId;
  final bool chatOpen;
  final int unread;
  final CancelledBy? cancelledBy;
  final WithdrawnTime? withdrawn;
  final ReleasedTime? released;

  /// Nothing can be picked, confirmed or paid for now; the server says no why.
  final bool onHold;
  final Missed? missed;
  final CancelPolicy cancelPolicy;
  final Checkin? checkin;
  final bool feedbackGiven;

  /// Both said they would meet again.
  final bool meetAgain;
  final DateTime createdAt;
}

/// `get_dates`.
final class DateList {
  new fromJson(Json json)
    : upcoming = asList(json['upcoming'], DateCard.fromJson),
      past = asList(json['past'], DateCard.fromJson);

  final List<DateCard> upcoming;
  final List<DateCard> past;

  int get unread =>
      [...upcoming, ...past].fold(0, (total, date) => total + date.unread);
}

/// `get_date_options` and `request_new_times`: zero to two times.
final class DateOptions {
  new fromJson(Json json)
    : date = DateCard.fromJson(asJson(json['date'])),
      options = asList(json['options'], Slot.fromJson),
      newTimesLeft = asIntOrNull(json['new_times_left']),
      changedByOther = json['changed_by_other'] == true;

  final DateCard date;
  final List<Slot> options;

  /// How often other times may still be asked for.
  final int? newTimesLeft;

  /// The times on offer changed because the other person asked for others.
  final bool changedByOther;
}

/// `book_date`.
final class BookResult {
  new fromJson(Json json)
    : date = DateCard.fromJson(asJson(json['date'])),
      needsPayment = json['needs_payment'] == true;

  final DateCard date;

  /// True only when this member has to pay now.
  final bool needsPayment;
}

/// `cancel_date`.
final class CancelResult {
  new fromJson(Json json)
    : date = DateCard.fromJson(asJson(json['date'])),
      refund = wire(
        RefundIfCancel.values,
        json['refund'],
        RefundIfCancel.unknown,
      );

  final DateCard date;
  final RefundIfCancel refund;
}
