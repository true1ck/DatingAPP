/// Deleting the account: what goes, what is kept, and when.
library;

import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:mila/app/links.dart';
import 'package:mila/core/analytics.dart';
import 'package:mila/core/config.dart';
import 'package:mila/core/errors.dart';
import 'package:mila/core/formats.dart';
import 'package:mila/core/session.dart';
import 'package:mila/data/providers.dart';
import 'package:mila/features/you/presentation/you_page.dart';
import 'package:mila/l10n/app_localizations.dart';
import 'package:mila/ui/mila_ui.dart';

/// Typed to confirm. The server expects the same word.
const _word = 'DELETE';

class DeleteAccountScreen extends ConsumerStatefulWidget {
  const new({this.backTo = Paths.privacy, super.key});

  /// Where back goes when the page was opened by its address.
  final String backTo;

  @override
  ConsumerState<DeleteAccountScreen> createState() =>
      _DeleteAccountScreenState();
}

class _DeleteAccountScreenState extends ConsumerState<DeleteAccountScreen> {
  final _typed = TextEditingController();
  final GlobalKey _dateSoonKey = GlobalKey();
  bool _busy = false;

  /// The server asked once more, because of a date.
  bool _dateSoon = false;
  AppError? _error;

  /// Set once the account is closed.
  String? _erasedOn;

  /// Why, if they said.
  String? _reason;

  @override
  void dispose() {
    _typed.dispose();
    super.dispose();
  }

  Future<void> _delete() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    final repository = ref.read(accountRepositoryProvider);
    final analytics = ref.read(analyticsProvider);
    final result = await Result.guard(
      () => repository.deleteAccount(evenWithDate: _dateSoon),
    );
    if (result case Ok()) {
      analytics.track(AnalyticsEvent.accountDeleted, {'reason': _reason});
    }
    if (!mounted) return;
    setState(() {
      _busy = false;
      switch (result) {
        case Ok(:final value):
          _erasedOn = value;
          TapGuard.screenChanged();
        case Failed(:final error):
          if (error is RuleError && error.code == 'active_date_soon') {
            _dateSoon = true;
            _showDateSoon();
          }
          _error = error;
      }
    });
  }

  /// The warning is the last thing in the body, which may not be on screen.
  void _showDateSoon() => WidgetsBinding.instance.addPostFrameCallback((_) {
    final warning = _dateSoonKey.currentContext;
    if (warning == null || !warning.mounted) return;
    Scrollable.ensureVisible(
      warning,
      alignmentPolicy: ScrollPositionAlignmentPolicy.keepVisibleAtEnd,
    );
  });

  void _leave() => unawaited(ref.read(sessionProvider.notifier).signOut());

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final erasedOn = _erasedOn;
    if (erasedOn != null) {
      return PopScope(
        canPop: false,
        onPopInvokedWithResult: (popped, _) {
          if (!popped) _leave();
        },
        child: MilaScaffold(
          body: Padding(
            padding: const EdgeInsets.only(top: 40),
            child: Semantics(
              liveRegion: true,
              child: MilaHeading(
                title: l10n.youClosedTitle,
                subtitle: l10n.youClosedMessage(formatPlainDate(erasedOn)),
              ),
            ),
          ),
          footer: MilaButton(label: l10n.youDone, onPressed: _leave),
        ),
      );
    }

    final error = _error;
    return YouPage(
      title: l10n.youDeleteTitle,
      backTo: widget.backTo,
      footer: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // A date about to be lost has its own words above and on the button.
          if (error != null && !_dateSoon) ...[
            Problem(error),
            const SizedBox(height: 12),
          ],
          // Beside the button it unlocks: below the words above, at large
          // text, it was hidden behind the button.
          MilaField(
            controller: _typed,
            label: l10n.youDeleteType(_word),
            textCapitalization: TextCapitalization.characters,
            enabled: !_busy,
            onChanged: (_) => setState(() {}),
          ),
          const SizedBox(height: 12),
          MilaButton(
            label: _dateSoon ? l10n.youDeleteAndCancel : l10n.youDeleteAction,
            variant: MilaButtonVariant.destructive,
            loading: _busy,
            // A phone keyboard gives "Delete"; it means the same.
            onPressed: _typed.text.trim().toUpperCase() == _word
                ? () => unawaited(_delete())
                : null,
          ),
        ],
      ),
      children: [
        Note(switch (ref.watch(configProvider).value?.dataHandling) {
          final data? => l10n.youDeleteHidden(data.deleteDays),
          null => l10n.youDeleteHiddenLater,
        }),
        Note(l10n.youDeleteDates),
        if (ref.watch(configProvider).value?.datePassEnabled ?? false)
          Note(l10n.youDeleteRefund),
        Note(l10n.youDeleteKept),
        // Asked only where the answer is counted, and never insisted on.
        if (ref.watch(analyticsProvider).enabled) ...[
          Section(l10n.youDeleteWhy),
          for (final MapEntry(:key, :value) in {
            'met_someone': l10n.youDeleteMet,
            'introductions': l10n.youDeleteIntros,
            'safety': l10n.youDeleteSafety,
            'not_for_me': l10n.youDeleteNotForMe,
            'other': l10n.youDeleteOther,
          }.entries)
            RadioRow(
              title: value,
              selected: key == _reason,
              onTap: _busy
                  ? null
                  : () => setState(() => _reason = key == _reason ? null : key),
            ),
        ],
        if (_dateSoon) ...[
          const SizedBox(height: 16),
          Semantics(
            key: _dateSoonKey,
            liveRegion: true,
            child: Text(
              l10n.youDeleteDateSoon,
              style: context.type.bodyStrong.copyWith(
                color: context.colors.danger,
              ),
            ),
          ),
        ],
      ],
    );
  }
}
