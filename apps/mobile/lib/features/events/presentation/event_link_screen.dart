/// `/e/:code`, the link on an event's poster: finds the event behind the code.
library;

import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:mila/app/links.dart';
import 'package:mila/core/errors.dart';
import 'package:mila/data/providers.dart';
import 'package:mila/l10n/app_localizations.dart';
import 'package:mila/ui/mila_ui.dart';

class EventLinkScreen extends ConsumerStatefulWidget {
  const new(this.code, {super.key});

  final String code;

  @override
  ConsumerState<EventLinkScreen> createState() => _EventLinkScreenState();
}

class _EventLinkScreenState extends ConsumerState<EventLinkScreen> {
  @override
  void initState() {
    super.initState();
    unawaited(_open());
  }

  /// A code that no longer works, or no connection, leaves the list of events.
  Future<void> _open() async {
    String? eventId;
    try {
      final repository = ref.read(joinRepositoryProvider);
      eventId = (await repository.checkCode(widget.code)).eventId;
    } on AppError {
      eventId = null;
    }
    if (!mounted) return;
    context.go(eventId == null ? Paths.events : Paths.event(eventId));
  }

  @override
  Widget build(BuildContext context) => MilaScaffold(
    body: SkeletonRows(
      semanticLabel: AppLocalizations.of(context).eventsLoading,
    ),
  );
}
