/// Thank you and wait, or changes needed.
library;

import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:mila/app/links.dart';
import 'package:mila/core/error_text.dart';
import 'package:mila/core/errors.dart';
import 'package:mila/core/notifications.dart';
import 'package:mila/core/photo_urls.dart';
import 'package:mila/core/platform/platform.dart';
import 'package:mila/core/session.dart';
import 'package:mila/data/providers.dart';
import 'package:mila/features/review/application/review.dart';
import 'package:mila/l10n/app_localizations.dart';
import 'package:mila/ui/mila_ui.dart';

class ReviewScreen extends ConsumerStatefulWidget {
  const new({super.key});

  @override
  ConsumerState<ReviewScreen> createState() => _ReviewScreenState();
}

class _ReviewScreenState extends ConsumerState<ReviewScreen> {
  PushPermission? _push;
  late final AppLifecycleListener _lifecycle;
  bool _checking = false;
  bool _checked = false;
  bool _leaving = false;
  AppError? _error;

  @override
  void initState() {
    super.initState();
    _lifecycle = AppLifecycleListener(
      onResume: () => unawaited(_readPermission()),
    );
    unawaited(_readPermission());
    final reported = ref.read(reviewReportedProvider.notifier);
    ref.listenManual(sessionProvider, (_, session) {
      if (session is SignedIn) {
        final state = session.onboarding.state;
        // After the frame: a provider may not change while one is building.
        unawaited(Future.microtask(() => reported.report(state)));
      }
    }, fireImmediately: true);
  }

  @override
  void dispose() {
    _lifecycle.dispose();
    super.dispose();
  }

  Future<void> _readPermission() async {
    final service = ref.read(pushProvider);
    final permission = service.available
        ? await service.permission()
        : PushPermission.unavailable;
    if (mounted) setState(() => _push = permission);
  }

  Future<void> _allow() async {
    final permission = await ref.read(deviceRegistrarProvider).enable();
    if (mounted) setState(() => _push = permission);
  }

  Future<void> _check() async {
    setState(() {
      _checking = true;
      _checked = false;
      _error = null;
    });
    AppError? error;
    try {
      await ref.read(sessionProvider.notifier).refresh();
      if (mounted) ref.invalidate(reviewProvider);
    } on AppError catch (failure) {
      error = failure;
    }
    if (!mounted) return;
    setState(() {
      _checking = false;
      _checked = error == null;
      _error = error;
    });
  }

