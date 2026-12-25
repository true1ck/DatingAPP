import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mila/app/links.dart';
import 'package:mila/core/config.dart';
import 'package:mila/core/env.dart';
import 'package:mila/core/error_text.dart';
import 'package:mila/core/errors.dart';
import 'package:mila/core/platform/platform.dart';
import 'package:mila/core/session.dart';
import 'package:mila/data/providers.dart';
import 'package:mila/features/consent/application/changes.dart';
import 'package:mila/features/consent/application/notice.dart';
import 'package:mila/features/consent/presentation/again_cards.dart';
import 'package:mila/features/consent/presentation/safety_card.dart';
import 'package:mila/l10n/app_localizations.dart';
import 'package:mila/ui/mila_ui.dart';

/// The notice and what is agreed to. Before sign-in the choice is kept in
/// memory and recorded right after the code is confirmed (ADR 0001).
class ConsentScreen extends ConsumerStatefulWidget {
  const new({super.key});

  @override
  ConsumerState<ConsentScreen> createState() => _ConsentScreenState();
}

class _ConsentScreenState extends ConsumerState<ConsentScreen> {
  final _chosen = <ConsentPurpose>{};
  bool _busy = false;
  Object? _error;

  /// The switch nothing can go on without, which starts below the fold.
  final GlobalKey _core = GlobalKey();

  void _showCore() => Scrollable.ensureVisible(
    _core.currentContext!,
    alignment: 0.5,
    duration: MilaMotion.of(context, MilaMotion.sheet),
  );

  @override
  void initState() {
    super.initState();
    final session = ref.read(sessionProvider);
    final pending = ref.read(pendingSignupProvider);
    if (session is SignedOut) {
      // Back from the phone step, the switches are as they were left.
      _chosen.addAll(pending.purposes);
    } else {
      unawaited(_keepEarlierChoices());
    }
  }

  /// Agreeing again must not switch off what was switched on before.
  Future<void> _keepEarlierChoices() async {
    try {
      final records = await ref.read(consentRepositoryProvider).consents();
      if (!mounted) return;
      setState(() {
        for (final record in records) {
          final purpose = record.purpose;
          if (record.granted &&
              purpose != null &&
              purpose != ConsentPurpose.coreService) {
            _chosen.add(purpose);
          }
        }
      });
    } on AppError {
      // They can still choose.
    }
  }

