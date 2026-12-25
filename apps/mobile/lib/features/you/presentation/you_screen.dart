/// The You tab: who you are here, matching on or off, and the way to
/// everything else.
library;

import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';
import 'package:mila/app/links.dart';
import 'package:mila/core/analytics.dart';
import 'package:mila/core/clock.dart';
import 'package:mila/core/config.dart';
import 'package:mila/core/errors.dart';
import 'package:mila/core/formats.dart';
import 'package:mila/core/notifications.dart';
import 'package:mila/core/photo_urls.dart';
import 'package:mila/core/session.dart';
import 'package:mila/core/stale.dart';
import 'package:mila/data/providers.dart';
import 'package:mila/data/standing.dart';
import 'package:mila/domain/enums.dart';
import 'package:mila/features/you/application/you.dart';
import 'package:mila/features/you/presentation/you_page.dart';
import 'package:mila/l10n/app_localizations.dart';
import 'package:mila/ui/mila_ui.dart';

class YouScreen extends ConsumerStatefulWidget {
  const new({super.key});

  @override
  ConsumerState<YouScreen> createState() => _YouScreenState();
}

class _YouScreenState extends ConsumerState<YouScreen> {
  bool _changing = false;
  AppError? _error;

  Future<void> _setMatching({required bool on}) async {
    String? reason;
    // Why is asked only where the answer is counted, and never insisted on.
    if (!on && ref.read(analyticsProvider).enabled) {
      final said = await showMilaSheet<({String? reason})>(
        context,
        closeLabel: AppLocalizations.of(context).coreClose,
        builder: (context) => const _PauseSheet(),
      );
      if (said == null || !mounted) return;
      reason = said.reason;
    }
    setState(() {
      _changing = true;
      _error = null;
    });
    final repository = ref.read(accountRepositoryProvider);
    final result = await Result.guard(() async {
      await repository.setPause(paused: !on);
      await ref.read(sessionProvider.notifier).refresh();
    });
    if (!mounted) return;
    if (result case Ok()) {
      ref.read(analyticsProvider).track(
        on ? AnalyticsEvent.unpaused : AnalyticsEvent.paused,
        {'reason': reason},
      );
      ref.read(listsStaleProvider.notifier).mark();
      ref.invalidate(meProvider);
    }
    setState(() {
      _changing = false;
      if (result case Failed(:final error)) _error = error;
    });
  }

  Future<void> _refresh() async {
    ref
      ..invalidate(meProvider)
      ..invalidate(myEmailProvider)
      ..invalidate(missedPauseProvider)
      ..invalidate(standingProvider)
      ..invalidate(myPhotosProvider)
      ..invalidate(receiptsProvider);
    await ref.read(badgesProvider.notifier).refresh();
    try {
      await ref.read(meProvider.future);
    } on AppError {
      // The page says so from the provider's state.
    }
  }

  void _signOut() => unawaited(
    showMilaSheet<void>(
      context,
      closeLabel: AppLocalizations.of(context).coreClose,
      builder: (sheet) {
        final l10n = AppLocalizations.of(sheet);
        return MilaSheet(
          title: l10n.youSignOutTitle,
          primaryAction: MilaButton(
            label: l10n.youSignOut,
            onPressed: () {
              final session = ref.read(sessionProvider.notifier);
              Navigator.of(sheet).pop();
              unawaited(session.signOut());
            },
          ),
          secondaryAction: MilaButton(
            label: l10n.youStay,
            variant: MilaButtonVariant.text,
            onPressed: () => Navigator.of(sheet).pop(),
          ),
          child: Note(l10n.youSignOutMessage),
        );
      },
    ),
  );

  void _go(String path) => unawaited(context.push(path));

