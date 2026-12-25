/// The address receipts and notices go to. A new one is used only once the
/// code sent to it is typed back.
library;

import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:mila/core/errors.dart';
import 'package:mila/data/providers.dart';
import 'package:mila/features/you/application/you.dart';
import 'package:mila/features/you/presentation/you_page.dart';
import 'package:mila/l10n/app_localizations.dart';
import 'package:mila/ui/mila_ui.dart';

final _address = RegExp(r'^[^@\s]+@[^@\s]+\.[^@\s]+$');

class EmailScreen extends ConsumerStatefulWidget {
  const new({super.key});

  @override
  ConsumerState<EmailScreen> createState() => _EmailScreenState();
}

class _EmailScreenState extends ConsumerState<EmailScreen> {
  final _email = TextEditingController();
  final _code = TextEditingController();
  bool _busy = false;
  AppError? _error;

  @override
  void dispose() {
    _email.dispose();
    _code.dispose();
    super.dispose();
  }

  /// Runs one change, then reads what the server now holds.
  Future<void> _change(Future<void> Function(AccountRepository) change) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    final repository = ref.read(accountRepositoryProvider);
    final result = await Result.guard(() => change(repository));
    if (!mounted) return;
    ref.invalidate(myEmailProvider);
    setState(() {
      _busy = false;
      if (result case Failed(:final error)) _error = error;
    });
  }

  void _send() => unawaited(
    _change((repository) async {
      await repository.startEmail(_email.text.trim());
      _code.clear();
      TapGuard.screenChanged();
    }),
  );

  void _confirm() => unawaited(
    _change((repository) async {
      await repository.confirmEmail(_code.text.trim());
      _email.clear();
      _code.clear();
      TapGuard.screenChanged();
    }),
  );

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final held = ref.watch(myEmailProvider);
    return YouPage(
      title: l10n.youEmailTitle,
      children: [
        Note(l10n.youEmailWhy),
        const SizedBox(height: 20),
        Loaded<MemberEmail>(
          value: held,
          onRetry: () => ref.invalidate(myEmailProvider),
          rows: 1,
          builder: (held) => _form(l10n, held),
        ),
      ],
    );
  }

  Widget _form(AppLocalizations l10n, MemberEmail held) {
    final pending = held.pending;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (held.email case final email?) ...[
          Note(l10n.youEmailCurrent(email)),
          Align(
            alignment: AlignmentDirectional.centerStart,
            child: MilaButton(
              label: l10n.youEmailRemove,
              variant: MilaButtonVariant.text,
              expand: false,
              onPressed: _busy
                  ? null
                  : () => unawaited(_change((r) => r.removeEmail())),
            ),
          ),
          const SizedBox(height: 16),
        ],
        if (!held.available)
          Note(l10n.youEmailOff)
        else ...[
          if (pending != null) ...[
            Semantics(
              liveRegion: true,
              child: Note(l10n.youEmailSent(pending)),
            ),
            const SizedBox(height: 16),
            MilaField(
              controller: _code,
              label: l10n.youEmailCode,
              keyboardType: TextInputType.number,
              textCapitalization: TextCapitalization.none,
              autofillHints: const [AutofillHints.oneTimeCode],
              inputFormatters: [
                FilteringTextInputFormatter.digitsOnly,
                LengthLimitingTextInputFormatter(6),
              ],
              enabled: !_busy,
              onChanged: (_) => setState(() {}),
            ),
            const SizedBox(height: 12),
            MilaButton(
              label: l10n.youEmailConfirm,
              loading: _busy,
              onPressed: _code.text.length == 6 ? _confirm : null,
            ),
            const SizedBox(height: 28),
          ],
          MilaField(
            controller: _email,
            label: l10n.youEmailField,
            keyboardType: TextInputType.emailAddress,
            textCapitalization: TextCapitalization.none,
            autofillHints: const [AutofillHints.email],
            enabled: !_busy,
            onChanged: (_) => setState(() {}),
          ),
          const SizedBox(height: 12),
          MilaButton(
            label: l10n.youEmailSend,
            variant: pending == null
                ? MilaButtonVariant.primary
                : MilaButtonVariant.outline,
            onPressed: !_busy && _address.hasMatch(_email.text.trim())
                ? _send
                : null,
          ),
        ],
        if (_error case final error?) Problem(error),
      ],
    );
  }
}