  Future<void> _agree(String version) async {
    final signedOut = ref.read(sessionProvider) is SignedOut;
    if (signedOut) {
      ref.read(pendingSignupProvider.notifier).agree(version, {..._chosen});
      context.go(Paths.phone);
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await ref
          .read(consentRepositoryProvider)
          .accept(noticeVersion: version, purposes: {..._chosen});
      ref.read(signupErrorProvider.notifier).report(null);
      await ref.read(sessionProvider.notifier).redeemPendingCode();
      if (mounted) await goToNextStep(context, ref);
    } on AppError catch (error) {
      if (error.code == 'notice_outdated') {
        await ref.read(configProvider.notifier).refresh();
      }
      if (mounted) setState(() => _error = error);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _set(ConsentPurpose purpose, {required bool granted}) => setState(() {
    granted ? _chosen.add(purpose) : _chosen.remove(purpose);
  });

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final config = ref.watch(configProvider).value;
    final signedOut = ref.watch(
      sessionProvider.select((session) => session is SignedOut),
    );
    final askedAgain = ref.watch(
      sessionProvider.select(
        (session) => session is SignedIn && session.onboarding.mustAgreeAgain,
      ),
    );
    final signedIn = ref.watch(
      sessionProvider.select((session) => session is SignedIn),
    );
    final changes = ref.watch(noticeChangesProvider).value ?? const [];
    // Someone who has agreed before is told why they are here.
    final again = askedAgain || changes.isNotEmpty;
    final signupError = ref.watch(signupErrorProvider);
    final hasCode = ref.watch(
      pendingSignupProvider.select((pending) => pending.code != null),
    );
    final version = config?.consentNoticeVersion ?? '';
    final outdated = noticeIsNewer(config?.noticeWordsVersion ?? '');
    final back = signedOut ? (hasCode ? Paths.join : Paths.welcome) : null;
    final error = _error ?? signupError;

    final signOut = MilaButton(
      label: l10n.consentSignOut,
      variant: MilaButtonVariant.text,
      expand: false,
      onPressed: () => unawaited(ref.read(sessionProvider.notifier).signOut()),
    );

    if (outdated) {
      return MilaScaffold(
        onBack: back == null ? null : () => context.go(back),
        backLabel: l10n.consentBack,
        trailing: signedOut ? null : signOut,
        footer: MilaButton(
          label: l10n.consentCheckAgain,
          onPressed: () =>
              unawaited(ref.read(configProvider.notifier).refresh()),
        ),
        body: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            MilaHeading(
              title: l10n.consentOutdatedTitle,
              subtitle: l10n.consentOutdatedBody,
            ),
            if (again) ChangesCard(changes: changes, held: askedAgain),
            if (askedAgain) const SafetyCard(),
            if (signedIn) const WithoutAgreeing(),
            if (_storeUrl(config) case final url?)
              Padding(
                padding: const EdgeInsets.only(top: 20),
                child: Align(
                  alignment: AlignmentDirectional.centerStart,
                  child: MilaButton(
                    label: l10n.consentUpdate,
                    variant: MilaButtonVariant.outline,
                    expand: false,
                    onPressed: () =>
                        unawaited(ref.read(hostedPageProvider).open(url)),
                  ),
                ),
              ),
          ],
        ),
      );
    }

