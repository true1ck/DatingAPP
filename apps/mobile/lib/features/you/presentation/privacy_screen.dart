/// Private photos, what the member agreed to, their data, and leaving.
library;

import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:mila/app/links.dart';
import 'package:mila/core/analytics.dart';
import 'package:mila/core/clock.dart';
import 'package:mila/core/config.dart';
import 'package:mila/core/errors.dart';
import 'package:mila/core/formats.dart';
import 'package:mila/core/platform/platform.dart';
import 'package:mila/core/session.dart';
import 'package:mila/data/providers.dart';
import 'package:mila/features/you/application/you.dart';
import 'package:mila/features/you/presentation/you_page.dart';
import 'package:mila/l10n/app_localizations.dart';
import 'package:mila/ui/mila_ui.dart';

const List<ConsentPurpose> _optional = [
  ConsentPurpose.analytics,
  ConsentPurpose.marketing,
  ConsentPurpose.research,
];

class PrivacyScreen extends ConsumerStatefulWidget {
  const new({super.key});

  @override
  ConsumerState<PrivacyScreen> createState() => _PrivacyScreenState();
}

class _PrivacyScreenState extends ConsumerState<PrivacyScreen> {
  /// What is on screen while a change is saved, and after.
  bool? _privatePhotos;
  final _consents = <ConsentPurpose, bool>{};
  bool _saving = false;
  AppError? _photoError;
  AppError? _consentError;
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

  Future<void> _setPrivate({required bool on, required bool before}) async {
    setState(() {
      _privatePhotos = on;
      _saving = true;
      _photoError = null;
    });
    final repository = ref.read(accountRepositoryProvider);
    final result = await Result.guard(
      () => repository.setPrivatePhotos(private: on),
    );
    if (!mounted) return;
    ref.invalidate(meProvider);
    setState(() {
      _saving = false;
      if (result case Failed(:final error)) {
        _privatePhotos = before;
        _photoError = error;
      }
    });
  }

  Future<void> _setConsent(
    ConsentPurpose purpose, {
    required bool granted,
    required bool before,
  }) async {
    setState(() {
      _consents[purpose] = granted;
      _saving = true;
      _consentError = null;
    });
    final repository = ref.read(consentRepositoryProvider);
    final analytics = ref.read(analyticsProvider);
    final userId = ref.read(sessionProvider).userId;
    // Withdrawing takes effect at once, whether or not the server has heard.
    if (purpose == ConsentPurpose.analytics && !granted) analytics.stop();
    final result = await Result.guard(
      () => repository.setConsent(purpose, granted: granted),
    );
    if (result case Ok() when purpose == ConsentPurpose.analytics) {
      if (granted && userId != null) analytics.start(userId);
    }
    if (!mounted) return;
    setState(() {
      _saving = false;
      if (result case Failed(:final error)) {
        _consents[purpose] = before;
        _consentError = error;
      }
    });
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

  Future<void> _refresh() async {
    ref
      ..invalidate(meProvider)
      ..invalidate(consentsProvider)
      ..invalidate(exportProvider);
    setState(() {
      _privatePhotos = null;
      _consents.clear();
    });
    try {
      await ref.read(exportProvider.future);
    } on AppError {
      // The section says so from the provider's state.
    }
  }

  void _go(String path) => unawaited(context.push(path));

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final config = ref.watch(configProvider).value;

    return YouPage(
      title: l10n.youPrivacyTitle,
      onRefresh: _refresh,
      children: [
        Loaded<OwnProfile>(
          value: ref.watch(meProvider),
          onRetry: () => ref.invalidate(meProvider),
          rows: 1,
          builder: (me) {
            final private = _privatePhotos ?? me.privatePhotos;
            return SwitchRow(
              title: l10n.youPrivatePhotos,
              subtitle: l10n.youPrivatePhotosHint,
              value: private,
              onChanged: _saving
                  ? null
                  : (on) => unawaited(_setPrivate(on: on, before: private)),
            );
          },
        ),
        if (_photoError case final error?) Problem(error),
        MilaRow(
          title: l10n.youBlockedTitle,
          onTap: () => _go(Paths.blockedPeople),
        ),

        Section(l10n.youConsents),
        Loaded<List<ConsentRecord>>(
          value: ref.watch(consentsProvider),
          onRetry: () => ref.invalidate(consentsProvider),
          builder: (records) => Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              for (final purpose in _optional) _consent(l10n, purpose, records),
            ],
          ),
        ),
        if (_consentError case final error?) Problem(error),
        Note(l10n.youConsentCore),
        MilaRow(
          title: l10n.youPolicy,
          onTap: () => _go(Paths.legal('privacy')),
        ),

        Section(l10n.youData),
        Loaded<ExportStatus?>(
          value: ref.watch(exportProvider),
          onRetry: () => ref.invalidate(exportProvider),
          rows: 2,
          builder: (export) => _export(l10n, export),
        ),
        if (_exportError case final error?) Problem(error),

        if ((config?.grievanceOfficer.email ?? '').isNotEmpty)
          _contact(l10n.youGrievance, config!.grievanceOfficer),
        if ((config?.privacyContact.email ?? '').isNotEmpty)
          _contact(l10n.youPrivacyContact, config!.privacyContact),

        const SizedBox(height: 16),
        MilaRow(
          title: l10n.youDeleteTitle,
          danger: true,
          onTap: () => _go(Paths.deleteAccount),
        ),
      ],
    );
  }

  Widget _consent(
    AppLocalizations l10n,
    ConsentPurpose purpose,
    List<ConsentRecord> records,
  ) {
    ConsentRecord? latest;
    for (final record in records) {
      if (record.purpose != purpose) continue;
      if (latest == null || record.at.isAfter(latest.at)) latest = record;
    }
    final granted = _consents[purpose] ?? latest?.granted ?? false;
    final (title, hint) = switch (purpose) {
      ConsentPurpose.analytics => (l10n.youAnalytics, l10n.youAnalyticsHint),
      ConsentPurpose.marketing => (l10n.youMarketing, l10n.youMarketingHint),
      ConsentPurpose.research ||
      ConsentPurpose.coreService => (l10n.youResearch, l10n.youResearchHint),
    };
    return SwitchRow(
      title: title,
      subtitle: hint,
      value: granted,
      onChanged: _saving
          ? null
          : (on) =>
                unawaited(_setConsent(purpose, granted: on, before: granted)),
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

  Widget _contact(String role, Contact contact) => MergeSemantics(
    child: MilaRow(
      kicker: role,
      title: contact.name.isEmpty ? contact.email : contact.name,
      subtitle: contact.name.isEmpty ? null : contact.email,
      onTap: () => unawaited(
        ref
            .read(hostedPageProvider)
            .open(Uri(scheme: 'mailto', path: contact.email)),
      ),
    ),
  );
}
