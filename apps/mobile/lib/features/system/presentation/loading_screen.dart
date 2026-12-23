import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mila/core/config.dart';
import 'package:mila/core/error_text.dart';
import 'package:mila/core/session.dart';
import 'package:mila/features/system/presentation/system_page.dart';
import 'package:mila/l10n/app_localizations.dart';

/// Shown while the settings, the session and onboarding load.
class LoadingScreen extends ConsumerStatefulWidget {
  const new({super.key});

  @override
  ConsumerState<LoadingScreen> createState() => _LoadingScreenState();
}

class _LoadingScreenState extends ConsumerState<LoadingScreen> {
  static const _patience = Duration(seconds: 8);
  late final Timer _timer;
  bool _slow = false;

  @override
  void initState() {
    super.initState();
    _timer = Timer(_patience, () => setState(() => _slow = true));
  }

  @override
  void dispose() {
    _timer.cancel();
    super.dispose();
  }

  Future<void> _retry() async {
    await ref.read(configProvider.notifier).refresh();
    await ref.read(sessionProvider.notifier).retry();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final session = ref.watch(sessionProvider);
    final error = session is SessionLoading ? session.error : null;
    final message = error != null
        ? errorText(error, l10n)
        : _slow
        ? l10n.systemStillTrying
        : l10n.systemLoading;
    return SystemPage(
      title: l10n.appTitle,
      children: [
        Semantics(
          liveRegion: true,
          child: Text(message, textAlign: TextAlign.center),
        ),
        if (_slow || error != null) ...[
          FilledButton(onPressed: _retry, child: Text(l10n.coreRetry)),
          if (session is! SignedOut)
            TextButton(
              onPressed: () => ref.read(sessionProvider.notifier).signOut(),
              child: Text(l10n.systemSignOut),
            ),
        ],
      ],
    );
  }
}
