import 'package:flutter_test/flutter_test.dart';
import 'package:mila/app/bootstrap.dart';
import 'package:mila/core/analytics.dart';
import 'package:sentry_flutter/sentry_flutter.dart';

void main() {
  test('nothing is sent before the member agrees, or after', () async {
    final sent = <Map<String, Object>>[];
    final analytics = Analytics(
      (payload) async => sent.add(payload),
      () => DateTime.utc(2026, 12, 23),
    )..track(AnalyticsEvent.appOpened);
    expect(sent, isEmpty);

    analytics
      ..start('member-1')
      ..track(AnalyticsEvent.introAnswered, {
        'kind': 'yes',
        'has_note': true,
        'hours_to_answer': 3,
        // Not on the list, and free text.
        'note': 'I liked your answer',
        'target_type': 'two words',
      })
      ..stop()
      ..track(AnalyticsEvent.appOpened);

    expect(sent.single['event'], 'intro_answered');
    expect(sent.single['distinct_id'], 'member-1');
    expect(sent.single['properties'], {
      'kind': 'yes',
      'has_note': true,
      'hours_to_answer': 3,
    });
  });

  test('without settings there is no analytics', () {
    final analytics = Analytics(null, DateTime.now)..start('member-1');
    expect(analytics.enabled, isFalse);
  });

  test('crash reports lose phone numbers, addresses and breadcrumbs', () {
    final event = scrubEvent(
      SentryEvent(
        message: SentryMessage('call +91 98765 43210'),
        exceptions: [
          SentryException(type: 'x', value: 'mail asha@example.com'),
        ],
        breadcrumbs: [Breadcrumb(message: 'GET /x?phone=9876543210')],
      ),
      Hint(),
    );
    expect(event.message!.formatted, 'call [phone]');
    expect(event.exceptions!.single.value, 'mail [address]');
    expect(event.breadcrumbs, isNull);
  });
}
