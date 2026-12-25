import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mila/app/links.dart';
import 'package:mila/core/config.dart';
import 'package:mila/core/errors.dart';
import 'package:mila/core/funnel.dart';
import 'package:mila/core/notifications.dart';
import 'package:mila/core/platform/platform.dart';
import 'package:mila/core/session.dart';
import 'package:mila/data/providers.dart';
import 'package:mila/features/verification/application/verification.dart';
import 'package:mila/features/verification/presentation/verification_text.dart';
import 'package:mila/l10n/app_localizations.dart';
import 'package:mila/ui/mila_ui.dart';

/// How often the result is asked for while it is being worked out, and for how
/// long before saying we will send word instead.
const pollEvery = Duration(seconds: 3);
const pollFor = Duration(seconds: 60);

/// How often the outcome of the video call is looked for. It can take a day, so
/// for as long as the screen is in view there is no giving up.
const callPollEvery = Duration(seconds: 20);

/// Where the identity check stands and what to do next.
class VerifyScreen extends ConsumerStatefulWidget {
  const new({super.key});

  @override
  ConsumerState<VerifyScreen> createState() => _VerifyScreenState();
}

class _VerifyScreenState extends ConsumerState<VerifyScreen> {
  late final AppLifecycleListener _lifecycle;
  Timer? _poll;
  Duration? _every;
  int _polls = 0;
  bool _foreground = true;
  bool _busy = false;
  IdDocument _document = IdDocument.aadhaar;
  Object? _error;
  PushPermission? _push;

  @override
  void initState() {
    super.initState();
    _lifecycle = AppLifecycleListener(
      onResume: () {
        _foreground = true;
        _polls = 0;
        unawaited(_readPermission());
        unawaited(_reload());
      },
      // Hidden rather than paused: a browser tab left behind is never paused.
      onHide: () {
        _foreground = false;
        _stopPolling();
      },
      onShow: () {
        _foreground = true;
        _follow(ref.read(verificationProvider).value?.step);
      },
    );
    unawaited(_readPermission());
    ref.listenManual(verificationProvider, (_, next) {
      final state = next.value;
      _follow(state?.step);
      final userId = ref.read(sessionProvider).userId;
      if (state != null && userId != null) {
        unawaited(ref.read(funnelProvider).checkRead(userId, state));
      }
    }, fireImmediately: true);
  }

  @override
  void dispose() {
    _lifecycle.dispose();
    _poll?.cancel();
    super.dispose();
  }

  Future<void> _readPermission() async {
    final service = ref.read(pushProvider);
    final permission = service.available
        ? await service.permission()
        : PushPermission.unavailable;
    if (mounted) setState(() => _push = permission);
  }

  Future<void> _allowNotifications() async {
    final permission = await ref.read(deviceRegistrarProvider).enable();
    if (mounted) setState(() => _push = permission);
  }

  /// While someone waits for a result, the one time to ask for notifications
  /// before they have joined. Nothing where there is no push, as on the web.
  List<Widget> _notifications(BuildContext context, VerificationStep step) {
    if (step != VerificationStep.call && step != VerificationStep.checking) {
      return const [];
    }
    final l10n = AppLocalizations.of(context);
    final style = context.type.body.copyWith(color: context.colors.ink2);
    return switch (_push) {
      PushPermission.notAsked => [
        const SizedBox(height: 16),
        Text(l10n.verificationNotifyAsk, style: style),
        const SizedBox(height: 12),
        MilaButton(
          label: l10n.verificationAllowNotifications,
          variant: MilaButtonVariant.outline,
          onPressed: () => unawaited(_allowNotifications()),
        ),
      ],
      PushPermission.denied => [
        const SizedBox(height: 16),
        Text(l10n.verificationNotifyOff, style: style),
      ],
      _ => const [],
    };
  }

  bool get _gaveUp => _polls >= pollFor.inSeconds ~/ pollEvery.inSeconds;

  /// Asks again by itself while the answer is someone else's to give.
  void _follow(VerificationStep? step) {
    final every = switch (step) {
      VerificationStep.checking when !_gaveUp => pollEvery,
      VerificationStep.call => callPollEvery,
      _ => null,
    };
    if (every == null || !_foreground) {
      _stopPolling();
      return;
    }
    if (every == _every) return;
    _stopPolling();
    _every = every;
    _poll = Timer.periodic(every, (_) {
      if (every == pollEvery) {
        _polls++;
        if (_gaveUp) _stopPolling();
      }
      unawaited(_reload());
      if (mounted) setState(() {});
    });
  }

