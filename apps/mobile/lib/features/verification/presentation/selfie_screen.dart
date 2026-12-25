import 'dart:async';
import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mila/app/links.dart';
import 'package:mila/core/error_text.dart';
import 'package:mila/core/errors.dart';
import 'package:mila/core/ids.dart';
import 'package:mila/core/logger.dart';
import 'package:mila/core/platform/platform.dart';
import 'package:mila/data/providers.dart';
import 'package:mila/data/standing.dart';
import 'package:mila/features/verification/application/verification.dart';
import 'package:mila/features/verification/presentation/verification_text.dart';
import 'package:mila/l10n/app_localizations.dart';
import 'package:mila/ui/mila_ui.dart';

/// The longest side of the shorter edge that is sent; enough to compare faces
/// and far under the server's 5 MB.
const _selfieShortSide = 1080;

/// The selfie asked of a member later: the same camera, sent under the check's
/// own id. With nothing asked, or one already in, it says so.
class NewSelfieScreen extends ConsumerWidget {
  const new({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final standing = ref.watch(standingProvider);
    final asked = standing.value?.newSelfie;
    if (asked != null && !asked.waiting) {
      return SelfieScreen(checkId: asked.id);
    }
    return MilaScaffold(
      onBack: () => context.go(Paths.intros),
      backLabel: l10n.verificationBack,
      body: Padding(
        padding: const EdgeInsets.only(top: 32),
        child: switch (standing) {
          AsyncValue(value: null, :final error?) => ErrorBlock(
            message: errorText(error, l10n),
            retryLabel: l10n.coreRetry,
            onRetry: () => ref.invalidate(standingProvider),
          ),
          AsyncValue(value: null) => SkeletonRows(
            semanticLabel: l10n.verificationLoading,
            count: 2,
          ),
          _ => MilaHeading(
            title: asked == null
                ? l10n.verificationNewNoneTitle
                : l10n.verificationNewSentTitle,
            subtitle: asked == null
                ? l10n.verificationNewNoneMessage
                : l10n.verificationNewSentMessage,
          ),
        },
      ),
    );
  }
}

/// A photo taken now with the front camera. There is no way to pick one from
/// the gallery.
class SelfieScreen extends ConsumerStatefulWidget {
  const new({this.checkId, super.key});

  /// A later check; null for the first selfie, part of the identity check.
  final String? checkId;

  @override
  ConsumerState<SelfieScreen> createState() => _SelfieScreenState();
}

class _SelfieScreenState extends ConsumerState<SelfieScreen> {
  Uint8List? _photo;
  String _uploadKey = '';
  bool _capturing = false;
  bool _sending = false;
  String? _message;

  Future<void> _take() async {
    final l10n = AppLocalizations.of(context);
    setState(() {
      _capturing = true;
      _message = null;
    });
    try {
      final taken = await ref
          .read(selfieCameraProvider)
          .capture(
            context,
            SelfieLabels(
              title: l10n.verificationSelfieTitle,
              capture: l10n.verificationSelfieCapture,
              cancel: l10n.verificationSelfieCancel,
            ),
          );
      if (taken == null || !mounted) return;
      final jpeg = await ref
          .read(photoEncoderProvider)
          .toJpeg(taken, shortSide: _selfieShortSide);
      if (mounted) {
        setState(() {
          _photo = jpeg;
          _uploadKey = newId();
        });
      }
    } on CameraUnavailable {
      if (mounted) setState(() => _message = l10n.verificationNoCamera);
    } on UnsupportedImage catch (error) {
      logError('selfie not readable', error);
      if (mounted) setState(() => _message = l10n.verificationBadPhoto);
    } finally {
      if (mounted) setState(() => _capturing = false);
    }
  }

