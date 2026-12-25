/// A message to Mila. The answer to it is a reference, not a promise.
library;

import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:mila/app/links.dart';
import 'package:mila/core/config.dart';
import 'package:mila/core/errors.dart';
import 'package:mila/data/providers.dart';
import 'package:mila/features/you/presentation/you_page.dart';
import 'package:mila/l10n/app_localizations.dart';
import 'package:mila/ui/mila_ui.dart';

const _min = 10;
const _max = 2000;

class ContactScreen extends ConsumerStatefulWidget {
  const new({this.early = false, this.about, super.key});

  /// For someone still joining, who has no You tab.
  final bool early;

  /// Chosen already, when the member came here about one thing.
  final SupportTopic? about;

  @override
  ConsumerState<ContactScreen> createState() => _ContactScreenState();
}

class _ContactScreenState extends ConsumerState<ContactScreen> {
  final _message = TextEditingController();
  late SupportTopic? _topic = widget.about;
  bool _sending = false;
  AppError? _error;
  String? _reference;

  @override
  void dispose() {
    _message.dispose();
    super.dispose();
  }

  Future<void> _send(SupportTopic topic) async {
    setState(() {
      _sending = true;
      _error = null;
    });
    final repository = ref.read(accountRepositoryProvider);
    final result = await Result.guard(
      () => repository.contactSupport(topic, _message.text.trim()),
    );
    if (!mounted) return;
    setState(() {
      _sending = false;
      switch (result) {
        case Ok(:final value):
          _reference = value;
          // "Done" now stands where "Send message" was.
          TapGuard.screenChanged();
        case Failed(:final error):
          _error = error;
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final reference = _reference;
    final home = widget.early ? Paths.root : Paths.help;
    if (reference != null) {
      return YouPage(
        title: l10n.youSentTitle,
        backTo: home,
        footer: MilaButton(
          label: l10n.youDone,
          onPressed: () => context.canPop() ? context.pop() : context.go(home),
        ),
        children: [
          Semantics(
            liveRegion: true,
            child: Note(l10n.youSentReference(reference)),
          ),
          if (widget.early)
            MilaRow(
              title: l10n.youMessages,
              onTap: () => unawaited(context.push(Paths.earlyMessages)),
            )
          else
            Note(l10n.youSentFind),
        ],
      );
    }

    final topic = _topic;
    final length = _message.text.trim().characters.length;
    final email = ref.watch(configProvider).value?.supportEmail ?? '';
    return YouPage(
      title: l10n.youContactTitle,
      backTo: home,
      // A message that did not go says so beside the button, with the other
      // way to reach someone.
      footer: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (_error case final error?) ...[
            Problem(error),
            if (email.isNotEmpty) Note(l10n.youWriteTo(email)),
            const SizedBox(height: 12),
          ],
          // The topics can be off the screen: say that one is still missing.
          if (topic == null && length >= _min) ...[
            Semantics(liveRegion: true, child: Note(l10n.youChooseTopic)),
            const SizedBox(height: 12),
          ],
          MilaButton(
            label: l10n.youSendMessage,
            loading: _sending,
            onPressed: topic != null && length >= _min && length <= _max
                ? () => unawaited(_send(topic))
                : null,
          ),
        ],
      ),
      children: [
        if (topic == SupportTopic.safety) ...[
          const EmergencyRow(),
          const SizedBox(height: 16),
        ],
        for (final value in SupportTopic.values)
          if (value != SupportTopic.appeal || widget.about == value)
            RadioRow(
              title: switch (value) {
                SupportTopic.help => l10n.youTopicHelp,
                SupportTopic.payment => l10n.youTopicPayment,
                SupportTopic.safety => l10n.youTopicSafety,
                SupportTopic.grievance => l10n.youTopicGrievance,
                SupportTopic.privacy => l10n.youTopicPrivacy,
                SupportTopic.appeal => l10n.youTopicAppeal,
              },
              selected: value == topic,
              onTap: _sending ? null : () => setState(() => _topic = value),
            ),
        // How long the server gives staff to answer.
        if (topic != null) ...[
          const SizedBox(height: 12),
          Note(switch (topic) {
            SupportTopic.safety || SupportTopic.grievance => l10n.youReplyDay,
            _ => l10n.youReplyDays,
          }),
        ],
        const SizedBox(height: 20),
        MilaField(
          controller: _message,
          label: l10n.youMessage,
          helperText: l10n.youMessageHint(_min),
          maxLength: _max,
          counterLabel: l10n.youMessageCounter,
          minLines: 4,
          maxLines: null,
          enabled: !_sending,
          onChanged: (_) => setState(() {}),
        ),
      ],
    );
  }
}
