/// Push registration, the reminders the phone schedules itself, and unread
/// counts. Opening a tapped notification is in `app/lifecycle.dart`.
library;

import 'dart:ui' show Locale;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:mila/core/clock.dart';
import 'package:mila/core/config.dart';
import 'package:mila/core/errors.dart';
import 'package:mila/core/formats.dart';
import 'package:mila/core/logger.dart';
import 'package:mila/core/platform/platform.dart';
import 'package:mila/data/providers.dart';
import 'package:mila/l10n/app_localizations.dart';

/// Pushes after which onboarding is read again.
const onboardingPushKinds = {
  'verified',
  'verification_failed',
  'profile_approved',
  'profile_changes',
  'waitlist_admitted',
  // The privacy notice changed: the member is asked to agree to it.
  'notice_changed',
};

/// Told when staff suspend an account or lift that: what is on screen is old.
const accountPushKinds = {'account_suspended', 'account_restored'};

final deviceRegistrarProvider = Provider<DeviceRegistrar>(
  (ref) => DeviceRegistrar(
    ref.watch(pushProvider),
    () => ref.read(deviceRepositoryProvider),
    ref.watch(appVersionProvider),
  ),
);

/// Keeps the server's copy of this phone's push token.
final class DeviceRegistrar {
  new(this._push, this._repository, this._version);

  final PushService _push;
  final DeviceRepository Function() _repository;
  final String _version;
  String? _registered;

  /// After sign-in, on a new token, and after permission is given.
  Future<void> register([String? refreshed]) async {
    if (!_push.available) return;
    try {
      if (await _push.permission() != PushPermission.granted) return;
      final token = refreshed ?? await _push.token();
      if (token == null) return;
      await _repository().register(
        token: token,
        platform: _push.platform,
        appVersion: _version,
      );
      _registered = token;
    } on Exception catch (error) {
      logError('push registration', error);
    }
  }

  /// Asks the member, then registers if they agree.
  Future<PushPermission> enable() async {
    final permission = await _push.requestPermission();
    await register();
    return permission;
  }

  /// Before sign-out, while the session still works.
  Future<void> unregister() async {
    if (!_push.available) return;
    try {
      final token = _registered ?? await _push.token();
      if (token != null) await _repository().unregister(token);
    } on Exception catch (error) {
      // The server drops tokens that stop working.
      logError('push unregistration', error);
    }
    _registered = null;
  }
}

/// The reminders that should be scheduled now. With push on, only the safety
/// check-in stays on the phone as a second path.
List<Reminder> planReminders({
  required DateTime now,
  required List<DateCard> upcoming,
  required AppLocalizations l10n,
  DateTime? nextDrop,
  bool pushOn = false,
  bool enabled = true,
}) {
  final reminders = <Reminder>[];
  final optional = enabled && !pushOn;

  void add(Reminder reminder) {
    if (reminder.at.isAfter(now)) reminders.add(reminder);
  }

  if (optional && nextDrop != null) {
    add(
      Reminder(
        key: 'drop',
        at: nextDrop,
        title: l10n.coreReminderDropTitle,
        body: l10n.coreReminderDropBody,
        route: '/intros',
        channel: 'introductions',
      ),
    );
  }

  final booked = [
    for (final date in upcoming)
      if (date.slot != null &&
          (date.step == DateStep.booked || date.step == DateStep.today))
        date,
  ]..sort((a, b) => a.slot!.startsAt.compareTo(b.slot!.startsAt));

  var checkinPlanned = false;
  for (final date in booked) {
    final slot = date.slot!;
    final id = date.dateId;
    final day = toIst(slot.startsAt);
    if (optional) {
      add(
        Reminder(
          key: 'daybefore:$id',
          at: istToUtc(day.year, day.month, day.day - 1, 18),
          title: l10n.coreReminderDayBeforeTitle,
          body: l10n.coreReminderDayBeforeBody(
            slot.venue.name,
            formatTime(slot.startsAt),
          ),
          route: '/dates/$id',
          channel: 'dates',
        ),
      );
      add(
        Reminder(
          key: 'soon:$id',
          at: slot.startsAt.subtract(const Duration(hours: 2)),
          title: l10n.coreReminderSoonTitle,
          body: l10n.coreReminderSoonBody(slot.venue.name),
          route: '/dates/$id',
          channel: 'dates',
        ),
      );
    }
    // Always on, whatever the reminder switch says. One at a time: it shares
    // the server push's tag, so the member sees only one of the two.
    final checkinAt = slot.startsAt.add(const Duration(minutes: 45));
    if (!checkinPlanned &&
        date.checkin?.answeredAt == null &&
        checkinAt.isAfter(now)) {
      checkinPlanned = true;
      add(
        Reminder(
          key: 'checkin:$id',
          at: checkinAt,
          title: l10n.coreReminderCheckinTitle,
          body: l10n.coreReminderCheckinBody,
          route: '/dates/$id/today',
          channel: 'safety',
          tag: 'checkin:$id',
        ),
      );
    }
    if (optional && !date.feedbackGiven) {
      add(
        Reminder(
          key: 'feedback:$id',
          at: istToUtc(day.year, day.month, day.day + 1, 9),
          title: l10n.coreReminderFeedbackTitle,
          body: l10n.coreReminderFeedbackBody,
          route: '/dates/$id/feedback',
          channel: 'dates',
        ),
      );
    }
  }
  return reminders;
}