  int? _age(String? birthDate) {
    final born = DateTime.tryParse(birthDate ?? '');
    if (born == null) return null;
    final today = toIst(ref.watch(clockProvider)());
    final before =
        today.month < born.month ||
        (today.month == born.month && today.day < born.day);
    return today.year - born.year - (before ? 1 : 0);
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final me = ref.watch(meProvider);
    final session = ref.watch(sessionProvider);
    final paused = session is SignedIn
        ? session.onboarding.state == OnboardingState.paused
        : me.value?.pausedAt != null;
    final badges = ref.watch(badgesProvider);
    // A missed date pauses introductions whatever this switch says.
    final missedUntil = ref.watch(missedPauseProvider).value;
    final standing = ref.watch(standingProvider).value;
    String day(DateTime at) =>
        DateFormat('EEEE d MMMM', l10n.localeName).format(toIst(at));
    final config = ref.watch(configProvider).value;
    final receipts =
        (config?.datePassEnabled ?? false) ||
        (ref.watch(receiptsProvider).value?.isNotEmpty ?? false);

    return MilaScaffold(
      onRefresh: _refresh,
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const SizedBox(height: 16),
          Loaded<OwnProfile>(
            value: me,
            onRetry: () => ref.invalidate(meProvider),
            rows: 2,
            builder: (profile) => _head(context, l10n, profile),
          ),
          const SizedBox(height: 16),
          SwitchRow(
            title: l10n.youMatching,
            subtitle: paused
                ? l10n.youMatchingOff
                : switch (missedUntil) {
                    final until?
                        when standing?.pauseReason ==
                            PauseReason.cancellations =>
                      l10n.youMatchingCancelled(day(until)),
                    final until? => l10n.youMatchingMissed(day(until)),
                    null => l10n.youMatchingOn,
                  },
            value: !paused,
            onChanged: _changing
                ? null
                : (on) => unawaited(_setMatching(on: on)),
          ),
          if (_error case final error?) Problem(error),
          if (standing?.newSelfie case final selfie?)
            MilaRow(
              title: l10n.youSelfieTitle,
              subtitle: selfie.waiting
                  ? l10n.youSelfieWaiting
                  : selfie.held
                  ? l10n.youSelfieHeld
                  : l10n.youSelfieDue(day(selfie.dueBy)),
              onTap: () => context.go(Paths.newSelfie),
            ),
          MilaRow(
            title: l10n.youMatters,
            onTap: () => _go(Paths.myPreferences),
          ),
          MilaRow(title: l10n.youAnswers, onTap: () => _go(Paths.answers)),
          MilaRow(title: l10n.youInvitesTitle, onTap: () => _go(Paths.invites)),
          MilaRow(
            title: l10n.youUpdatesTitle,
            subtitle: badges.updates > 0
                ? l10n.youUnread(badges.updates)
                : null,
            onTap: () => _go(Paths.updates),
          ),
          MilaRow(
            title: l10n.youNotificationsTitle,
            onTap: () => _go(Paths.notificationSettings),
          ),
          MilaRow(
            title: l10n.youEmailTitle,
            subtitle: switch (ref.watch(myEmailProvider).value) {
              MemberEmail(:final email?) => email,
              MemberEmail(available: true) => l10n.youEmailNone,
              _ => null,
            },
            onTap: () => _go(Paths.email),
          ),
          if (receipts)
            MilaRow(
              title: l10n.youReceiptsTitle,
              onTap: () => _go(Paths.receipts),
            ),
          MilaRow(title: l10n.youPrivacyTitle, onTap: () => _go(Paths.privacy)),
          MilaRow(title: l10n.youHelpSafety, onTap: () => _go(Paths.help)),
          const SizedBox(height: 16),
          MilaButton(
            label: l10n.youSignOut,
            variant: MilaButtonVariant.text,
            onPressed: _signOut,
          ),
          Center(
            child: Text(
              l10n.youVersion(ref.watch(appVersionProvider)),
              style: context.type.label.copyWith(color: context.colors.ink2),
            ),
          ),
        ],
      ),
    );
  }

  Widget _head(
    BuildContext context,
    AppLocalizations l10n,
    OwnProfile profile,
  ) {
    final photos = ref.watch(myPhotosProvider).value;
    final main = photos
        ?.where((photo) => photo.moderation != ModerationStatus.rejected)
        .firstOrNull;
    final image = main == null
        ? null
        : ref.watch(photoProvider((path: main.storagePath, small: true))).value;
    final city = ref
        .watch(citiesProvider)
        .value
        ?.where((city) => city.code == profile.cityCode)
        .firstOrNull
        ?.name;
    final age = _age(profile.birthDate);
    final session = ref.watch(sessionProvider);
    // Only approved members have passed the identity check.
    final verified = session is SignedIn && session.onboarding.state.isMember;
    final missing = [
      if (photos != null && photos.length < 6) l10n.youAddPhotos,
      if ((profile.jobTitle ?? '').isEmpty) l10n.youAddJob,
      if ((profile.education ?? '').isEmpty) l10n.youAddEducation,
      if (profile.heightCm == null) l10n.youAddHeight,
      if (profile.languages.isEmpty) l10n.youAddLanguages,
    ];

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        MergeSemantics(
          child: Row(
            children: [
              ExcludeSemantics(
                child: MilaThumb(
                  image: image,
                  size: 72,
                  circle: true,
                  initial: profile.firstName,
                ),
              ),
              const SizedBox(width: 16),
              Expanded(
                child: MilaHeading(
                  title: age == null
                      ? profile.firstName
                      : l10n.youNameAge(profile.firstName, '$age'),
                  subtitle: [
                    if (verified) l10n.coreVerified,
                    ?city,
                  ].join(' · '),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 16),
        MilaRow(title: l10n.youEdit, onTap: () => _go(Paths.edit)),
        MilaRow(
          title: l10n.youPreview,
          onTap: () => _go(Paths.editPart('preview')),
        ),
        if (missing.isNotEmpty)
          MilaRow(
            title: l10n.youFinish,
            subtitle: l10n.youFinishHint(missing.join(', ')),
            onTap: () => _go(Paths.edit),
          ),
      ],
    );
  }
}

/// Pops with the reason chosen, if any; null when matching is left on.
class _PauseSheet extends StatefulWidget {
  const new();

  @override
  State<_PauseSheet> createState() => _PauseSheetState();
}

class _PauseSheetState extends State<_PauseSheet> {
  String? _reason;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final reasons = {
      'busy': l10n.youPauseBusy,
      'seeing_someone': l10n.youPauseSeeing,
      'break': l10n.youPauseBreak,
      'introductions': l10n.youPauseIntros,
      'other': l10n.youPauseOther,
    };
    return MilaSheet(
      title: l10n.youPauseTitle,
      primaryAction: MilaButton(
        label: l10n.youPauseConfirm,
        onPressed: () => Navigator.of(context).pop((reason: _reason)),
      ),
      secondaryAction: MilaButton(
        label: l10n.youPauseKeep,
        variant: MilaButtonVariant.text,
        onPressed: () => Navigator.of(context).pop(),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Note(l10n.youPauseWhy),
          for (final MapEntry(:key, :value) in reasons.entries)
            RadioRow(
              title: value,
              selected: key == _reason,
              onTap: () =>
                  setState(() => _reason = key == _reason ? null : key),
            ),
        ],
      ),
    );
  }
}