  Future<void> _send() async {
    final photo = _photo;
    if (photo == null || _sending) return;
    setState(() {
      _sending = true;
      _message = null;
    });
    final l10n = AppLocalizations.of(context);
    try {
      await _upload(photo);
      _done();
    } on RuleError catch (error) {
      if (!mounted) return;
      switch (error.code) {
        // The server has moved on: the status screen says where to.
        case 'not_found' when widget.checkId != null:
          _done();
        case 'already_done' ||
            'already_verified' ||
            'not_admitted' ||
            'consent_required' ||
            'account_closed' ||
            'too_many_attempts':
          ref.read(verificationAttemptProvider.notifier).discard();
          _done();
        case 'no_face' || 'invalid_image' || 'too_large':
          setState(() {
            _photo = null;
            _message = verificationErrorText(error, l10n);
          });
        default:
          setState(() => _message = verificationErrorText(error, l10n));
      }
    } on AppError catch (error) {
      if (mounted) {
        setState(() => _message = verificationErrorText(error, l10n));
      }
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  /// Sends the photo under the attempt in hand. An attempt the server no longer
  /// knows is replaced once.
  Future<void> _upload(Uint8List photo, {bool retried = false}) async {
    if (widget.checkId case final check?) {
      await ref
          .read(verificationRepositoryProvider)
          .submitSelfie(ref: check, jpeg: photo, idempotencyKey: _uploadKey);
      return;
    }
    final attempt = ref.read(verificationAttemptProvider.notifier);
    final session = await attempt.ensure();
    try {
      await ref
          .read(verificationRepositoryProvider)
          .submitSelfie(
            ref: session.ref,
            jpeg: photo,
            idempotencyKey: _uploadKey,
          );
    } on RuleError catch (error) {
      if (error.code != 'not_found' || retried) rethrow;
      attempt.discard();
      _uploadKey = newId();
      await _upload(photo, retried: true);
    }
  }

  /// Where Back and a finished send lead.
  String get _from => widget.checkId == null ? Paths.verify : Paths.intros;

  void _done() {
    if (!mounted) return;
    ref.invalidate(
      widget.checkId == null ? verificationProvider : standingProvider,
    );
    ref.read(hapticsProvider).success();
    context.go(_from);
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final colors = context.colors;
    final type = context.type;
    final photo = _photo;
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) context.go(_from);
      },
      child: MilaScaffold(
        onBack: () => context.go(_from),
        backLabel: l10n.verificationBack,
        footer: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (_message case final message?)
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: Semantics(
                  liveRegion: true,
                  child: Text(
                    message,
                    style: type.small.copyWith(color: colors.danger),
                  ),
                ),
              ),
            if (photo == null)
              MilaButton(
                label: l10n.verificationOpenCamera,
                icon: MilaIcons.camera,
                loading: _capturing,
                onPressed: () => unawaited(_take()),
              )
            else ...[
              MilaButton(
                label: l10n.verificationUsePhoto,
                loading: _sending,
                onPressed: () => unawaited(_send()),
              ),
              MilaButton(
                label: l10n.verificationRetake,
                variant: MilaButtonVariant.text,
                onPressed: _sending ? null : () => unawaited(_take()),
              ),
            ],
          ],
        ),
        body: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            MilaHeading(
              title: l10n.verificationSelfieTitle,
              subtitle: photo == null
                  ? l10n.verificationSelfieTips
                  : l10n.verificationSelfieCheck,
            ),
            const SizedBox(height: 24),
            Center(child: _Oval(photo: photo)),
          ],
        ),
      ),
    );
  }
}

/// Where the face goes, and then the face.
class _Oval extends StatelessWidget {
  const new({required this.photo});

  final Uint8List? photo;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final colors = context.colors;
    final picture = photo;
    // Smaller in a short window, so the actions stay in view.
    final height = (MediaQuery.sizeOf(context).height * 0.38).clamp(160, 320);
    return Semantics(
      label: picture == null
          ? l10n.verificationGuideLabel
          : l10n.verificationPreviewLabel,
      image: true,
      child: SizedBox(
        width: height * 0.74,
        height: height.toDouble(),
        child: DecoratedBox(
          position: DecorationPosition.foreground,
          decoration: ShapeDecoration(
            shape: OvalBorder(side: BorderSide(color: colors.ink, width: 2)),
          ),
          child: ClipOval(
            child: ColoredBox(
              color: colors.soft,
              child: picture == null
                  ? Center(
                      child: MilaIcon(
                        MilaIcons.camera,
                        size: 36,
                        color: colors.ink2,
                      ),
                    )
                  : Image.memory(
                      picture,
                      fit: BoxFit.cover,
                      gaplessPlayback: true,
                      errorBuilder: (context, error, stack) =>
                          const SizedBox.shrink(),
                    ),
            ),
          ),
        ),
      ),
    );
  }
}
