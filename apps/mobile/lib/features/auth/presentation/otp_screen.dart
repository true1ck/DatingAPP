import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mila/app/links.dart';
import 'package:mila/core/clock.dart';
import 'package:mila/core/config.dart';
import 'package:mila/core/error_text.dart';
import 'package:mila/core/errors.dart';
import 'package:mila/core/platform/platform.dart';
import 'package:mila/data/providers.dart';
import 'package:mila/features/auth/application/sent_code.dart';
import 'package:mila/l10n/app_localizations.dart';
import 'package:mila/ui/mila_ui.dart';

/// How long before a new code may be asked for.

const _length = 6;

/// The code from the SMS. A right one signs in, and the router takes it from
/// there.
class OtpScreen extends ConsumerStatefulWidget {
  const new({super.key});

  @override
  ConsumerState<OtpScreen> createState() => _OtpScreenState();
}

class _OtpScreenState extends ConsumerState<OtpScreen> {
  final _controller = TextEditingController();
  late final SmsCode _sms;
  Timer? _tick;
  bool _busy = false;
  bool _resending = false;
  bool _resent = false;
  Object? _error;

  @override
  void initState() {
    super.initState();
    // Read now: `ref` is gone by the time of dispose.
    _sms = ref.read(smsCodeProvider);
    if (ref.read(sentCodeProvider) == null) {
      // Opened by address or after a restart: there is no number to check.
      scheduleMicrotask(() {
        if (mounted) context.go(Paths.phone);
      });
      return;
    }
    _countDown();
    unawaited(_listen());
  }

  Future<void> _listen() async {
    final code = await _sms.listen();
    if (!mounted || code == null || _controller.text.isNotEmpty) return;
    _controller.text = code;
  }

  @override
  void dispose() {
    _tick?.cancel();
    unawaited(_sms.stop());
    _controller.dispose();
    super.dispose();
  }

  Duration get _wait {
    final sent = ref.read(sentCodeProvider);
    if (sent == null) return Duration.zero;
    final left = sent.at.add(resendAfter).difference(ref.read(clockProvider)());
    return left.isNegative ? Duration.zero : left;
  }

  void _countDown() {
    _tick?.cancel();
    _tick = Timer.periodic(const Duration(seconds: 1), (timer) {
      if (_wait == Duration.zero) timer.cancel();
      if (mounted) setState(() {});
    });
  }

  Future<void> _verify(String code) async {
    final sent = ref.read(sentCodeProvider);
    if (_busy || sent == null) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await ref
          .read(authRepositoryProvider)
          .verifyCode(phoneE164: sent.e164, code: code);
      ref.read(hapticsProvider).success();
      // Signed in: the router moves on once onboarding has been read.
    } on AppError catch (error) {
      if (!mounted) return;
      ref.read(hapticsProvider).warning();
      _controller.clear();
      setState(() {
        _busy = false;
        _error = error;
      });
    }
  }

  Future<void> _resend() async {
    final sent = ref.read(sentCodeProvider);
    if (_resending || sent == null) return;
    setState(() {
      _resending = true;
      _error = null;
    });
    try {
      await ref.read(sentCodeProvider.notifier).send(sent.digits);
      _resent = true;
      if (mounted) _countDown();
    } on AppError catch (error) {
      if (mounted) setState(() => _error = error);
    } finally {
      if (mounted) setState(() => _resending = false);
    }
  }

  String _message(Object error, AppLocalizations l10n) =>
      error is RuleError && error.code == 'rate_limited'
      ? l10n.authTooManyCodes
      : errorText(error, l10n);

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final colors = context.colors;
    final type = context.type;
    final sent = ref.watch(sentCodeProvider);
    final digits = sent?.digits ?? '';
    final number = digits.length == 10
        ? '+91 ${digits.substring(0, 5)} ${digits.substring(5)}'
        : '';
    final wait = _wait;
    final error = _error;
    final support = ref.watch(configProvider).value?.supportEmail ?? '';
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) context.go(Paths.phone);
      },
      child: MilaScaffold(
        onBack: () => context.go(Paths.phone),
        backLabel: l10n.authBack,
        footer: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (wait > Duration.zero)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 14),
                child: Text(
                  l10n.authResendIn((wait.inMilliseconds / 1000).ceil()),
                  textAlign: TextAlign.center,
                  style: type.small.copyWith(color: colors.ink2),
                ),
              )
            else
              MilaButton(
                label: l10n.authResend,
                variant: MilaButtonVariant.text,
                loading: _resending,
                onPressed: () => unawaited(_resend()),
              ),
            MilaButton(
              label: l10n.authVerify,
              loading: _busy,
              onPressed: _controller.text.length == _length
                  ? () => unawaited(_verify(_controller.text))
                  : null,
            ),
          ],
        ),
        body: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            MilaHeading(
              title: l10n.authCodeTitle,
              subtitle: l10n.authCodeSentTo(number),
            ),
            const SizedBox(height: 32),
            CodeField(
              controller: _controller,
              label: l10n.authCodeLabel,
              autofocus: true,
              enabled: !_busy,
              errorText: error == null ? null : _message(error, l10n),
              onChanged: (value) => setState(() {
                if (value.isNotEmpty) _error = null;
              }),
              onCompleted: (code) => unawaited(_verify(code)),
            ),
            // Said of the asking, not of a text: the server answers alike
            // whether or not one could be sent.
            if (_resent && wait > Duration.zero) ...[
              const SizedBox(height: 16),
              Semantics(
                liveRegion: true,
                child: Text(
                  l10n.authNewCodeAsked,
                  style: type.body.copyWith(color: colors.ink),
                ),
              ),
            ],
            // For everyone, once a code should have come. "Try again later"
            // only while there is no button to try with.
            if (_resent || wait == Duration.zero) ...[
              const SizedBox(height: 16),
              Text(switch ((wait == Duration.zero, support.isEmpty)) {
                (true, true) => l10n.authNoCodeNow,
                (true, false) => l10n.authNoCodeNowWrite(support),
                (false, true) => l10n.authNoCode,
                (false, false) => l10n.authNoCodeWrite(support),
              }, style: type.small.copyWith(color: colors.ink2)),
            ],
            const SizedBox(height: 16),
            Align(
              alignment: AlignmentDirectional.centerStart,
              child: MilaButton(
                label: l10n.authChangeNumber,
                variant: MilaButtonVariant.text,
                expand: false,
                onPressed: () => context.go(Paths.phone),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