    return PopScope(
      canPop: back == null,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && back != null) context.go(back);
      },
      child: MilaScaffold(
        onBack: back == null ? null : () => context.go(back),
        backLabel: l10n.consentBack,
        trailing: signedOut ? null : signOut,
        footer: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (error != null)
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: Semantics(
                  liveRegion: true,
                  child: Text(
                    errorText(error, l10n),
                    style: context.type.small.copyWith(
                      color: context.colors.danger,
                    ),
                  ),
                ),
              ),
            // A greyed button alone does not say what it is waiting for.
            if (!_chosen.contains(ConsentPurpose.coreService))
              Padding(
                padding: const EdgeInsets.only(bottom: 4),
                child: MilaButton(
                  label: l10n.consentNeedsCore,
                  variant: MilaButtonVariant.text,
                  onPressed: _showCore,
                ),
              ),
            MilaButton(
              label: l10n.consentAgree,
              loading: _busy,
              onPressed: _chosen.contains(ConsentPurpose.coreService)
                  ? () => unawaited(_agree(version))
                  : null,
            ),
          ],
        ),
        body: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            MilaHeading(
              title: again ? l10n.consentChangedHeading : l10n.consentHeading,
            ),
            if (again) ChangesCard(changes: changes, held: askedAgain),
            if (askedAgain) const SafetyCard(),
            if (again) const WithoutAgreeing(),
            const SizedBox(height: 8),
            ..._notice(context, config),
            Align(
              alignment: AlignmentDirectional.centerStart,
              child: MilaButton(
                label: l10n.consentReadFull,
                variant: MilaButtonVariant.text,
                expand: false,
                onPressed: () =>
                    unawaited(context.push(Paths.legal('privacy'))),
              ),
            ),
            // Someone new, who has an account and nothing agreed yet.
            if (signedIn && !again) const WithoutAgreeing(),
            const SizedBox(height: 16),
            SwitchRow(
              key: _core,
              title: l10n.consentCoreTitle,
              subtitle: l10n.consentCoreBody,
              value: _chosen.contains(ConsentPurpose.coreService),
              onChanged: (value) =>
                  _set(ConsentPurpose.coreService, granted: value),
            ),
            SwitchRow(
              title: l10n.consentAnalyticsTitle,
              subtitle: l10n.consentAnalyticsBody,
              value: _chosen.contains(ConsentPurpose.analytics),
              onChanged: (value) =>
                  _set(ConsentPurpose.analytics, granted: value),
            ),
            SwitchRow(
              title: l10n.consentMarketingTitle,
              subtitle: l10n.consentMarketingBody,
              value: _chosen.contains(ConsentPurpose.marketing),
              onChanged: (value) =>
                  _set(ConsentPurpose.marketing, granted: value),
            ),
            SwitchRow(
              title: l10n.consentResearchTitle,
              subtitle: l10n.consentResearchBody,
              value: _chosen.contains(ConsentPurpose.research),
              onChanged: (value) =>
                  _set(ConsentPurpose.research, granted: value),
            ),
          ],
        ),
      ),
    );
  }

  List<Widget> _notice(BuildContext context, PublicConfig? config) {
    final l10n = AppLocalizations.of(context);
    final colors = context.colors;
    final type = context.type;
    Widget title(String text) => Padding(
      padding: const EdgeInsets.only(top: 18, bottom: 6),
      child: Semantics(
        header: true,
        child: Text(text, style: type.bodyStrong.copyWith(color: colors.ink)),
      ),
    );
    Widget body(String text) => Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: Text(text, style: type.body.copyWith(color: colors.ink2)),
    );
    final data = config?.dataHandling;
    final contact = config?.privacyContact;
    final email = (contact?.email.isEmpty ?? true)
        ? config?.supportEmail ?? ''
        : contact!.email;
    return [
      title(l10n.consentCollectTitle),
      body(l10n.consentCollectPhone),
      body(l10n.consentCollectProfile),
      body(l10n.consentCollectCheck),
      body(l10n.consentCollectLater),
      body(l10n.consentCollectAnswers),
      body(l10n.consentCollectActivity),
      title(l10n.consentWhyTitle),
      body(l10n.consentWhyBody),
      title(l10n.consentWhoTitle),
      if (data == null)
        body(l10n.consentWhoUnknown)
      else
        ..._who(l10n, data, ref.watch(envProvider)).map(body),
      body(l10n.consentCafe),
      title(l10n.consentKeepTitle),
      body(
        data == null
            ? l10n.consentKeepUnknown
            : l10n.consentKeepBody(data.deleteDays, data.inactiveMonths),
      ),
      title(l10n.consentRightsTitle),
      body(l10n.consentRightsBody),
      if (email.isNotEmpty) body(l10n.consentContact(email)),
    ];
  }

  /// Who handles the data: the three the host names, everyone else the server
  /// is set up to use, then what only this build of the app sends elsewhere.
  List<String> _who(AppLocalizations l10n, DataHandling data, Env env) {
    String named(String name, String Function(String) line, String unnamed) {
      final words = name.trim().replaceFirst(RegExp(r'\.+$'), '');
      return words.isEmpty ? unnamed : line(words);
    }

    bool unsaid(String who) => !data.others.any((line) => line.contains(who));
    return [
      named(data.hosting, l10n.consentHosting, l10n.consentHostingUnnamed),
      named(data.identity, l10n.consentIdentity, l10n.consentIdentityUnnamed),
      named(data.photo, l10n.consentPhoto, l10n.consentPhotoUnnamed),
      ...data.others,
      if (env.hasFirebase && unsaid('Firebase')) l10n.consentPush,
      if (env.hasSentry && unsaid('Sentry')) l10n.consentErrorReports,
      if (env.hasPosthog) l10n.consentUsageData,
    ];
  }

  Uri? _storeUrl(PublicConfig? config) {
    final url = switch (Theme.of(context).platform) {
      TargetPlatform.iOS => config?.storeUrlIos,
      _ => config?.storeUrlAndroid,
    };
    return url == null ? null : Uri.tryParse(url);
  }
}
