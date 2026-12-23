import 'package:flutter_test/flutter_test.dart';
import 'package:mila/domain/event.dart';
import 'package:mila/features/events/application/event_rules.dart';

import '../../support/json.dart';

/// 2 January 2027, 6 to 9 PM in India; ages 23 to 35.
final _event = Event.fromJson(eventJson());

void main() {
  test('an event is ahead, then under way, then over', () {
    expect(phaseOf(_event, DateTime.utc(2027, 1, 2, 12, 29)), EventPhase.ahead);
    expect(
      phaseOf(_event, DateTime.utc(2027, 1, 2, 12, 30)),
      EventPhase.started,
    );
    expect(phaseOf(_event, DateTime.utc(2027, 1, 2, 15, 30)), EventPhase.over);
  });

  test('the door opens two hours before and shuts at the end', () {
    expect(doorIsOpen(_event, DateTime.utc(2027, 1, 2, 10, 29)), isFalse);
    expect(doorIsOpen(_event, DateTime.utc(2027, 1, 2, 10, 30)), isTrue);
    expect(doorIsOpen(_event, DateTime.utc(2027, 1, 2, 15, 30)), isFalse);
  });

  test('age counts whole years on the day in India', () {
    // 18:30 UTC is already the next day there.
    final eve = DateTime.utc(2027, 4, 1, 18, 30);
    expect(ageOn('1996-04-02', eve), 31);
    expect(ageOn('1996-04-02', eve.subtract(const Duration(minutes: 1))), 30);
  });

  test('a birthday before the event is not turned away early', () {
    final now = DateTime.utc(2026, 12, 23);
    // Twenty-two today, twenty-three on the night.
    expect(outsideAges(_event, '2003-12-30', now), isFalse);
    expect(outsideAges(_event, '2005-01-01', now), isTrue);
    expect(outsideAges(_event, '1980-01-01', now), isTrue);
    expect(outsideAges(_event, null, now), isFalse);
    expect(outsideAges(_event, 'not a date', now), isFalse);
  });
}
