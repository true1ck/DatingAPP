import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mila/app/links.dart';
import 'package:mila/core/clock.dart';
import 'package:mila/core/error_text.dart';
import 'package:mila/core/errors.dart';
import 'package:mila/features/auth/application/sent_code.dart';
import 'package:mila/l10n/app_localizations.dart';
import 'package:mila/ui/mila_ui.dart';

/// The mobile number that becomes the account.
class PhoneScreen extends ConsumerStatefulWidget {
  const new({super.key});

  @override
  ConsumerState<PhoneScreen> createState() => _PhoneScreenState();
}

class _PhoneScreenState extends ConsumerState<PhoneScreen> {
  final _controller = TextEditingController();
  String _digits = '';
  bool _busy = false;
  bool _invalid = false;
  Object? _error;

  @override
  void initState() {
    super.initState();
    // Coming back to change the number starts from the one typed.
    final sent = ref.read(sentCodeProvider)?.digits;
    if (sent != null) {
      _digits = sent;
      _controller.text = '${sent.substring(0, 5)} ${sent.substring(5)}';
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  Future<void> _send() async {
    if (_busy) return;
    if (!isMobileNumber(_digits)) {
      setState(() => _invalid = true);
      return;
    }
    // The code sent moments ago to this number still works: asking again would
    // be refused, or would cost a second text.
    final sent = ref.read(sentCodeProvider);
    final same = sent != null && sent.digits == _digits;
    if (same && ref.read(clockProvider)().difference(sent.at) < resendAfter) {
      context.go(Paths.otp);
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await ref.read(sentCodeProvider.notifier).send(_digits);
      if (mounted) context.go(Paths.otp);
    } on AppError catch (error) {
      if (!mounted) return;
      if (same && error is RuleError && error.code == 'code_cooldown') {
        context.go(Paths.otp);
        return;
      }
      setState(() => _error = error);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final colors = context.colors;
    final type = context.type;
    final error = _error;
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) context.go(Paths.welcome);
      },
      child: MilaScaffold(
        onBack: () => context.go(Paths.welcome),
        backLabel: l10n.authBack,
        footer: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              l10n.authLegal,
              textAlign: TextAlign.center,
              style: type.small.copyWith(color: colors.ink2),
            ),
            Wrap(
              alignment: WrapAlignment.center,
              spacing: 16,
              children: [
                TextButton(
                  onPressed: () =>
                      unawaited(context.push(Paths.legal('terms'))),
                  child: Text(l10n.authTerms),
                ),
                TextButton(
                  onPressed: () =>
                      unawaited(context.push(Paths.legal('privacy'))),
                  child: Text(l10n.authPrivacy),
                ),
              ],
            ),
            MilaButton(
              label: l10n.authSendCode,
              loading: _busy,
              onPressed: _digits.length == 10 ? () => unawaited(_send()) : null,
            ),
          ],
        ),
        body: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            MilaHeading(
              title: l10n.authPhoneTitle,
              subtitle: l10n.authPhoneHelp,
            ),
            const SizedBox(height: 32),
            PhoneField(
              controller: _controller,
              label: l10n.authPhoneLabel,
              autofocus: true,
              errorText: _invalid
                  ? _digits.length == 10
                        ? l10n.authPhoneNotMobile
                        : l10n.authPhoneInvalid
                  : error == null
                  ? null
                  : errorText(error, l10n),
              onChanged: (digits) => setState(() {
                _digits = digits;
                _invalid = false;
                _error = null;
              }),
              onSubmitted: (_) => unawaited(_send()),
            ),
          ],
        ),
      ),
    );
  }
}
