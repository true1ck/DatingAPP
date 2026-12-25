/// Asking for a copy of one's data, and taking it away once it is made.
library;

import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:mila/core/clock.dart';
import 'package:mila/core/errors.dart';
import 'package:mila/core/formats.dart';
import 'package:mila/core/platform/platform.dart';
import 'package:mila/data/providers.dart';
import 'package:mila/features/you/application/you.dart';
import 'package:mila/features/you/presentation/you_page.dart';
import 'package:mila/l10n/app_localizations.dart';
import 'package:mila/ui/mila_ui.dart';

class ExportSection extends ConsumerStatefulWidget {
  const new({super.key});

  @override
  ConsumerState<ExportSection> createState() => _ExportSectionState();
}

class _ExportSectionState extends ConsumerState<ExportSection> {
  bool _exportBusy = false;
  AppError? _exportError;

  /// Reads the copy's state again while it is being made, so that "It will
  /// appear here" comes true.
  Timer? _poll;

  @override
  void initState() {
    super.initState();
    ref.listenManual(exportProvider, fireImmediately: true, (_, next) {
      final state = next.value?.status;
      if (state == ExportState.pending || state == ExportState.processing) {
        _poll ??= Timer.periodic(
          const Duration(seconds: 10),
          (_) => ref.invalidate(exportProvider),
        );
      } else if (!next.isLoading) {
        _poll?.cancel();
        _poll = null;
      }
    });
  }

  @override
  void dispose() {
    _poll?.cancel();
    super.dispose();
  }

  Future<void> _requestExport() async {
    setState(() {
      _exportBusy = true;
      _exportError = null;
    });
    final repository = ref.read(accountRepositoryProvider);
    final result = await Result.guard(repository.requestExport);
    if (!mounted) return;
    ref.invalidate(exportProvider);
    setState(() {
      _exportBusy = false;
      // One already on its way shows as such once read again.
      if (result case Failed(:final error)
          when !(error is RuleError && error.code == 'request_pending')) {
        _exportError = error;
      }
    });
  }

  Future<void> _download(String requestId) async {
    setState(() {
      _exportBusy = true;
      _exportError = null;
    });
    final repository = ref.read(accountRepositoryProvider);
    final page = ref.read(hostedPageProvider);
    final result = await Result.guard(
      () => repository.exportDownloadUrl(requestId),
    );
    if (result case Ok(:final value)) await page.open(Uri.parse(value));
    if (!mounted) return;
    setState(() {
      _exportBusy = false;
      if (result case Failed(:final error)) _exportError = error;
    });
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Loaded<ExportStatus?>(
          value: ref.watch(exportProvider),
          onRetry: () => ref.invalidate(exportProvider),
          rows: 2,
          builder: (export) => _export(l10n, export),
        ),
        if (_exportError case final error?) Problem(error),
      ],
    );
  }

  Widget _export(AppLocalizations l10n, ExportStatus? export) {
    final expires = export?.expiresAt;
    final expired =
        expires != null && !expires.isAfter(ref.watch(clockProvider)());
    final state = export == null || expired ? null : export.status;

    Widget button(String label, VoidCallback onPressed) => Padding(
      padding: const EdgeInsets.only(top: 12),
      child: MilaButton(
        label: label,
        variant: MilaButtonVariant.outline,
        loading: _exportBusy,
        onPressed: onPressed,
      ),
    );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: switch (state) {
        null => [
          Note(l10n.youDataHint),
          button(l10n.youDataRequest, () => unawaited(_requestExport())),
        ],
        ExportState.failed => [
          Note(l10n.youDataFailed),
          button(l10n.youDataRequest, () => unawaited(_requestExport())),
        ],
        ExportState.pending ||
        ExportState.processing ||
        ExportState.unknown => [Note(l10n.youDataPending)],
        ExportState.done => [
          Note(
            expires == null
                ? l10n.youDataReady
                : l10n.youDataReadyUntil(formatDay(expires)),
          ),
          button(
            l10n.youDataDownload,
            () => unawaited(_download(export!.requestId)),
          ),
        ],
      },
    );
  }
}
