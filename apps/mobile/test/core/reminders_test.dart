import 'dart:ui';

import 'package:flutter_test/flutter_test.dart';
import 'package:mila/core/formats.dart';
import 'package:mila/core/notifications.dart';
import 'package:mila/core/platform/platform.dart';
import 'package:mila/domain/date.dart';
import 'package:mila/l10n/app_localizations.dart';

import '../support/json.dart';

void main() {
  final l10n = lookupAppLocalizations(const Locale('en'));
  final now = DateTime.utc(2026, 12, 23, 9);
  final drop = DateTime.utc(2026, 12, 24, 14, 30);

  DateCard card({
    String startsAt = '2026-12-27T11:30:00+00:00',
    String step = 'booked',
    bool feedbackGiven = false,
  }) => DateCard.fromJson(
    dateCardJson(step: step, startsAt: startsAt, feedbackGiven: feedbackGiven),
  );

  List<Reminder> plan(
    List<DateCard> dates, {
    DateTime? at,
    bool pushOn = false,
    bool enabled = true,
  }) => planReminders(
    now: at ?? now,
    upcoming: dates,
    l10n: l10n,
    nextDrop: drop,
    pushOn: pushOn,
    enabled: enabled,
  );

  test('without push the phone reminds about everything', () {
    final reminders = {
      for (final reminder in plan([card()])) reminder.key: reminder,
    };
    expect(reminders.keys, [
      'drop',
      'daybefore:$dateId',
      'soon:$dateId',
      'checkin:$dateId',
      'feedback:$dateId',
    ]);
    // 27 December, 5 PM in India.
    expect(reminders['daybefore:$dateId']!.at, istToUtc(2026, 12, 26, 18));
    expect(reminders['soon:$dateId']!.at, DateTime.utc(2026, 12, 27, 9, 30));
    expect(
      reminders['checkin:$dateId']!.at,
      DateTime.utc(2026, 12, 27, 12, 15),
    );
    expect(reminders['checkin:$dateId']!.tag, 'checkin:$dateId');
    // A safety reminder is heard even with the date notifications turned down.
    expect(reminders['checkin:$dateId']!.channel, 'safety');
    expect(reminders['soon:$dateId']!.channel, 'dates');
    expect(reminders['feedback:$dateId']!.at, istToUtc(2026, 12, 28, 9));
    expect(reminders['daybefore:$dateId']!.body, contains('Corner Cafe'));
  });

  test('with push, or reminders off, only the check-in stays', () {
    for (final reminders in [
      plan([card()], pushOn: true),
      plan([card()], enabled: false),
    ]) {
      expect(reminders.map((r) => r.key), ['checkin:$dateId']);
    }
  });

  test('nothing in the past, and nothing for a date that is off', () {
    final later = plan([card()], at: DateTime.utc(2026, 12, 27, 12));
    expect(later.map((r) => r.key), ['checkin:$dateId', 'feedback:$dateId']);
    expect(plan([card(step: 'cancelled')], pushOn: true), isEmpty);
    expect(
      plan([card(feedbackGiven: true)]).map((r) => r.route),
      isNot(contains('/dates/$dateId/feedback')),
    );
  });
}
