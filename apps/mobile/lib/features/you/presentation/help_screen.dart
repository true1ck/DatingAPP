/// Help and safety. The numbers to call come first and need no connection.
library;

import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:mila/app/links.dart';
import 'package:mila/core/config.dart';
import 'package:mila/core/formats.dart';
import 'package:mila/core/platform/platform.dart';
import 'package:mila/data/providers.dart';
import 'package:mila/features/you/application/you.dart';
import 'package:mila/features/you/presentation/you_page.dart';
import 'package:mila/l10n/app_localizations.dart';
import 'package:mila/ui/mila_ui.dart';

/// India's women's helpline and cyber fraud line.
const _womensHelpline = '181';
const _fraudLine = '1930';

class HelpScreen extends ConsumerWidget {
  const new({this.hub = false, super.key});

  /// Shown to someone asked to agree to the notice again, outside the tabs:
  /// their dates and whom they can report are here too.
  final bool hub;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final config = ref.watch(configProvider).value;
    final line = config?.safetyPhone;
    final email = config?.supportEmail ?? '';
    void go(String path) => unawaited(context.push(path));

    return YouPage(
      title: l10n.youHelpSafety,
      backTo: hub ? Paths.root : Paths.you,
      children: [
        const EmergencyRow(),
        const SizedBox(height: 12),
        CallRow(title: l10n.youWomensHelpline, number: _womensHelpline),
        CallRow(title: l10n.youFraudLine, number: _fraudLine),
        if (line != null) CallRow(title: l10n.youSafetyLine, number: line),
        if (hub) ..._hub(context, ref, l10n),

        Section(l10n.youBeforeTitle),
        Note(l10n.youBeforeChecks),
        Note(l10n.youBeforePublic),
        Note(l10n.youBeforeShare),
        Section(l10n.youDuringTitle),
        Note(l10n.youDuringCheckin),
        Note(l10n.youDuringLeave),
        Section(l10n.youMoneyTitle),
        Note(l10n.youMoneyNever),
        Section(l10n.youReportTitle),
        Note(l10n.youReportHow),

        Section(l10n.youMyReports),
        Loaded<List<MyReport>>(
          value: ref.watch(reportsProvider),
          onRetry: () => ref.invalidate(reportsProvider),
          rows: 2,
          builder: (reports) => reports.isEmpty
              ? Note(l10n.youNoReports)
              : Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    for (final report in reports) _report(l10n, report),
                  ],
                ),
        ),

        Section(l10n.youHowTitle),
        Note(l10n.youHow),

        Section(l10n.youTouch),
        MilaRow(
          title: l10n.youContactTitle,
          onTap: () => go(hub ? Paths.earlyContact : Paths.contact),
        ),
        MilaRow(
          title: l10n.youMessages,
          onTap: () => go(hub ? Paths.earlyMessages : Paths.messages),
        ),
        if (email.isNotEmpty)
          MilaRow(
            title: l10n.youEmail,
            subtitle: email,
            onTap: () => unawaited(
              ref
                  .read(hostedPageProvider)
                  .open(Uri(scheme: 'mailto', path: email)),
            ),
          ),

        Section(l10n.youLegal),
        for (final (document, title) in [
          ('privacy', l10n.youPolicy),
          ('terms', l10n.youTerms),
          ('community', l10n.youCommunity),
          ('refunds', l10n.youRefunds),
          ('licences', l10n.youLicences),
        ])
          MilaRow(title: title, onTap: () => go(Paths.legal(document))),
      ],
    );
  }

  /// Each date's own page has check-in, sharing, help and reporting; the list
  /// under it reaches those met without one.
  List<Widget> _hub(
    BuildContext context,
    WidgetRef ref,
    AppLocalizations l10n,
  ) => [
    Section(l10n.youSafetyDates),
    Loaded<DateList>(
      value: ref.watch(safetyDatesProvider),
      onRetry: () => ref.invalidate(safetyDatesProvider),
      rows: 1,
      builder: (dates) {
        final shown = [...dates.upcoming, ...dates.past.take(5)];
        return shown.isEmpty
            ? Note(l10n.youSafetyNoDates)
            : Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  for (final date in shown)
                    MilaRow(
                      title: date.other.isBlank
                          ? l10n.youSomeone
                          : date.other.firstName,
                      subtitle: _when(l10n, date),
                      onTap: () => unawaited(
                        context.push(Paths.safetyDate(date.dateId)),
                      ),
                    ),
                ],
              );
      },
    ),
    Section(l10n.youSafetyPeople),
    Loaded<List<SafetyPerson>>(
      value: ref.watch(reportableProvider),
      onRetry: () => ref.invalidate(reportableProvider),
      rows: 1,
      builder: (people) => people.isEmpty
          ? Note(l10n.youSafetyNobody)
          : Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                for (final person in people)
                  MilaRow(
                    title: l10n.youSafetyReport(person.firstName),
                    subtitle: switch (person.context) {
                      ContextType.event => l10n.youSafetyFromEvent,
                      ContextType.date => l10n.youSafetyFromDate,
                      _ => l10n.youSafetyFromIntro,
                    },
                    onTap: () => unawaited(
                      context.push(
                        Paths.report(
                          context: person.context,
                          contextId: person.contextId,
                          userId: person.id,
                        ),
                        extra: person.firstName,
                      ),
                    ),
                  ),
              ],
            ),
    ),
  ];

  String _when(AppLocalizations l10n, DateCard date) {
    final slot = date.slot;
    if (date.status == DateStatus.cancelled) return l10n.youSafetyCancelled;
    if (slot == null) return l10n.youSafetyNoTime;
    return l10n.youSafetyWhen(
      formatDay(slot.startsAt),
      formatTime(slot.startsAt),
      slot.venue.name,
    );
  }

  Widget _report(AppLocalizations l10n, MyReport report) {
    final category = switch (report.category) {
      ReportCategory.fake => l10n.reportFake,
      ReportCategory.scam => l10n.reportScam,
      ReportCategory.harassment => l10n.reportHarassment,
      ReportCategory.safety => l10n.reportSafety,
      ReportCategory.underage => l10n.youReportUnderage,
      ReportCategory.inappropriate => l10n.reportInappropriate,
      ReportCategory.noShow => l10n.reportNoShow,
      ReportCategory.other => l10n.reportOther,
    };
    final status = switch (report.status) {
      ReportStatus.open || ReportStatus.unknown => l10n.youReportReceived,
      ReportStatus.inReview => l10n.youReportInReview,
      ReportStatus.actioned => l10n.youReportActioned,
      ReportStatus.dismissed => l10n.youReportClosed,
    };
    // The reference the member was given when they sent it.
    final reference =
        'R-${report.id.replaceAll('-', '').padRight(8).substring(0, 8).trim()}'
            .toUpperCase();
    return MergeSemantics(
      child: MilaRow(
        kicker: formatDay(report.createdAt),
        title: category,
        subtitle: l10n.youReportLine(status, reference),
      ),
    );
  }
}
