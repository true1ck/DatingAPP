/// The ticket: the code the host scans or types at the door. It opens with no
/// connection, and notices by itself when the member has been checked in.
library;

import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:mila/app/links.dart';
import 'package:mila/core/analytics.dart';
import 'package:mila/core/clock.dart';
import 'package:mila/core/connectivity.dart';
import 'package:mila/core/platform/platform.dart';
import 'package:mila/domain/event.dart';
import 'package:mila/features/events/application/event_rules.dart';
import 'package:mila/features/events/application/events_providers.dart';
import 'package:mila/features/events/presentation/event_parts.dart';
import 'package:mila/features/events/presentation/event_words.dart';
import 'package:mila/l10n/app_localizations.dart';
import 'package:mila/ui/mila_ui.dart';
import 'package:qr_flutter/qr_flutter.dart';

/// How often an open ticket asks whether the member has been checked in.
const _askAgain = Duration(seconds: 8);

class TicketScreen extends ConsumerStatefulWidget {
  const new(this.eventId, {super.key});

  final String eventId;

  @override
  ConsumerState<TicketScreen> createState() => _TicketScreenState();
}

class _TicketScreenState extends ConsumerState<TicketScreen> {
  Timer? _timer;
  late final AppLifecycleListener _lifecycle;

  @override
  void initState() {
    super.initState();
    _lifecycle = AppLifecycleListener(onResume: _read);
    _timer = Timer.periodic(_askAgain, (_) => _ask());
  }

  @override
  void dispose() {
    _timer?.cancel();
    _lifecycle.dispose();
    super.dispose();
  }

  void _read() => ref.invalidate(eventProvider(widget.eventId));

  /// Only while the host could be scanning it.
  void _ask() {
    final event = ref.read(eventProvider(widget.eventId)).value;
    if (event == null || checkedIn(event)) return;
    if (!doorIsOpen(event, ref.read(clockProvider)())) return;
    if (!ref.read(connectivityProvider)) return;
    _read();
  }

  @override
  Widget build(BuildContext context) {
    final id = widget.eventId;
    ref.listen(eventProvider(id), (previous, next) {
      final before = previous?.value;
      final after = next.value;
      if (before == null || after == null) return;
      if (!checkedIn(before) && checkedIn(after)) {
        ref.read(analyticsProvider).track(AnalyticsEvent.eventCheckedIn, {
          'event_id': id,
        });
        ref.read(hapticsProvider).success();
      }
    });
    final read = ref.watch(eventProvider(id));
    final event = read.value;
    void onBack() => goBack(context, Paths.event(id));
    if (event == null) {
      if (!read.hasError) return EventLoading(onBack: onBack);
      return EventMissing(error: read.error!, onRetry: _read, onBack: onBack);
    }
    return _Ticket(event: event, onBack: onBack);
  }
}

class _Ticket extends ConsumerWidget {
  const new({required this.event, required this.onBack});

  final Event event;
  final VoidCallback onBack;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final colors = context.colors;
    final type = context.type;
    final now = ref.watch(clockProvider)();
    final inBrowser = ref.watch(inBrowserProvider);
    final id = event.eventId;
    final code = hasTicket(event) ? event.myRsvp!.ticketCode! : null;
    final over = phaseOf(event, now) == EventPhase.over;
    final about = MilaButton(
      label: l10n.eventsAbout,
      variant: MilaButtonVariant.text,
      onPressed: () => context.go(Paths.event(id)),
    );
    final pick = canPick(event)
        ? MilaButton(
            label: l10n.eventsPickPeople,
            onPressed: () => context.go(Paths.picks(id)),
          )
        : null;

