import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mila/core/errors.dart';
import 'package:mila/core/platform/platform.dart';
import 'package:mila/data/providers.dart';
import 'package:mila/ui/mila_ui.dart';

import '../../support/app.dart';
import '../../support/devices.dart';
import '../../support/json.dart';
import '../../support/surfaces.dart';

Future<void> _open(
  WidgetTester tester,
  TestApp app,
  String path, {
  Device? on,
}) async {
  await app.pump(tester, on: on);
  app.router.go(path);
  await tester.pumpAndSettle();
}

Future<void> _show(WidgetTester tester, Finder finder) async {
  await tester.ensureVisible(finder);
  await tester.pumpAndSettle();
}

Future<void> _tap(WidgetTester tester, Finder finder) async {
  await _show(tester, finder);
  await tester.tap(finder);
  await tester.pumpAndSettle();
}

bool _enabled(WidgetTester tester, String label) => tester
    .widget<ButtonStyleButton>(
      find.ancestor(
        of: find.text(label),
        matching: find.byWidgetPredicate((w) => w is ButtonStyleButton),
      ),
    )
    .enabled;

NotificationItem _item({
  String id = 'n1',
  String kind = 'date_booked',
  String title = 'Your date is booked',
  String? route = '/dates/$dateId',
  bool read = false,
}) => NotificationItem.fromJson({
  'id': id,
  'kind': kind,
  'title': title,
  'body': 'Saturday at five.',
  'route': route,
  'at': '2026-12-22T10:00:00+00:00',
  'read': read,
});

MyReport _report() => MyReport.fromJson(const {
  'id': 'abcdef12-0000-4000-8000-000000000000',
  'context_type': 'intro',
  'category': 'scam',
  'details': null,
  'status': 'in_review',
  'created_at': '2026-12-20T10:00:00+00:00',
});

ConsentRecord _consent(String purpose, {required bool granted}) =>
    ConsentRecord.fromJson({
      'purpose': purpose,
      'granted': granted,
      'notice_version': 'v2',
      'at': '2026-12-01T10:00:00+00:00',
    });

PaymentRecord _payment() => PaymentRecord.fromJson(
  place: 'Corner Cafe',
  startsAt: DateTime.utc(2027, 1, 2, 12, 30),
  const {
    'id': 'payment-1',
    'date_id': dateId,
    'event_id': null,
    'purpose': 'date_pass',
    'amount_paise': 39900,
    'status': 'refunded',
    'invoice_number': 'M-0001',
    'created_at': '2026-12-20T10:00:00+00:00',
    'updated_at': '2026-12-20T10:00:00+00:00',
  },
  refunds: [
    RefundRecord.fromJson(const {
      'id': 'refund-1',
      'payment_id': 'payment-1',
      'amount_paise': 39900,
      'reason': 'cancelled',
      'status': 'processed',
      'created_at': '2026-12-21T10:00:00+00:00',
    }),
  ],
);