  void _stopPolling() {
    _poll?.cancel();
    _poll = null;
    _every = null;
  }

  /// Reads the status, and onboarding, which is what moves on once passed.
  Future<void> _reload() async {
    if (!mounted) return;
    ref.invalidate(verificationProvider);
    try {
      await ref.read(sessionProvider.notifier).refresh();
      if (mounted) await ref.read(verificationProvider.future);
    } on AppError {
      // The screen shows the failure of the status read.
    }
  }

  Future<void> _refresh() async {
    setState(() => _busy = true);
    await _reload();
    if (mounted) setState(() => _busy = false);
  }

  Future<void> _continue() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await goToNextStep(context, ref);
    } on AppError catch (error) {
      if (mounted) setState(() => _error = error);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// For the checks that need no photo here: DigiLocker and the test provider.
  Future<void> _startHosted() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final attempt = ref.read(verificationAttemptProvider.notifier);
      // A DigiLocker link stops working after a few minutes: the server is
      // asked each time, and hands the same one back while it is good.
      final digilocker =
          ref.read(verificationProvider).value?.step ==
          VerificationStep.digilocker;
      if (digilocker) attempt.discard();
      final session = await attempt.ensure(
        document: digilocker ? _document : null,
      );
      final url = Uri.tryParse(session.digilockerUrl ?? '');
      if (url != null && url.hasScheme) {
        await ref.read(hostedPageProvider).open(url);
      }
      _polls = 0;
      await _reload();
    } on AppError catch (error) {
      if (mounted) setState(() => _error = error);
      // The server may know better than this screen where things stand.
      await _reload();
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// The way out for someone who can't use DigiLocker: a person looks at the
  /// ID on the staff video call instead.
  Future<void> _withoutDigilocker() async {
    final l10n = AppLocalizations.of(context);
    final yes = await showMilaSheet<bool>(
      context,
      closeLabel: l10n.coreClose,
      builder: (context) => MilaSheet(
        title: l10n.verificationNoDigilockerTitle,
        closeLabel: l10n.coreClose,
        primaryAction: MilaButton(
          label: l10n.verificationNoDigilockerConfirm,
          onPressed: () => Navigator.of(context).pop(true),
        ),
        child: Text(
          l10n.verificationNoDigilockerBody,
          style: context.type.body.copyWith(color: context.colors.ink2),
        ),
      ),
    );
    if (yes != true || !mounted) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await ref.read(verificationRepositoryProvider).withoutDigilocker();
      ref.read(verificationAttemptProvider.notifier).discard();
    } on AppError catch (error) {
      if (mounted) setState(() => _error = error);
    } finally {
      await _reload();
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final status = ref.watch(verificationProvider);
    final state = status.value;
    final config = ref.watch(configProvider).value;

    return MilaScaffold(
      onRefresh: _reload,
      trailing: MilaButton(
        label: l10n.verificationSignOut,
        variant: MilaButtonVariant.text,
        expand: false,
        onPressed: () =>
            unawaited(ref.read(sessionProvider.notifier).signOut()),
      ),
      footer: state == null ? null : _footer(context, state, config),
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (state == null)
            if (status.hasError)
              ErrorBlock(
                message: verificationErrorText(status.error!, l10n),
                retryLabel: l10n.coreRetry,
                onRetry: () => ref.invalidate(verificationProvider),
              )
            else
              SkeletonRows(semanticLabel: l10n.verificationLoading)
          else ...[
            if (status.hasError) MilaNotice(message: l10n.verificationStale),
            ..._body(context, state, config),
          ],
        ],
      ),
    );
  }

  VerificationProvider _provider(
    VerificationState state,
    PublicConfig? config,
  ) =>
      state.provider ??
      config?.verificationMode ??
      VerificationProvider.unknown;

  List<Widget> _body(
    BuildContext context,
    VerificationState state,
    PublicConfig? config,
  ) {
    final l10n = AppLocalizations.of(context);
    final colors = context.colors;
    final type = context.type;
    final provider = _provider(state, config);
    final step = state.step;

    final window = callWindow(context, state.callWindow);
    final failure = state.failureReason;
    final outOfTries =
        state.attemptsLeft == 0 && step == VerificationStep.start;
    final (title, explanation) = switch (step) {
      VerificationStep.call => (
        l10n.verificationCallTitle,
        window == null
            ? l10n.verificationCallBodyAnyTime
            : l10n.verificationCallBody(window.$1, window.$2),
      ),
      VerificationStep.checking => (
        l10n.verificationCheckingTitle,
        _gaveUp ? l10n.verificationCheckingSlow : l10n.verificationCheckingBody,
      ),
      VerificationStep.digilocker => (
        l10n.verificationDigilockerTitle,
        l10n.verificationDigilockerBody,
      ),
      // Only a pass is called one.
      VerificationStep.done when state.status == VerificationStatus.passed => (
        l10n.verificationDoneTitle,
        l10n.verificationDoneBody,
      ),
      VerificationStep.unknown => (
        l10n.verificationTitle,
        l10n.verificationUnknownStep,
      ),
      _ when state.status == VerificationStatus.failed => (
        l10n.verificationFailedTitle,
        outOfTries || failure == VerificationFailure.underage
            ? l10n.verificationIntro
            : provider == VerificationProvider.sandbox
            ? l10n.verificationFailedBodyNoSelfie
            : l10n.verificationFailedBody,
      ),
      _ => (l10n.verificationTitle, l10n.verificationIntro),
    };

    final passed =
        step == VerificationStep.done &&
        state.status == VerificationStatus.passed;
    final selfieDone = switch (step) {
      VerificationStep.digilocker ||
      VerificationStep.call ||
      VerificationStep.checking => true,
      _ => passed,
    };
    final checkStatus = switch (step) {
      VerificationStep.done when passed => (
        l10n.verificationDone,
        StatusTone.done,
      ),
      VerificationStep.digilocker => (l10n.verificationNext, StatusTone.active),
      VerificationStep.call => (l10n.verificationWaiting, StatusTone.active),
      VerificationStep.checking => (
        l10n.verificationCheckingStatus,
        StatusTone.active,
      ),
      _ => (l10n.verificationLater, StatusTone.pending),
    };

    final failed = state.didNotPass;
    final error = _error;

    return [
      MilaHeading(title: title, subtitle: explanation),
      const SizedBox(height: 24),
      if (failed || outOfTries || error != null) ...[
        Semantics(
          liveRegion: true,
          child: Text(
            [
              if (error != null)
                verificationErrorText(error, l10n)
              else ...[
                if (failed)
                  failureText(failure ?? VerificationFailure.other, l10n),
                if (outOfTries)
                  l10n.verificationNoTries
                else if (failed && failure != VerificationFailure.underage)
                  l10n.verificationTriesLeft(state.attemptsLeft),
              ],
            ].join(' '),
            style: type.bodyStrong.copyWith(color: colors.danger),
          ),
        ),
        const SizedBox(height: 16),
      ],
      StatusRow(
        number: 1,
        label: l10n.verificationRowPhone,
        status: l10n.verificationDone,
        tone: StatusTone.done,
      ),
      if (provider == VerificationProvider.sandbox)
        StatusRow(
          number: 2,
          label: l10n.verificationRowIdentity,
          status: checkStatus.$1,
          tone: step == VerificationStep.start
              ? StatusTone.active
              : checkStatus.$2,
        )
      else ...[
        StatusRow(
          number: 2,
          label: l10n.verificationRowSelfie,
          status: selfieDone ? l10n.verificationDone : l10n.verificationNext,
          tone: selfieDone ? StatusTone.done : StatusTone.active,
        ),
        StatusRow(
          number: 3,
          label:
              provider == VerificationProvider.cashfree &&
                  step != VerificationStep.call
              ? l10n.verificationRowDigilocker
              : l10n.verificationRowCall,
          status: checkStatus.$1,
          tone: checkStatus.$2,
        ),
      ],
      if (step == VerificationStep.digilocker) ...[
        const SizedBox(height: 8),
        for (final document in IdDocument.values)
          RadioRow(
            title: switch (document) {
              IdDocument.aadhaar => l10n.verificationDocAadhaar,
              IdDocument.drivingLicence => l10n.verificationDocLicence,
            },
            selected: document == _document,
            onTap: _busy ? null : () => setState(() => _document = document),
          ),
      ],
      // Also when the answer from DigiLocker is not coming.
      if (step == VerificationStep.digilocker ||
          (step == VerificationStep.checking &&
              provider == VerificationProvider.cashfree &&
              _gaveUp))
        Align(
          alignment: AlignmentDirectional.centerStart,
          child: MilaButton(
            label: l10n.verificationNoDigilocker,
            variant: MilaButtonVariant.text,
            expand: false,
            onPressed: _busy ? null : () => unawaited(_withoutDigilocker()),
          ),
        ),
      ..._notifications(context, step),
      // A missed call is written there, with what to do about it.
      if (step == VerificationStep.call || step == VerificationStep.checking)
        MilaRow(
          title: l10n.youUpdatesTitle,
          onTap: () => unawaited(context.push(Paths.earlyUpdates)),
        ),
      const SizedBox(height: 12),
      Align(
        alignment: AlignmentDirectional.centerStart,
        child: MilaButton(
          label: l10n.verificationWhy,
          variant: MilaButtonVariant.text,
          expand: false,
          onPressed: () => unawaited(_why(context)),
        ),
      ),
      if (config != null && config.supportEmail.isNotEmpty)
        Text(
          l10n.verificationHelp(config.supportEmail),
          style: type.small.copyWith(color: colors.ink2),
        ),
      const SizedBox(height: 16),
      // What someone who is not a member yet may need: there is no You tab.
      MilaRowGroup(
        children: [
          MilaRow(
            title: l10n.youContactTitle,
            onTap: () => unawaited(context.push(Paths.earlyContact)),
          ),
          MilaRow(
            title: l10n.youPolicy,
            onTap: () => unawaited(context.push(Paths.legal('privacy'))),
          ),
          MilaRow(
            title: l10n.youDeleteTitle,
            danger: true,
            onTap: () => unawaited(context.push(Paths.earlyDelete)),
          ),
        ],
      ),
    ];
  }

  Future<void> _why(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return showMilaSheet<void>(
      context,
      closeLabel: l10n.coreClose,
      builder: (context) => MilaSheet(
        title: l10n.verificationWhy,
        closeLabel: l10n.coreClose,
        child: Text(
          l10n.verificationWhyBody,
          style: context.type.body.copyWith(color: context.colors.ink2),
        ),
      ),
    );
  }

  Widget? _footer(
    BuildContext context,
    VerificationState state,
    PublicConfig? config,
  ) {
    final l10n = AppLocalizations.of(context);
    final provider = _provider(state, config);
    final spent =
        state.attemptsLeft == 0 && state.step == VerificationStep.start;
    final again = state.didNotPass;
    final usesSelfie = provider != VerificationProvider.sandbox;

    return switch (state.step) {
      VerificationStep.start || VerificationStep.selfie => MilaButton(
        label: !usesSelfie
            ? l10n.verificationStart
            : again
            ? l10n.verificationTryAgain
            : l10n.verificationTakeSelfie,
        loading: _busy,
        onPressed: spent
            ? null
            : () {
                setState(() => _error = null);
                // A failed attempt's ref is spent.
                if (again) {
                  ref.read(verificationAttemptProvider.notifier).discard();
                }
                if (usesSelfie) {
                  context.go(Paths.selfie);
                } else {
                  unawaited(_startHosted());
                }
              },
      ),
      VerificationStep.digilocker => MilaButton(
        label: l10n.verificationOpenDigilocker,
        loading: _busy,
        onPressed: () => unawaited(_startHosted()),
      ),
      VerificationStep.call || VerificationStep.checking => MilaButton(
        label: l10n.verificationCheckStatus,
        variant: MilaButtonVariant.outline,
        loading: _busy,
        onPressed: () => unawaited(_refresh()),
      ),
      VerificationStep.done when state.status == VerificationStatus.passed =>
        MilaButton(
          label: l10n.verificationContinue,
          loading: _busy,
          onPressed: () => unawaited(_continue()),
        ),
      // Under age, or a state this version doesn't know: nothing to press.
      VerificationStep.done || VerificationStep.unknown => null,
    };
  }
}