/// A date whose check-in waits for an answer, which the app puts in front of
/// the member whatever they opened it for.
final class CheckinDue {
  const new({required this.dateId, required this.from, required this.until});

  final String dateId;
  final DateTime from;

  /// Staff have taken it up long before this.
  final DateTime until;

  bool at(DateTime now) => !now.isBefore(from) && now.isBefore(until);

  /// The first of [dates] still to be checked in on.
  static CheckinDue? of(DateList dates, DateTime now) {
    for (final date in dates.upcoming) {
      final checkin = date.checkin;
      final start = date.slot?.startsAt;
      if (date.status != DateStatus.booked ||
          start == null ||
          checkin == null ||
          checkin.answeredAt != null) {
        continue;
      }
      final until = start.add(const Duration(hours: 12));
      if (now.isBefore(until)) {
        return CheckinDue(
          dateId: date.dateId,
          from: checkin.dueAt,
          until: until,
        );
      }
    }
    return null;
  }
}

/// Unread counts for the tab bar and the updates row, and a check-in that
/// waits.
final class Badges {
  const new({this.dates = 0, this.updates = 0, this.checkin});

  final CheckinDue? checkin;

  final int dates;

  /// Unread among the newest page of notifications.
  final int updates;
}

final badgesProvider = NotifierProvider<BadgesNotifier, Badges>(
  BadgesNotifier.new,
);

class BadgesNotifier extends Notifier<Badges> {
  int _reads = 0;

  @override
  Badges build() => const Badges();

  /// For members: reads dates and notifications again and reschedules the
  /// reminders. Failures leave things as they were.
  Future<void> refresh() async {
    final read = ++_reads;
    try {
      final dates = await ref.read(datesRepositoryProvider).dates();
      if (read != _reads) return;
      final checkin = CheckinDue.of(dates, ref.read(clockProvider)());
      state = Badges(
        dates: dates.unread,
        updates: state.updates,
        checkin: checkin,
      );
      await _remind(dates, read);
      final updates = await ref.read(accountRepositoryProvider).notifications();
      if (read != _reads) return;
      state = Badges(
        dates: dates.unread,
        updates: updates.where((n) => !n.read).length,
        checkin: checkin,
      );
    } on AppError catch (error) {
      logError('badges', error);
    }
  }

  void reset() {
    _reads++;
    state = const Badges();
  }

  Future<void> _remind(DateList dates, int read) async {
    final push = ref.read(pushProvider);
    final pushOn =
        push.available && await push.permission() == PushPermission.granted;
    DateTime? nextDrop;
    var enabled = true;
    try {
      nextDrop = (await ref.read(introsRepositoryProvider).week()).nextDropAt;
      enabled =
          (await ref.read(accountRepositoryProvider).notificationSettings())
              .reminders;
    } on AppError catch (error) {
      logError('reminder settings', error);
    }
    if (read != _reads) return;
    try {
      await ref
          .read(remindersProvider)
          .replaceAll(
            planReminders(
              now: ref.read(clockProvider)(),
              upcoming: dates.upcoming,
              l10n: lookupAppLocalizations(const Locale('en')),
              nextDrop: nextDrop,
              pushOn: pushOn,
              enabled: enabled,
            ),
          );
    } on Exception catch (error) {
      logError('scheduling reminders', error);
    }
  }
}