  Future<void> _signOut() async {
    setState(() => _leaving = true);
    await ref.read(sessionProvider.notifier).signOut();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final state = ref.watch(
      sessionProvider.select(
        (session) => session is SignedIn ? session.onboarding.state : null,
      ),
    );
    final review = ref.watch(reviewProvider);
    final data = review.value;
    final rejected = state == OnboardingState.rejected;
    final refused = rejected && (data?.refused ?? false);

    if (data == null) {
      final error = review.error;
      return MilaScaffold(
        body: Padding(
          padding: const EdgeInsets.only(top: 32),
          child: error == null
              ? SkeletonRows(semanticLabel: l10n.reviewLoading)
              : ErrorBlock(
                  message: errorText(error, l10n),
                  retryLabel: l10n.coreRetry,
                  onRetry: () => ref.invalidate(reviewProvider),
                ),
        ),
      );
    }

    final error = _error;
    return MilaScaffold(
      onRefresh: _check,
      footer: refused
          ? MilaButton(
              label: l10n.reviewWriteToUs,
              onPressed: () => context.push(Paths.earlyContact),
            )
          : rejected
          ? MilaButton(
              label: l10n.reviewEdit,
              onPressed: () => context.push(Paths.profile),
            )
          : MilaButton(
              label: l10n.reviewCheckAgain,
              variant: MilaButtonVariant.outline,
              loading: _checking,
              onPressed: () => unawaited(_check()),
            ),
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const SizedBox(height: 40),
          if (refused)
            ..._refused(l10n, data)
          else if (rejected)
            ..._changes(l10n, data)
          else
            ..._waiting(l10n, data),
          if (error != null)
            _Line(text: errorText(error, l10n), danger: true)
          else if (_checked && !rejected)
            _Line(text: l10n.reviewStillWaiting),
          const SizedBox(height: 16),
          if (!refused)
            MilaRow(
              title: l10n.reviewSeeProfile,
              onTap: () => context.push(Paths.preview),
            ),
          MilaRow(
            title: l10n.youUpdatesTitle,
            onTap: () => unawaited(context.push(Paths.earlyUpdates)),
          ),
          if (!refused)
            MilaRow(
              title: l10n.youContactTitle,
              onTap: () => unawaited(context.push(Paths.earlyContact)),
            ),
          MilaRow(
            title: l10n.youMessages,
            onTap: () => unawaited(context.push(Paths.earlyMessages)),
          ),
          MilaRow(
            title: l10n.youDeleteTitle,
            onTap: () => unawaited(context.push(Paths.earlyDelete)),
          ),
          Align(
            alignment: AlignmentDirectional.centerStart,
            child: MilaButton(
              label: l10n.reviewSignOut,
              variant: MilaButtonVariant.text,
              expand: false,
              loading: _leaving,
              onPressed: () => unawaited(_signOut()),
            ),
          ),
        ],
      ),
    );
  }

  List<Widget> _waiting(AppLocalizations l10n, ReviewData data) {
    StatusRow step(int number, String label, {bool done = true}) => StatusRow(
      number: number,
      label: label,
      status: done ? l10n.reviewDone : l10n.reviewPending,
      tone: done ? StatusTone.done : StatusTone.pending,
    );
    return [
      MilaHeading(
        title: data.firstName.isEmpty
            ? l10n.reviewThanksNoName
            : l10n.reviewThanks(data.firstName),
        subtitle: l10n.reviewWaitingMessage,
        large: true,
      ),
      const SizedBox(height: 28),
      step(1, l10n.reviewStepVerify),
      step(2, l10n.reviewStepInterview),
      step(3, l10n.reviewStepProfile),
      step(4, l10n.reviewStepReview, done: false),
      ..._notifications(l10n),
    ];
  }

  List<Widget> _notifications(AppLocalizations l10n) {
    return switch (_push) {
      null => const [],
      PushPermission.notAsked => [
        const SizedBox(height: 24),
        _Line(text: l10n.reviewNotifyMessage),
        const SizedBox(height: 12),
        MilaButton(
          label: l10n.reviewAllowNotifications,
          onPressed: () => unawaited(_allow()),
        ),
      ],
      PushPermission.granted => [_Line(text: l10n.reviewNotificationsOn)],
      PushPermission.denied => [_Line(text: l10n.reviewNotificationsOff)],
      PushPermission.unavailable => [_Line(text: l10n.reviewNoPush)],
    };
  }

  List<Widget> _refused(AppLocalizations l10n, ReviewData data) {
    final colors = context.colors;
    final type = context.type;
    return [
      MilaHeading(
        title: l10n.reviewRefusedTitle,
        subtitle: l10n.reviewRefusedMessage,
        large: true,
      ),
      if (data.note case final note? when note.isNotEmpty) ...[
        Padding(
          padding: const EdgeInsets.only(top: 28, bottom: 8),
          child: Semantics(
            header: true,
            child: Text(
              l10n.reviewNoteLabel,
              style: type.label.copyWith(color: colors.ink2),
            ),
          ),
        ),
        Text(note, style: type.body.copyWith(color: colors.ink)),
      ],
    ];
  }

  List<Widget> _changes(AppLocalizations l10n, ReviewData data) {
    final colors = context.colors;
    final type = context.type;
    final note = data.note;

    Widget label(String text) => Padding(
      padding: const EdgeInsets.only(top: 28, bottom: 8),
      child: Semantics(
        header: true,
        child: Text(text, style: type.label.copyWith(color: colors.ink2)),
      ),
    );

    return [
      MilaHeading(title: l10n.reviewChangeTitle, large: true),
      label(l10n.reviewNoteLabel),
      // Body text: a note that asks for several things must not push the rows
      // that follow off the screen.
      Text(
        note == null || note.isEmpty ? l10n.reviewNoteMissing : note,
        style: type.body.copyWith(color: colors.ink),
      ),
      if (data.marked.isNotEmpty) ...[
        label(l10n.reviewMarked),
        for (final item in data.marked)
          MilaRow(
            leading: item.path == null
                ? null
                : MilaThumb(
                    image: ref
                        .watch(photoProvider((path: item.path!, small: false)))
                        .value,
                    initial: data.firstName,
                  ),
            title: item.photoNumber == null
                ? item.question ?? l10n.reviewNotAccepted
                : l10n.reviewPhotoN(item.photoNumber!),
            subtitle: item.reason ?? l10n.reviewNotAccepted,
          ),
      ],
    ];
  }
}

class _Line extends StatelessWidget {
  const new({required this.text, this.danger = false});

  final String text;
  final bool danger;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(top: 16),
    child: Semantics(
      liveRegion: true,
      child: Text(
        text,
        style: context.type.body.copyWith(
          color: danger ? context.colors.danger : context.colors.ink2,
        ),
      ),
    ),
  );
}
