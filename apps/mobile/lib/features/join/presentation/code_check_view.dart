import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mila/app/links.dart';
import 'package:mila/core/config.dart';
import 'package:mila/core/errors.dart';
import 'package:mila/core/funnel.dart';
import 'package:mila/core/session.dart';
import 'package:mila/data/providers.dart';
import 'package:mila/features/join/application/join_providers.dart';
import 'package:mila/features/join/presentation/code_errors.dart';
import 'package:mila/l10n/app_localizations.dart';
import 'package:mila/ui/mila_ui.dart';

/// Before signing in: is this invite code good? Nothing is used up until the
/// phone number is confirmed.
class CodeCheckView extends ConsumerStatefulWidget {
  const new({this.initialCode, super.key});

  final String? initialCode;

  @override
  ConsumerState<CodeCheckView> createState() => _CodeCheckViewState();
}

class _CodeCheckViewState extends ConsumerState<CodeCheckView> {
  late final _controller = TextEditingController(text: widget.initialCode);
  bool _busy = false;
  CodeInfo? _info;
  Object? _error;
  bool _empty = false;

  @override
  void initState() {
    super.initState();
    if (widget.initialCode case final code? when code.trim().isNotEmpty) {
      scheduleMicrotask(_check);
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  Future<void> _check() async {
    if (_busy || !mounted) return;
    final code = normaliseCode(_controller.text);
    setState(() {
      _empty = code.isEmpty;
      _error = null;
      _info = null;
      _busy = code.isNotEmpty;
    });
    if (code.isEmpty) return;
    unawaited(ref.read(funnelProvider).cameFrom(code: code));
    try {
      final info = await ref.read(joinRepositoryProvider).checkCode(code);
      // The member typed something else while this was on its way.
      if (!mounted || normaliseCode(_controller.text) != code) return;
      setState(() => _info = info);
    } on AppError catch (error) {
      if (mounted) setState(() => _error = error);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _continue() {
    ref
        .read(pendingSignupProvider.notifier)
        .code(normaliseCode(_controller.text));
    context.go(Paths.consent);
  }

  void _waitlist() {
    ref.read(pendingSignupProvider.notifier).code(null);
    context.go(Paths.consent);
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final colors = context.colors;
    final type = context.type;
    final info = _info;
    final error = _error;
    final cities = ref.watch(citiesProvider).value ?? const <City>[];
    final city = [
      for (final city in cities)
        if (city.code == info?.cityCode) city.name,
    ].firstOrNull;
    final closed = error is RuleError && error.code == 'city_closed';

    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) context.go(Paths.welcome);
      },
      child: MilaScaffold(
        onBack: () => context.go(Paths.welcome),
        backLabel: l10n.joinBack,
        footer: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (info == null)
              MilaButton(
                label: l10n.joinCheckCode,
                loading: _busy,
                onPressed: () => unawaited(_check()),
              )
            else
              MilaButton(label: l10n.joinContinue, onPressed: _continue),
            const SizedBox(height: 4),
            MilaButton(
              label: closed ? l10n.joinWaitlistAction : l10n.joinNoCode,
              variant: MilaButtonVariant.text,
              onPressed: _waitlist,
            ),
          ],
        ),
        body: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            MilaHeading(title: l10n.joinCodeTitle, subtitle: l10n.joinCodeHelp),
            const SizedBox(height: 28),
            MilaField(
              controller: _controller,
              label: l10n.joinCodeLabel,
              textCapitalization: TextCapitalization.characters,
              textInputAction: TextInputAction.done,
              errorText: _empty
                  ? l10n.joinCodeEmpty
                  : error == null
                  ? null
                  : codeErrorText(error, l10n),
              onChanged: (_) {
                if (_info == null && _error == null && !_empty) return;
                setState(() {
                  _info = null;
                  _error = null;
                  _empty = false;
                });
              },
              onSubmitted: (_) => unawaited(_check()),
            ),
            if (info != null) ...[
              const SizedBox(height: 28),
              Semantics(
                liveRegion: true,
                child: Text(switch ((info.kind, city)) {
                  (CodeKind.invite, final name?) => l10n.joinValidInviteCity(
                    name,
                  ),
                  (CodeKind.invite, null) => l10n.joinValidInvite,
                  (_, final name?) => l10n.joinValidCodeCity(name),
                  (_, null) => l10n.joinValidCode,
                }, style: type.title.copyWith(color: colors.ink)),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