    final none = switch (null) {
      _ when event.cancelled => (
        l10n.eventsCancelledTitle,
        l10n.eventsCancelledMessage,
      ),
      _ when code == null => (
        l10n.eventsNoTicketTitle,
        l10n.eventsNoTicketMessage,
      ),
      _ when over && !checkedIn(event) => (l10n.eventsOver, null),
      _ => null,
    };
    if (none != null) {
      final (title, message) = none;
      return MilaScaffold(
        onBack: onBack,
        backLabel: l10n.eventsBack,
        body: EmptyBlock(
          title: title,
          message: message,
          actionLabel: l10n.eventsAbout,
          onAction: () => context.go(Paths.event(id)),
        ),
      );
    }

    final place = placeLine(event);
    final window = MilaWindow.of(context);
    // With little room the code comes first: it is what the door needs.
    final codeFirst =
        window.small ||
        window.short ||
        MediaQuery.textScalerOf(context).scale(10) > 14;
    final what = [
      Semantics(
        header: true,
        child: Text(event.title, style: type.title.copyWith(color: colors.ink)),
      ),
      const SizedBox(height: 6),
      Text(
        whenLine(event.startsAt, l10n),
        style: type.body.copyWith(color: colors.ink),
      ),
      if (place != null)
        Text(place, style: type.body.copyWith(color: colors.ink2)),
    ];
    final ticket = [
      _Code(code!),
      const SizedBox(height: 16),
      Text(
        inBrowser ? l10n.eventsTicketScreenshot : l10n.eventsTicketOffline,
        textAlign: TextAlign.center,
        style: type.small.copyWith(color: colors.ink2),
      ),
    ];

    return MilaScaffold(
      onBack: onBack,
      backLabel: l10n.eventsBack,
      footer: pick ?? about,
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            l10n.eventsTicketDoor,
            style: type.label.copyWith(color: colors.ink2),
          ),
          const SizedBox(height: 4),
          if (checkedIn(event)) ...[
            SayLine(l10n.eventsCheckedIn, strong: true),
            const SizedBox(height: 8),
          ],
          if (codeFirst) ...[
            const SizedBox(height: 8),
            ...ticket,
            const SizedBox(height: 24),
            ...what,
          ] else ...[
            ...what,
            const SizedBox(height: 20),
            ...ticket,
          ],
        ],
      ),
    );
  }
}

/// The code as a square to scan, on white whatever the theme, and in type for
/// a host who would rather key it in.
class _Code extends StatelessWidget {
  const new(this.code);

  final String code;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final colors = context.colors;
    final type = context.type;
    final window = MilaWindow.of(context);
    final height = window.size.height;
    // On its side, a phone has no room to stack the two.
    final beside = window.short && window.size.width >= 560;

    final square = LayoutBuilder(
      builder: (context, constraints) {
        // As large as there is room for, and never too small to scan.
        final side = beside
            ? math.max(180, math.min(height * 0.5, 260))
            : math.max(
                200,
                math.min(math.min(constraints.maxWidth, height * 0.45), 340),
              );
        return Semantics(
          label: l10n.eventsTicketQr,
          image: true,
          excludeSemantics: true,
          child: DecoratedBox(
            decoration: BoxDecoration(
              color: MilaPalette.photo.ink,
              border: Border.all(color: colors.hairline),
              borderRadius: MilaBorders.button,
            ),
            child: QrImageView(
              data: code,
              size: side.toDouble(),
              padding: const EdgeInsets.all(20),
              backgroundColor: MilaPalette.photo.ink,
              errorCorrectionLevel: QrErrorCorrectLevel.M,
            ),
          ),
        );
      },
    );
    final typed = Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          l10n.eventsTicketCode,
          style: type.label.copyWith(color: colors.ink2),
        ),
        const SizedBox(height: 4),
        // On one line: a code broken in two is easy to misread.
        FittedBox(
          fit: BoxFit.scaleDown,
          child: Text(
            code,
            style: type.inputLarge.copyWith(
              color: colors.ink,
              letterSpacing: 3,
            ),
          ),
        ),
      ],
    );

    if (beside) {
      return Row(
        children: [
          square,
          const SizedBox(width: 20),
          Expanded(child: typed),
        ],
      );
    }
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [square, const SizedBox(height: 14), typed],
    );
  }
}
