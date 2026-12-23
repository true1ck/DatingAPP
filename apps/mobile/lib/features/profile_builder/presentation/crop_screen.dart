/// Choosing the 4:5 part of a picture that will be sent.
library;

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart' show Theme;
import 'package:mila/app/links.dart';
import 'package:mila/features/profile_builder/application/photo_prep.dart';
import 'package:mila/features/profile_builder/application/uploads.dart';
import 'package:mila/features/profile_builder/presentation/crop_frame.dart';
import 'package:mila/l10n/app_localizations.dart';
import 'package:mila/ui/mila_ui.dart';

class CropScreen extends ConsumerStatefulWidget {
  const new({this.editing = false, super.key});

  final bool editing;

  @override
  ConsumerState<CropScreen> createState() => _CropScreenState();
}

class _CropScreenState extends ConsumerState<CropScreen> {
  final _window = CropWindow();
  late final PickedPhoto? _picked = ref.read(pickedPhotoProvider);
  late Uint8List? _bytes = _picked?.bytes;
  bool _working = false;
  String? _problem;

  @override
  void dispose() {
    _window.dispose();
    super.dispose();
  }

  void _leave() => context.canPop()
      ? context.pop()
      : context.go(widget.editing ? Paths.edit : Paths.profile);

  /// Runs heavy picture work after the spinner has been drawn: on the web it
  /// blocks the page.
  Future<R> _heavy<T, R>(R Function(T) work, T input) async {
    setState(() {
      _working = true;
      _problem = null;
    });
    await Future<void>.delayed(const Duration(milliseconds: 50));
    return await compute(work, input);
  }

  Future<void> _rotate(Uint8List bytes) async {
    final turned = await _heavy(turnClockwise, bytes);
    if (!mounted) return;
    setState(() {
      _bytes = turned;
      _working = false;
    });
  }

  Future<void> _use(Uint8List bytes) async {
    final crop = _window.read(bytes);
    if (crop == null) return;
    final failed = AppLocalizations.of(context).profileBuilderCropFailed;
    final uploads = ref.read(uploadsProvider.notifier);
    final picked = ref.read(pickedPhotoProvider.notifier);
    final jpeg = await _heavy(finishCrop, crop);
    if (!mounted) return;
    if (jpeg == null) {
      setState(() {
        _working = false;
        _problem = failed;
      });
      return;
    }
    uploads.add(jpeg, replacing: _picked?.replacing);
    picked.clear();
    _leave();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final bytes = _bytes;
    final size = bytes == null ? null : pictureSize(bytes);
    if (bytes == null || size == null) {
      // Opened without a picture, for example after a reload.
      return MilaScaffold(
        onBack: _leave,
        backLabel: l10n.profileBuilderBack,
        body: EmptyBlock(
          title: l10n.profileBuilderNoPicture,
          actionLabel: l10n.profileBuilderBack,
          onAction: _leave,
        ),
      );
    }
    // Turned on its side, a narrow picture may no longer be enough.
    final fits = cropWidthOf(size.width, size.height) >= minimumWidth;
    final problem = fits ? _problem : l10n.profileBuilderCropTooSmall;
    return Theme(
      data: photoTheme(),
      child: Builder(
        builder: (context) => MilaScaffold(
          onBack: _leave,
          backLabel: l10n.profileBuilderBack,
          scroll: false,
          body: Column(
            children: [
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 8),
                  child: CropFrame(
                    bytes: bytes,
                    imageSize: Size(
                      size.width.toDouble(),
                      size.height.toDouble(),
                    ),
                    window: _window,
                    semanticLabel: l10n.profileBuilderCropHint,
                  ),
                ),
              ),
              Padding(
                padding: const EdgeInsets.only(bottom: 4),
                child: Semantics(
                  liveRegion: problem != null,
                  child: Text(
                    problem ?? l10n.profileBuilderCropHint,
                    textAlign: TextAlign.center,
                    style: context.type.small.copyWith(
                      color: context.colors.ink,
                    ),
                  ),
                ),
              ),
            ],
          ),
          footer: Row(
            children: [
              Expanded(
                child: MilaButton(
                  label: l10n.profileBuilderRotate,
                  variant: MilaButtonVariant.outlineOnDark,
                  onPressed: _working ? null : () => unawaited(_rotate(bytes)),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: MilaButton(
                  label: l10n.profileBuilderUsePhoto,
                  variant: MilaButtonVariant.white,
                  loading: _working,
                  onPressed: fits ? () => unawaited(_use(bytes)) : null,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
