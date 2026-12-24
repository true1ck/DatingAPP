/// Which notifications arrive. Safety check-ins always do.
library;

import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:mila/core/errors.dart';
import 'package:mila/core/notifications.dart';
import 'package:mila/core/platform/platform.dart';
import 'package:mila/data/providers.dart';
import 'package:mila/features/you/application/you.dart';
import 'package:mila/features/you/presentation/you_page.dart';
import 'package:mila/l10n/app_localizations.dart';
import 'package:mila/ui/mila_ui.dart';

class NotificationSettingsScreen extends ConsumerStatefulWidget {
  const new({super.key});

  @override
  ConsumerState<NotificationSettingsScreen> createState() =>
      _NotificationSettingsScreenState();
}

class _NotificationSettingsScreenState
    extends ConsumerState<NotificationSettingsScreen> {
  late final AppLifecycleListener _lifecycle;
  PushPermission? _permission;

  /// The choice on screen while it is saved, and after.
  NotificationSettings? _chosen;
  bool _saving = false;
  AppError? _error;

  @override
  void initState() {
    super.initState();
    // Permission may have changed in the phone's settings.
    _lifecycle = AppLifecycleListener(
      onResume: () => unawaited(_readPermission()),
    );
    unawaited(_readPermission());
  }

  @override
  void dispose() {
    _lifecycle.dispose();
    super.dispose();
  }

  Future<void> _readPermission() async {
    final permission = await ref.read(pushProvider).permission();
    if (mounted) setState(() => _permission = permission);
  }

  Future<void> _turnOn() async {
    final permission = await ref.read(deviceRegistrarProvider).enable();
    await ref.read(badgesProvider.notifier).refresh();
    if (mounted) setState(() => _permission = permission);
  }

  Future<void> _save(
    NotificationSettings before,
    NotificationSettings after,
  ) async {
    setState(() {
      _chosen = after;
      _saving = true;
      _error = null;
    });
    final repository = ref.read(accountRepositoryProvider);
    final badges = ref.read(badgesProvider.notifier);
    final result = await Result.guard(
      () => repository.saveNotificationSettings(after),
    );
    // Reminders on this phone follow the choice.
    if (result case Ok()) unawaited(badges.refresh());
    if (!mounted) return;
    setState(() {
      _saving = false;
      if (result case Failed(:final error)) {
        _chosen = before;
        _error = error;
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final permission = _permission;
    return YouPage(
      title: l10n.youNotificationsTitle,
      children: [
        if (permission != null) ...[
          MilaRow(
            title: l10n.youPhone,
            subtitle: switch (permission) {
              PushPermission.granted => l10n.youPhoneOn,
              PushPermission.notAsked => l10n.youPhoneNotAsked,
              PushPermission.denied => l10n.youPhoneDenied,
              PushPermission.unavailable => l10n.youPhoneNone,
            },
          ),
          if (permission == PushPermission.notAsked)
            Padding(
              padding: const EdgeInsets.only(top: 12, bottom: 4),
              child: MilaButton(
                label: l10n.youTurnOn,
                variant: MilaButtonVariant.outline,
                onPressed: () => unawaited(_turnOn()),
              ),
            ),
        ],
        Loaded<NotificationSettings>(
          value: ref.watch(notificationSettingsProvider),
          onRetry: () => ref.invalidate(notificationSettingsProvider),
          builder: (saved) {
            final settings = _chosen ?? saved;
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                SwitchRow(
                  title: l10n.youReminders,
                  subtitle: l10n.youRemindersHint,
                  value: settings.reminders,
                  onChanged: _saving
                      ? null
                      : (on) => unawaited(
                          _save(
                            settings,
                            NotificationSettings(
                              reminders: on,
                              events: settings.events,
                            ),
                          ),
                        ),
                ),
                SwitchRow(
                  title: l10n.youEventUpdates,
                  subtitle: l10n.youEventUpdatesHint,
                  value: settings.events,
                  onChanged: _saving
                      ? null
                      : (on) => unawaited(
                          _save(
                            settings,
                            NotificationSettings(
                              reminders: settings.reminders,
                              events: on,
                            ),
                          ),
                        ),
                ),
              ],
            );
          },
        ),
        if (_error case final error?) Problem(error),
        if (permission != null && permission != PushPermission.granted)
          Note(l10n.youTextsToo),
        Note(l10n.youAlwaysOn),
      ],
    );
  }
}
