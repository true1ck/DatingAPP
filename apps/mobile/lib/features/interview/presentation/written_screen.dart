import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mila/app/links.dart';
import 'package:mila/core/cache.dart';
import 'package:mila/core/error_text.dart';
import 'package:mila/core/errors.dart';
import 'package:mila/core/logger.dart';
import 'package:mila/data/providers.dart';
import 'package:mila/features/interview/application/interview.dart';
import 'package:mila/features/interview/presentation/interview_views.dart';
import 'package:mila/l10n/app_localizations.dart';
import 'package:mila/ui/mila_ui.dart';

/// The server's limits on a written answer.
const minWritten = 40;
const maxWritten = 400;

const _draftPause = Duration(milliseconds: 500);

/// `/onboarding/written/{n}`: one question answered in words.
class WrittenScreen extends ConsumerWidget {
  const new({required this.number, super.key});

  final int number;

  @override
  Widget build(BuildContext context, WidgetRef ref) => InterviewLoader(
    builder: (context, interview) {
      final written = interview.written;
      if (number < 1 || number > written.length) {
        scheduleMicrotask(() {
          if (context.mounted) context.go(Paths.preferences);
        });
        return const MilaScaffold(body: SizedBox.shrink());
      }
      return _Written(
        key: ValueKey(written[number - 1].id),
        number: number,
        interview: interview,
      );
    },
  );
}

class _Written extends ConsumerStatefulWidget {
  const new({required this.number, required this.interview, super.key});

  final int number;
  final Interview interview;

  @override
  ConsumerState<_Written> createState() => _WrittenState();
}

class _WrittenState extends ConsumerState<_Written> {
  late final InterviewQuestion _question =
      widget.interview.written[widget.number - 1];
  late final _controller = TextEditingController(
    text: widget.interview.answers[_question.id]?.written ?? '',
  );
  late final OfflineCache _cache = ref.read(offlineCacheProvider);
  Timer? _draft;
  bool _busy = false;
  bool _short = false;
  Object? _error;

  String get _draftKey => 'draft.written.${_question.id}';

  @override
  void initState() {
    super.initState();
    unawaited(_restoreDraft());
  }

  @override
  void dispose() {
    if (_draft?.isActive ?? false) {
      _draft!.cancel();
      unawaited(_keepDraft(_controller.text));
    }
    _controller.dispose();
    super.dispose();
  }

  /// What was being typed when the app was last closed.
  Future<void> _restoreDraft() async {
    final before = _controller.text;
    try {
      final saved = await _cache.get(_draftKey);
      if (mounted && saved is String && _controller.text == before) {
        setState(() => _controller.text = saved);
      }
    } on Exception catch (error) {
      logError('draft', error);
    }
  }

  Future<void> _keepDraft(String text) async {
    try {
      await _cache.put(_draftKey, text);
    } on Exception catch (error) {
      logError('draft', error);
    }
  }

  void _typed(String text) {
    _draft?.cancel();
    _draft = Timer(_draftPause, () => unawaited(_keepDraft(text)));
    setState(() {
      _short = false;
      _error = null;
    });
  }

  void _back() => context.go(
    widget.number > 1
        ? Paths.written(widget.number - 1)
        : Paths.interview(widget.interview.quick.length),
  );

  Future<void> _save() async {
    if (_busy) return;
    final text = _controller.text.trim();
    final length = text.characters.length;
    if (length < minWritten || length > maxWritten) {
      setState(() => _short = true);
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await ref
          .read(interviewProvider.notifier)
          .save(_question.id, written: text);
      _draft?.cancel();
      try {
        await _cache.remove(_draftKey);
      } on Exception catch (error) {
        logError('draft', error);
      }
      if (!mounted) return;
      context.go(
        widget.number < widget.interview.written.length
            ? Paths.written(widget.number + 1)
            : Paths.preferences,
      );
    } on AppError catch (error) {
      if (mounted) setState(() => _error = error);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final colors = context.colors;
    final type = context.type;
    final quick = widget.interview.quick.length;
    final total = widget.interview.questions.length;
    final step = quick + widget.number;
    final length = _controller.text.trim().characters.length;
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _back();
      },
      child: MilaScaffold(
        onBack: _back,
        backLabel: l10n.interviewBack,
        stepLabel: l10n.interviewStep(step, total),
        footer: MilaButton(
          label: l10n.interviewNext,
          loading: _busy,
          onPressed: length == 0 ? null : () => unawaited(_save()),
        ),
        body: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            ProgressLine(
              step: step,
              total: total,
              semanticLabel: l10n.interviewProgress(step, total),
            ),
            const SizedBox(height: 28),
            MilaHeading(title: _question.question),
            const SizedBox(height: 10),
            Text(
              l10n.interviewWrittenTip,
              style: type.aside.copyWith(color: colors.ink2),
            ),
            const SizedBox(height: 24),
            MilaField(
              controller: _controller,
              label: l10n.interviewWrittenLabel,
              minLines: 5,
              maxLines: null,
              maxLength: maxWritten,
              counterLabel: l10n.interviewCounter,
              helperText: l10n.interviewWrittenHelp(minWritten),
              errorText: length > maxWritten
                  ? l10n.interviewTooLong(maxWritten)
                  : _short
                  ? l10n.interviewTooShort(minWritten)
                  : _error == null
                  ? null
                  : errorText(_error!, l10n),
              onChanged: _typed,
            ),
          ],
        ),
      ),
    );
  }
}