void main() {
  testWidgets('an email is added by typing back the code sent to it', (
    tester,
  ) async {
    final app = TestApp.member();
    await _open(tester, app, '/you');
    expect(find.text('Add one for receipts and notices'), findsOneWidget);
    await _tap(tester, find.text('Your email'));
    expect(_enabled(tester, 'Send a code'), isFalse);
    await tester.enterText(find.byType(EditableText), 'asha@example.test');
    await tester.pumpAndSettle();
    await _tap(tester, find.text('Send a code'));
    expect(app.account.calls, contains('startEmail asha@example.test'));
    expect(
      find.textContaining('We sent a code to asha@example.test'),
      findsOneWidget,
    );

    app.account.codeError = const RuleError(
      'code_invalid',
      message: "That isn't the code.",
    );
    await tester.enterText(find.byType(EditableText).first, '000000');
    await tester.pumpAndSettle();
    await _tap(tester, find.text('Confirm'));
    expect(find.text("That isn't the code."), findsOneWidget);

    await _tap(tester, find.text('Confirm'));
    expect(app.account.calls, contains('confirmEmail 000000'));
    expect(find.text('We write to asha@example.test.'), findsOneWidget);

    await _tap(tester, find.text('Remove my email'));
    expect(app.account.calls, contains('removeEmail'));
    expect(find.textContaining('We write to'), findsNothing);
  });

  testWidgets('where no email is sent, none is asked for', (tester) async {
    final app = TestApp.member()
      ..account.email = {'email': null, 'pending': null, 'available': false};
    await _open(tester, app, '/you/email');
    expect(find.text("Email isn't switched on here yet."), findsOneWidget);
    expect(find.byType(EditableText), findsNothing);
  });

  group('the You tab', () {
    testWidgets('shows who you are and the way to everything', (tester) async {
      final app = TestApp.member();
      await _open(tester, app, '/you');

      expect(find.text('Asha, 30'), findsOneWidget);
      expect(find.text('Verified · Pune'), findsOneWidget);
      expect(
        find.textContaining('more photos, job, education'),
        findsOneWidget,
      );
      for (final row in [
        'Edit profile',
        'See your profile as others do',
        'What matters to you',
        'Your interview answers',
        'Invites',
        'Updates',
        'Notifications',
        'Privacy',
        'Help and safety',
        'Sign out',
        'Version 1.0.0',
      ]) {
        expect(find.text(row), findsWidgets, reason: row);
      }
      // The pass is off and nothing was ever paid.
      expect(find.text('Receipts'), findsNothing);
    });

    testWidgets('receipts show once something was paid', (tester) async {
      final app = TestApp.member();
      app.payments.records = [_payment()];
      await _open(tester, app, '/you');

      await _tap(tester, find.text('Receipts'));
      expect(find.text('₹399 for a date'), findsOneWidget);
      // The same word the page it opens uses, and what it was for.
      expect(find.textContaining('Receipt M-0001'), findsOneWidget);
      expect(
        find.textContaining('Corner Cafe, Sat, 2 Jan at 6:00 PM'),
        findsOneWidget,
      );
      expect(find.textContaining('Refund of ₹399 on'), findsOneWidget);
    });

    testWidgets('a receipt says what was paid for and can be saved', (
      tester,
    ) async {
      final app = TestApp.member();
      app.payments
        ..records = [_payment()]
        ..written = Receipt.fromJson(const {
          'payment_id': 'payment-1',
          'receipt_number': 'MILA/26-27/000001',
          'tax_invoice': true,
          'paid_at': '2026-12-20T10:00:00+00:00',
          'amount_paise': 39900,
          'status': 'refunded',
          'method': 'upi',
          'reference': 'pay_abc',
          'purpose': 'date_pass',
          'starts_at': '2026-12-27T11:30:00+00:00',
          'venue': {
            'id': 'v1',
            'name': 'Corner Cafe',
            'address': '1 Test Road, Indiranagar',
            'area': 'Indiranagar',
          },
          'seller': {
            'name': 'Test Legal Entity',
            'address': '1 Registered Road',
            'gstin': '29ABCDE1234F1Z5',
          },
          'gst_rate_bps': 1800,
          'taxable_paise': 33814,
          'gst_paise': 6086,
          'refunds': [
            {
              'amount_paise': 39900,
              'status': 'processed',
              'at': '2026-12-21T10:00:00+00:00',
            },
          ],
        });
      await _open(tester, app, '/you/receipts');
      await _tap(tester, find.text('₹399 for a date'));

      expect(find.text('Tax invoice'), findsOneWidget);
      expect(find.text('MILA/26-27/000001'), findsOneWidget);
      expect(find.text('Test Legal Entity\n1 Registered Road'), findsOneWidget);
      expect(find.text('20 December 2026, 3:30 PM'), findsOneWidget);
      // The area is in the address already, and is not said twice.
      expect(
        find.text(
          'Date pass\n27 December 2026, 5:00 PM\nCorner Cafe\n'
          '1 Test Road, Indiranagar',
        ),
        findsOneWidget,
      );
      await _show(tester, find.text('GST at 18%'));
      expect(find.text('₹60.86'), findsOneWidget);

      await _tap(tester, find.text('Share or save'));
      expect(app.sharer.shared.single, contains('MILA-26-27-000001'));
    });

    testWidgets('pausing stops new introductions', (tester) async {
      final app = TestApp.member();
      await _open(tester, app, '/you');
      app.onboarding.current = Onboarding.fromJson(
        onboardingJson('paused', '/intros'),
      );

      await _tap(tester, find.text('Matching'));

      expect(app.account.calls, contains('setPause true'));
      expect(
        find.text("Paused. You won't get new introductions."),
        findsOneWidget,
      );
    });

    testWidgets("a missed date's pause is said beside the switch", (
      tester,
    ) async {
      final app = TestApp.member();
      app.intros.weekIntros = WeekIntros.fromJson({
        ...weekJson(),
        'paused_until': '2027-01-07T09:00:00+00:00',
      });
      await _open(tester, app, '/you');

      expect(
        find.text(
          'Paused until Thursday 7 January, after a date was marked as missed.',
        ),
        findsOneWidget,
      );
      expect(find.text('On. You can get new introductions.'), findsNothing);
    });

    testWidgets('a pause that did not happen says why', (tester) async {
      final app = TestApp.member();
      await _open(tester, app, '/you');
      app.account.failWith = const NetworkError();

      await _tap(tester, find.text('Matching'));

      expect(find.textContaining('No connection'), findsOneWidget);
      expect(find.text('On. You can get new introductions.'), findsOneWidget);
    });

    testWidgets('signing out asks first', (tester) async {
      final app = TestApp.member();
      await _open(tester, app, '/you');

      await _tap(tester, find.text('Sign out'));
      expect(find.text('Sign out?'), findsOneWidget);
      await _tap(tester, find.text('Sign out').last);

      expect(app.location, '/welcome');
    });
  });

  group('updates', () {
    testWidgets('empty', (tester) async {
      await _open(tester, TestApp.member(), '/you/updates');
      expect(find.text('Nothing yet.'), findsOneWidget);
    });

    testWidgets('new ones are marked read and lead where they say', (
      tester,
    ) async {
      final app = TestApp.member();
      app.account.items = [_item()];
      await _open(tester, app, '/you/updates');

      expect(find.textContaining('New · '), findsOneWidget);
      expect(app.account.calls, contains('markNotificationsRead all'));
      await _tap(tester, find.text('Your date is booked'));
      expect(app.location, '/dates/$dateId');
    });

    testWidgets('older ones can be shown', (tester) async {
      final app = TestApp.member();
      app.account.items = [
        for (var i = 0; i < 30; i++) _item(id: 'n$i', title: 'Note $i'),
      ];
      await _open(tester, app, '/you/updates');
      app.account.items = [_item(id: 'old', title: 'The oldest', read: true)];

      await _tap(tester, find.text('Show older'));

      await _show(tester, find.text('The oldest'));
      expect(find.text('Show older'), findsNothing);
    });

    testWidgets('a failed load can be tried again', (tester) async {
      final app = TestApp.member();
      await app.pump(tester);
      app.account.failWith = const ServerError(retryable: false);
      app.router.go('/you/updates');
      await tester.pumpAndSettle();

      app.account
        ..failWith = null
        ..items = [_item()];
      await _tap(tester, find.text('Try again'));
      expect(find.text('Your date is booked'), findsOneWidget);
    });
  });

  group('a device with no notifications', () {
    for (final (status, words) in [
      (
        PushPermission.unavailable,
        "This device can't show notifications from Mila. Without the phone "
            'app, we text you about introductions, dates and messages.',
      ),
      (
        PushPermission.notAsked,
        'Notifications are off. While no phone of yours takes them, we text '
            'you about introductions, dates and messages.',
      ),
    ]) {
      testWidgets('is told it gets texts, and what turns them off ($status)', (
        tester,
      ) async {
        final app = TestApp.member();
        app.push.status = status;
        await _open(tester, app, '/you/notifications');

        expect(find.text(words), findsOneWidget);
        expect(
          find.text('The switches above cover those texts too.'),
          findsOneWidget,
        );
      });
    }
  });

  group('notification settings', () {
    testWidgets('saves a choice, and puts it back if it fails', (tester) async {
      final app = TestApp.member();
      await _open(tester, app, '/you/notifications');
      expect(find.text('Notifications are on.'), findsOneWidget);
      expect(find.text('Safety check-ins are always on.'), findsOneWidget);

      await _tap(tester, find.text('Reminders'));
      expect(app.account.settings.reminders, isFalse);

      app.account.failWith = const NetworkError();
      await _tap(tester, find.text('Events'));
      expect(find.textContaining('No connection'), findsOneWidget);
      expect(app.account.settings.events, isTrue);
    });

    testWidgets('asks for permission when not yet asked', (tester) async {
      final app = TestApp.member()..push.status = PushPermission.notAsked;
      await _open(tester, app, '/you/notifications');

      app.push.status = PushPermission.granted;
      await _tap(tester, find.text('Turn on notifications'));
      expect(find.text('Notifications are on.'), findsOneWidget);
    });
  });

  group('invites', () {
    testWidgets('makes one and shares the link', (tester) async {
      final app = TestApp.member();
      app.account.inviteList = [
        InviteRecord.fromJson(const {
          'code': 'USED01',
          'redeemed_at': '2026-12-10T00:00:00+00:00',
          'expires_at': '2026-12-15T00:00:00+00:00',
          'created_at': '2026-12-01T00:00:00+00:00',
        }),
      ];
      await _open(tester, app, '/you/invites');
      expect(find.text('3 invites left.'), findsOneWidget);
      expect(find.textContaining('Used on'), findsOneWidget);

      await _tap(tester, find.text('Invite someone'));

      expect(app.account.calls, contains('createInvite'));
      expect(app.sharer.shared.single, contains('https://site.test/i/INVITE1'));
    });

    testWidgets('none left', (tester) async {
      final app = TestApp.member();
      app.profile.profile = OwnProfile.fromJson({
        ...profileJson(),
        'invites_left': 0,
      });
      await _open(tester, app, '/you/invites');

      expect(find.text('No invites left.'), findsOneWidget);
      expect(find.text("You haven't invited anyone."), findsOneWidget);
      // Nothing that looks like it could be pressed.
      expect(find.text('Invite someone'), findsNothing);
    });

    testWidgets('a code that cannot be shared or copied is pointed to', (
      tester,
    ) async {
      final app = TestApp.member();
      app.sharer.outcome = ShareOutcome.failed;
      await _open(tester, app, '/you/invites');

      await _tap(tester, find.text('Invite someone'));
      await tester.pumpAndSettle(const Duration(seconds: 1));

      expect(find.textContaining("Couldn't share or copy it"), findsOneWidget);
      // The button is free again.
      await _tap(tester, find.text('Invite someone'));
      await tester.pumpAndSettle(const Duration(seconds: 1));
      expect(app.account.calls.where((c) => c == 'createInvite'), hasLength(2));
    });

    testWidgets('a double tap makes one invite', (tester) async {
      final app = TestApp.member();
      await _open(tester, app, '/you/invites');
      final button = find.text('Invite someone');
      await _show(tester, button);
      final at = tester.getCenter(button);

      await tester.tapAt(at);
      await tester.pump(const Duration(milliseconds: 160));
      await tester.tapAt(at);
      await tester.pumpAndSettle(const Duration(seconds: 1));

      expect(app.account.calls.where((c) => c == 'createInvite'), hasLength(1));
      expect(app.sharer.shared, hasLength(1));
    });
  });

  group('privacy', () {
    testWidgets('private photos and optional consents', (tester) async {
      final app = TestApp.member();
      app.consent.records = [_consent('marketing', granted: true)];
      await _open(tester, app, '/you/privacy');

      await _tap(tester, find.text('Keep my photos private'));
      expect(app.profile.calls, isNotEmpty);
      expect(app.account.calls, contains('setPrivatePhotos true'));

      await _tap(tester, find.text('News and offers'));
      expect(app.consent.calls, contains('setConsent marketing false'));
      await _tap(tester, find.text('Usage data'));
      expect(app.consent.calls, contains('setConsent analytics true'));
    });

    testWidgets('names who to complain to', (tester) async {
      final app = TestApp.member();
      await _open(tester, app, '/you/privacy');

      await _tap(tester, find.text('Officer'));
      expect(app.hosted.opened.single.toString(), 'mailto:officer@site.test');
    });

    testWidgets('a copy of my data is asked for', (tester) async {
      final app = TestApp.member();
      await _open(tester, app, '/you/privacy');

      app.account.export = ExportStatus.fromJson(const {
        'request_id': 'export-1',
        'status': 'pending',
      });
      await _tap(tester, find.text('Request my data'));

      expect(app.account.calls, contains('requestExport'));
      expect(
        find.text('Your copy is being prepared. It will appear here.'),
        findsOneWidget,
      );
    });

    testWidgets('a copy that becomes ready appears by itself', (tester) async {
      final app = TestApp.member();
      app.account.export = ExportStatus.fromJson(const {
        'request_id': 'export-1',
        'status': 'processing',
      });
      await _open(tester, app, '/you/privacy');
      expect(find.text('Download'), findsNothing);

      app.account.export = ExportStatus.fromJson(const {
        'request_id': 'export-1',
        'status': 'done',
        'expires_at': '2026-12-30T10:00:00+00:00',
      });
      await tester.pump(const Duration(seconds: 11));
      await tester.pumpAndSettle();

      expect(find.text('Download'), findsOneWidget);
      // Nothing more to wait for, so it stops asking.
      final asked = app.account.calls.where((c) => c == 'exportStatus').length;
      await tester.pump(const Duration(seconds: 30));
      expect(app.account.calls.where((c) => c == 'exportStatus').length, asked);
    });

    testWidgets('a ready copy is downloaded', (tester) async {
      final app = TestApp.member();
      app.account.export = ExportStatus.fromJson(const {
        'request_id': 'export-1',
        'status': 'done',
        'expires_at': '2026-12-30T10:00:00+00:00',
      });
      await _open(tester, app, '/you/privacy');

      await _tap(tester, find.text('Download'));

      expect(app.account.calls, contains('exportDownloadUrl export-1'));
      expect(app.hosted.opened.single.toString(), 'https://site.test/export');
    });
  });

  group('deleting the account', () {
    testWidgets('says when it is erased, as the settings have it', (
      tester,
    ) async {
      final app = TestApp.member()
        ..config.config = PublicConfig.fromJson({
          ...configJson(),
          'data_handling': {...handlingJson(), 'delete_days': 14},
        });
      await _open(tester, app, '/you/privacy/delete');
      expect(find.textContaining('erased after 14 days'), findsOneWidget);
    });

    testWidgets('claims no number of days it was not told', (tester) async {
      final app = TestApp.member()
        ..config.config = PublicConfig.fromJson({
          ...configJson()..remove('data_handling'),
        });
      await _open(tester, app, '/you/privacy/delete');
      expect(find.textContaining('erased later'), findsOneWidget);
    });
  });

  group('blocked people', () {
    testWidgets('unblocks after asking', (tester) async {
      final app = TestApp.member();
      app.safety.blocked = [
        BlockedMember.fromJson(const {
          'id': otherId,
          'first_name': 'Ravi',
          'blocked_at': '2026-12-20T10:00:00+00:00',
        }),
      ];
      await _open(tester, app, '/you/privacy/blocked');

      await _tap(tester, find.text('Unblock'));
      expect(find.text('Unblock Ravi?'), findsOneWidget);
      app.safety.blocked = [];
      await _tap(tester, find.text('Unblock').last);

      expect(app.safety.calls, contains('unblock $otherId'));
      expect(find.text("You haven't blocked anyone."), findsOneWidget);
    });
  });

  group('deleting the account', () {
    testWidgets('takes the word however a keyboard capitalises it', (
      tester,
    ) async {
      final app = TestApp.member();
      await _open(tester, app, '/you/privacy/delete');
      for (final (typed, enough) in [
        ('delete', true),
        ('Delete ', true),
        ('delet', false),
      ]) {
        await tester.enterText(find.byType(EditableText), typed);
        await tester.pumpAndSettle();
        expect(_enabled(tester, 'Delete my account'), enough, reason: typed);
      }
    });

    testWidgets('the box for the word is in sight at large text', (
      tester,
    ) async {
      tester.platformDispatcher.textScaleFactorTestValue = 2;
      addTearDown(tester.platformDispatcher.clearAllTestValues);
      final app = TestApp.member();
      await _open(
        tester,
        app,
        '/you/privacy/delete',
        on: const Device('360x740', Size(360, 740)),
      );
      final box = tester.getRect(find.byType(EditableText));
      final button = tester.getRect(
        find.widgetWithText(MilaButton, 'Delete my account'),
      );
      expect(box.top, greaterThan(0));
      expect(box.bottom, lessThanOrEqualTo(button.top));
    });

    testWidgets('needs the word, then says when it is erased', (tester) async {
      final app = TestApp.member();
      await _open(tester, app, '/you/privacy/delete');
      expect(_enabled(tester, 'Delete my account'), isFalse);
      // Restoring does not bring these back, so it is said before.
      expect(
        find.textContaining('Your introductions and chats close for good'),
        findsOneWidget,
      );

      await tester.enterText(find.byType(EditableText), 'DELETE');
      await tester.pumpAndSettle();
      await _tap(tester, find.text('Delete my account').last);

      expect(app.account.calls, contains('deleteAccount false'));
      expect(find.text('Your account is closed.'), findsOneWidget);
      expect(find.textContaining('erased on 22 January'), findsOneWidget);

      await _tap(tester, find.text('Done'));
      expect(app.location, '/welcome');
    });

    testWidgets('says what becomes of a date pass, where passes are sold', (
      tester,
    ) async {
      const rule =
          "A date pass isn't refunded if that date starts within 6 hours.";
      final free = TestApp.member();
      await _open(tester, free, '/you/privacy/delete');
      expect(find.text(rule), findsNothing);

      final app = TestApp.member();
      app.config.config = PublicConfig.fromJson(configJson(datePass: true));
      await tester.pumpWidget(const SizedBox.shrink());
      await _open(tester, app, '/you/privacy/delete');
      expect(find.text(rule), findsOneWidget);
    });

    testWidgets('asks once more when a date is near', (tester) async {
      final app = TestApp.member();
      await _open(tester, app, '/you/privacy/delete');
      await tester.enterText(find.byType(EditableText), 'DELETE');
      await tester.pumpAndSettle();
      app.account.failWith = const RuleError('active_date_soon');
      await _tap(tester, find.text('Delete my account').last);

      expect(
        find.text('You have a date soon. Deleting now cancels it.'),
        findsOneWidget,
      );
      app.account.failWith = null;
      await _tap(tester, find.text('Delete and cancel my date'));
      expect(app.account.calls, contains('deleteAccount true'));
    });
  });

  group('help', () {
    testWidgets('numbers come first and work offline', (tester) async {
      final app = TestApp.member();
      app.safety.reports = [_report()];
      await _open(tester, app, '/you/help');
      app.network.add(false);
      await tester.pumpAndSettle();

      await tester.tap(find.text('Call 112'));
      expect(app.dialler.called, ['112']);
      expect(find.textContaining('team'), findsNothing);
      await _show(tester, find.text('Being reviewed · R-ABCDEF12'));
    });

    testWidgets('contact support gives a reference', (tester) async {
      final app = TestApp.member();
      await _open(tester, app, '/you/help/contact');
      expect(_enabled(tester, 'Send message'), isFalse);

      // An appeal is offered only where there is something to appeal.
      expect(find.text('Appeal a decision'), findsNothing);
      await _tap(tester, find.text('Safety'));
      expect(find.text('Call 112'), findsOneWidget);
      expect(find.text('We reply within 24 hours.'), findsOneWidget);
      await _show(tester, find.byType(EditableText));
      await tester.enterText(find.byType(EditableText), 'Something happened.');
      await tester.pumpAndSettle();
      await _tap(tester, find.text('Send message'));

      expect(app.account.calls, contains('contactSupport safety'));
      expect(find.text('Your reference is S-0001.'), findsOneWidget);
    });

    testWidgets('a message with no topic says what is missing', (tester) async {
      final app = TestApp.member();
      await _open(tester, app, '/you/help/contact');
      const missing = "Choose what it's about to send this.";
      expect(find.text(missing), findsNothing);

      await _show(tester, find.byType(EditableText));
      await tester.enterText(find.byType(EditableText), 'Something happened.');
      await tester.pumpAndSettle();
      expect(find.text(missing), findsOneWidget);
      expect(_enabled(tester, 'Send message'), isFalse);

      await _tap(tester, find.text('Safety'));
      expect(find.text(missing), findsNothing);
      expect(_enabled(tester, 'Send message'), isTrue);
    });

    testWidgets('a double tap on Send does not press Done', (tester) async {
      final app = TestApp.member();
      await _open(tester, app, '/you/help/contact');
      await _tap(tester, find.text('A complaint'));
      await _show(tester, find.byType(EditableText));
      await tester.enterText(find.byType(EditableText), 'Something happened.');
      await tester.pumpAndSettle();
      await _show(tester, find.text('Send message'));

      final send = tester.getCenter(find.text('Send message'));
      await tester.tapAt(send);
      await tester.pump(const Duration(milliseconds: 400));
      // "Done" is here now.
      expect(tester.getCenter(find.text('Done')), send);
      await tester.tapAt(send);
      await tester.pumpAndSettle();

      expect(find.text('Your reference is S-0001.'), findsOneWidget);
      expect(app.location, '/you/help/contact');
    });

    testWidgets('a message that did not go offers email', (tester) async {
      final app = TestApp.member();
      // On the smallest screen: the reason is beside the button.
      await _open(tester, app, '/you/help/contact', on: Devices.small);
      await _tap(tester, find.text('A complaint'));
      await _show(tester, find.byType(EditableText));
      await tester.enterText(find.byType(EditableText), 'Something happened.');
      await tester.pumpAndSettle();
      app.account.failWith = const ServerError(
        retryable: false,
        code: 'server_outdated',
      );
      await _tap(tester, find.text('Send message'));

      expect(
        find.text('You can also write to help@site.test.').hitTestable(),
        findsOneWidget,
      );
      expect(app.location, '/you/help/contact');
    });
  });

  group('your messages', () {
    Map<String, Object?> thread({String status = 'open'}) => {
      'reference': 'ML-ABC123',
      'topic': 'payment',
      'status': status,
      'created_at': '2026-12-20T10:00:00+00:00',
      'messages': [
        {
          'from': 'you',
          'body': 'I was charged twice.',
          'at': '2026-12-20T10:00:00+00:00',
        },
        {
          'from': 'mila',
          'body': 'Which day was it?',
          'at': '2026-12-21T10:00:00+00:00',
        },
      ],
    };

    testWidgets('are kept under Help, and can be answered', (tester) async {
      final app = TestApp.member();
      app.account.threads = [thread(status: 'closed')];
      await _open(tester, app, '/you/help');
      await _tap(tester, find.text('Your messages'));
      expect(app.router.state.uri.path, '/you/help/messages');
      expect(find.text('Payments and refunds'), findsOneWidget);
      expect(find.text('Mila: Which day was it?'), findsOneWidget);

      await _tap(tester, find.text('Payments and refunds'));
      expect(app.router.state.uri.path, '/you/help/messages/ML-ABC123');
      expect(find.text('I was charged twice.'), findsOneWidget);
      expect(find.text('Which day was it?'), findsOneWidget);
      expect(find.textContaining('A reply opens it again'), findsOneWidget);
      expect(_enabled(tester, 'Send reply'), isFalse);

      await _show(tester, find.byType(EditableText));
      await tester.enterText(find.byType(EditableText), ' On Friday. ');
      await tester.pumpAndSettle();
      await _tap(tester, find.text('Send reply'));
      expect(app.account.calls, contains('replySupport ML-ABC123 On Friday.'));
      expect(find.text('On Friday.'), findsOneWidget);
      expect(find.text("Sent. We'll answer here."), findsOneWidget);
      expect(find.textContaining('A reply opens it again'), findsNothing);
    });

    testWidgets('say so when there are none', (tester) async {
      await _open(tester, TestApp.member(), '/you/help/messages');
      expect(find.text("You haven't written to us."), findsOneWidget);
    });

    testWidgets('keep a reply that was refused', (tester) async {
      final app = TestApp.member();
      app.account.threads = [thread()];
      await _open(tester, app, '/you/help/messages/ML-ABC123');
      await _show(tester, find.byType(EditableText));
      await tester.enterText(find.byType(EditableText), 'On Friday.');
      await tester.pumpAndSettle();
      app.account.failWith = const RuleError(
        'rate_limited',
        message: "You've sent several messages today.",
      );
      await _tap(tester, find.text('Send reply'));
      expect(find.text("You've sent several messages today."), findsOneWidget);
      expect(find.text('On Friday.'), findsOneWidget);
    });

    testWidgets('open from the answer in Updates', (tester) async {
      final app = TestApp.member();
      app.account
        ..items = [
          _item(kind: 'staff_message', title: 'Mila', route: '/you/updates'),
        ]
        ..threads = [thread()];
      await _open(tester, app, '/you/updates');
      await _tap(tester, find.text('Mila'));
      expect(app.location, '/you/help/messages');
    });

    testWidgets('one about a date opens the date', (tester) async {
      final app = TestApp.member();
      app.account.items = [
        _item(kind: 'staff_message', title: 'Mila'),
        _item(id: 'n2', kind: 'report_update', title: 'Decided'),
      ];
      await _open(tester, app, '/you/updates');
      await _tap(tester, find.text('Mila'));
      expect(app.location, '/dates/$dateId');
      app.router.go('/you/updates');
      await tester.pumpAndSettle();
      await _tap(tester, find.text('Decided'));
      expect(app.location, '/dates/$dateId');
    });
  });

  group('fits every window', () {
    for (final device in [
      Devices.small,
      Devices.phone,
      Devices.foldFlat,
      Devices.landscape,
    ]) {
      for (final scale in [1.0, 2.0]) {
        testWidgets('$device at $scale', (tester) async {
          tester.platformDispatcher.textScaleFactorTestValue = scale;
          addTearDown(tester.platformDispatcher.clearAllTestValues);
          final semantics = tester.ensureSemantics();
          final app = TestApp.member();
          app.payments.records = [_payment()];
          app.safety.reports = [_report()];
          app.account
            ..threads = [
              {
                'reference': 'ML-ABC123',
                'topic': 'grievance',
                'status': 'closed',
                'created_at': '2026-12-20T10:00:00+00:00',
                'messages': [
                  {
                    'from': 'mila',
                    'body': 'A long answer that takes a few lines to say.',
                    'at': '2026-12-21T10:00:00+00:00',
                  },
                ],
              },
            ]
            ..items = [_item()]
            ..inviteList = [
              InviteRecord.fromJson(const {
                'code': 'OPEN01',
                'redeemed_at': null,
                'expires_at': '2027-01-15T00:00:00+00:00',
                'created_at': '2026-12-01T00:00:00+00:00',
              }),
            ]
            ..export = ExportStatus.fromJson(const {
              'request_id': 'export-1',
              'status': 'done',
              'expires_at': '2026-12-30T10:00:00+00:00',
            });
          app.safety.blocked = [
            BlockedMember.fromJson(const {
              'id': otherId,
              'first_name': 'Ravi',
              'blocked_at': '2026-12-20T10:00:00+00:00',
            }),
          ];
          await app.pump(tester, on: device);
          for (final path in [
            '/you',
            '/you/updates',
            '/you/notifications',
            '/you/invites',
            '/you/receipts',
            '/you/privacy',
            '/you/privacy/blocked',
            '/you/privacy/delete',
            '/you/help',
            '/you/help/contact',
            '/you/help/messages',
            '/you/help/messages/ML-ABC123',
          ]) {
            app.router.go(path);
            await tester.pumpAndSettle();
            expect(tester.takeException(), isNull, reason: path);
            expectNoBareText(tester);
            await expectLater(
              tester,
              meetsGuideline(labeledTapTargetGuideline),
            );
          }
          semantics.dispose();
        });
      }
    }
  });
}
