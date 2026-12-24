/// The six places for photos, with everything that can be done to one.
library;

import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart'
    show CircularProgressIndicator, Ink, InkWell, Material, MaterialType;
import 'package:mila/app/links.dart';
import 'package:mila/core/error_text.dart';
import 'package:mila/core/errors.dart';
import 'package:mila/core/platform/platform.dart';
import 'package:mila/data/providers.dart';
import 'package:mila/domain/enums.dart';
import 'package:mila/features/profile_builder/application/builder.dart';
import 'package:mila/features/profile_builder/application/photo_prep.dart';
import 'package:mila/features/profile_builder/application/uploads.dart';
import 'package:mila/features/profile_builder/presentation/words.dart';
import 'package:mila/l10n/app_localizations.dart';
import 'package:mila/ui/mila_ui.dart';

const _gap = 8.0;

class PhotoGrid extends ConsumerStatefulWidget {
  const new({required this.data, required this.editing, super.key});

  final BuilderData data;
  final bool editing;

  @override
  ConsumerState<PhotoGrid> createState() => _PhotoGridState();
}

class _PhotoGridState extends ConsumerState<PhotoGrid> {
  /// The last thing that did not work, already worded.
  String? _problem;
  bool _preparing = false;
  final _noticesKey = GlobalKey();

  /// The words are under the six places, often below what is on the screen:
  /// a picture that was not added must not look like a tap that did nothing.
  void _showNotices() => WidgetsBinding.instance.addPostFrameCallback((_) {
    final notices = _noticesKey.currentContext;
    if (notices == null || !notices.mounted) return;
    unawaited(
      Scrollable.ensureVisible(
        notices,
        alignmentPolicy: ScrollPositionAlignmentPolicy.keepVisibleAtEnd,
      ),
    );
  });

  Future<void> _add({String? replacing}) async {
    final l10n = AppLocalizations.of(context);
    final source = await showMilaSheet<PhotoSource>(
      context,
      closeLabel: l10n.coreClose,
      builder: (context) => MilaSheet(
        title: l10n.profileBuilderAddPhoto,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            MilaRow(
              title: l10n.profileBuilderCamera,
              onTap: () => Navigator.of(context).pop(PhotoSource.camera),
            ),
            MilaRow(
              title: l10n.profileBuilderLibrary,
              onTap: () => Navigator.of(context).pop(PhotoSource.library),
            ),
          ],
        ),
      ),
    );
    if (source == null || !mounted) return;
    setState(() {
      _problem = null;
      _preparing = true;
    });
    final picked = await pickPhoto(ref, source, replacing: replacing);
    if (!mounted) return;
    setState(() {
      _preparing = false;
      _problem = switch (picked.problem) {
        null => null,
        PickProblem.unreadable => l10n.profileBuilderCantRead,
        PickProblem.tooSmall => l10n.profileBuilderTooSmall,
        PickProblem.unavailable => l10n.profileBuilderCantOpen,
      };
    });
    if (_problem != null) _showNotices();
    if (picked.ready) {
      await context.push(widget.editing ? Paths.editCrop : Paths.crop);
    }
  }

  Future<void> _change(Future<Result<void>> Function() change) async {
    final l10n = AppLocalizations.of(context);
    setState(() => _problem = null);
    final result = await change();
    if (!mounted) return;
    if (result case Failed(:final error)) {
      setState(() => _problem = errorText(error, l10n));
      _showNotices();
    }
  }

  Future<void> _menu(OwnPhoto photo, int index) async {
    final l10n = AppLocalizations.of(context);
    final last = widget.data.photos.length - 1;
    final builder = ref.read(builderProvider.notifier);
    final chosen = await showMilaSheet<VoidCallback>(
      context,
      closeLabel: l10n.coreClose,
      builder: (context) {
        MilaRow row(String title, VoidCallback act, {bool danger = false}) =>
            MilaRow(
              title: title,
              danger: danger,
              chevron: false,
              onTap: () => Navigator.of(context).pop(act),
            );
        return MilaSheet(
          title: l10n.profileBuilderPhotoN(index + 1),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (index > 0) ...[
                row(
                  l10n.profileBuilderMakeMain,
                  () => unawaited(_change(() => builder.move(photo.id, 0))),
                ),
                row(
                  l10n.profileBuilderMoveEarlier,
                  () => unawaited(
                    _change(() => builder.move(photo.id, index - 1)),
                  ),
                ),
              ],
              if (index < last)
                row(
                  l10n.profileBuilderMoveLater,
                  () => unawaited(
                    _change(() => builder.move(photo.id, index + 1)),
                  ),
                ),
              row(
                l10n.profileBuilderReplace,
                () => unawaited(_add(replacing: photo.id)),
              ),
              row(
                l10n.profileBuilderRemove,
                () => unawaited(_change(() => builder.delete(photo.id))),
                danger: true,
              ),
            ],
          ),
        );
      },
    );
    chosen?.call();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final colors = context.colors;
    final type = context.type;
    final photos = widget.data.photos;
    final uploads = ref.watch(uploadsProvider);
    ref.listen(uploadsProvider, (before, now) {
      int stopped(List<Upload>? list) => [
        for (final upload in list ?? const <Upload>[])
          if (upload.stage == UploadStage.failed ||
              upload.stage == UploadStage.refused)
            upload,
      ].length;
      if (stopped(now) > stopped(before)) _showNotices();
    });
    // New pictures take the places after the ones already there; a
    // replacement is shown over the picture it replaces.
    final added = [
      for (final upload in uploads)
        if (upload.stage != UploadStage.refused &&
            !photos.any((photo) => photo.id == upload.replacing))
          upload,
    ];
    final empty = photoLimit - photos.length - added.length;
    final columns = MediaQuery.textScalerOf(context).scale(10) > 13 ? 2 : 3;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          l10n.profileBuilderPhotosHint,
          style: type.small.copyWith(color: colors.ink2),
        ),
        const SizedBox(height: 12),
        LayoutBuilder(
          builder: (context, constraints) {
            final width =
                (constraints.maxWidth - _gap * (columns - 1)) / columns;
            final size = Size(width, width * 5 / 4);
            return Wrap(
              spacing: _gap,
              runSpacing: _gap,
              children: [
                for (final (index, photo) in photos.indexed)
                  _saved(l10n, photo, index, size, uploads),
                for (final (index, upload) in added.indexed)
                  _pending(l10n, upload, photos.length + index, size),
                for (var i = 0; i < empty; i++)
                  _AddTile(
                    key: ValueKey('add-$i'),
                    size: size,
                    label: l10n.profileBuilderAddPhoto,
                    showLabel: i == 0,
                    busy: i == 0 && _preparing,
                    busyLabel: l10n.profileBuilderPreparing,
                    onTap: _preparing ? null : () => unawaited(_add()),
                  ),
              ],
            );
          },
        ),
        Column(
          key: _noticesKey,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: _notices(l10n, uploads),
        ),
      ],
    );
  }

  Widget _saved(
    AppLocalizations l10n,
    OwnPhoto photo,
    int index,
    Size size,
    List<Upload> uploads,
  ) {
    final replacement = uploads
        .where((u) => u.replacing == photo.id && u.stage != UploadStage.refused)
        .firstOrNull;
    if (replacement != null) {
      return _pending(l10n, replacement, index, size);
    }
    final status = moderationText(
      photo.moderation,
      widget.data.me.onboardingState,
      l10n,
    );
    final name = l10n.profileBuilderPhotoN(index + 1);
    final picture = ClipRRect(
      borderRadius: MilaBorders.thumb,
      child: SizedBox.fromSize(
        size: size,
        child: MilaImage(
          image: ownPicture(ref, photo.storagePath),
          initial: widget.data.me.firstName,
        ),
      ),
    );
    final tile = _Tile(
      width: size.width,
      label: [name, if (index == 0) l10n.profileBuilderMain, status].join(', '),
      caption: index == 0 ? '${l10n.profileBuilderMain} · $status' : status,
      onTap: () => unawaited(_menu(photo, index)),
      picture: picture,
    );
    return DragTarget<String>(
      key: ValueKey(photo.id),
      onWillAcceptWithDetails: (details) => details.data != photo.id,
      onAcceptWithDetails: (details) => unawaited(
        _change(
          () => ref.read(builderProvider.notifier).move(details.data, index),
        ),
      ),
      builder: (context, hovering, _) => LongPressDraggable<String>(
        data: photo.id,
        feedback: Opacity(opacity: 0.85, child: picture),
        childWhenDragging: Opacity(opacity: 0.3, child: tile),
        child: Opacity(opacity: hovering.isEmpty ? 1 : 0.6, child: tile),
      ),
    );
  }

  Widget _pending(AppLocalizations l10n, Upload upload, int index, Size size) {
    final failed = upload.stage == UploadStage.failed;
    final status = switch (upload.stage) {
      UploadStage.queued => l10n.profileBuilderQueued,
      UploadStage.sending => l10n.profileBuilderUploading,
      UploadStage.failed => l10n.profileBuilderUploadFailed,
      UploadStage.refused => l10n.profileBuilderRejected,
    };
    return _Tile(
      key: ValueKey(upload.id),
      width: size.width,
      label: '${l10n.profileBuilderPhotoN(index + 1)}, $status',
      caption: status,
      onTap: failed
          ? () => ref.read(uploadsProvider.notifier).retry(upload.id)
          : null,
      picture: ClipRRect(
        borderRadius: MilaBorders.thumb,
        child: SizedBox.fromSize(
          size: size,
          child: Stack(
            fit: StackFit.expand,
            children: [
              Image.memory(
                upload.jpeg,
                fit: BoxFit.cover,
                gaplessPlayback: true,
                excludeFromSemantics: true,
                errorBuilder: (context, error, stack) =>
                    ColoredBox(color: context.colors.soft),
              ),
              ColoredBox(color: context.colors.paper.withValues(alpha: 0.55)),
              Center(
                child: failed
                    ? MilaIcon(MilaIcons.refresh, color: context.colors.ink)
                    : SizedBox.square(
                        dimension: 24,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          color: context.colors.ink,
                        ),
                      ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  /// What did not work, and why a reviewer turned a photo down.
  List<Widget> _notices(AppLocalizations l10n, List<Upload> uploads) {
    final uploader = ref.read(uploadsProvider.notifier);
    final colors = context.colors;

    Widget notice(
      String message, {
      List<(String, VoidCallback)> actions = const [],
    }) => Padding(
      padding: const EdgeInsets.only(top: 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Semantics(
            liveRegion: true,
            child: Text(
              message,
              style: context.type.body.copyWith(color: colors.danger),
            ),
          ),
          if (actions.isNotEmpty)
            Wrap(
              spacing: 16,
              children: [
                for (final (label, act) in actions)
                  MilaButton(
                    label: label,
                    expand: false,
                    variant: MilaButtonVariant.text,
                    onPressed: act,
                  ),
              ],
            ),
        ],
      ),
    );

    return [
      if (_problem case final message?) notice(message),
      for (final upload in uploads)
        if (upload.stage == UploadStage.failed)
          notice(
            errorText(upload.error!, l10n),
            actions: [
              (l10n.profileBuilderRetry, () => uploader.retry(upload.id)),
              (l10n.profileBuilderDiscard, () => uploader.discard(upload.id)),
            ],
          )
        else if (upload.stage == UploadStage.refused)
          notice(
            refusalText(upload.refusal!, l10n),
            actions: [
              (l10n.profileBuilderDiscard, () => uploader.discard(upload.id)),
            ],
          ),
      for (final (index, photo) in widget.data.photos.indexed)
        if (photo.moderation == ModerationStatus.rejected)
          notice(
            [
              l10n.profileBuilderPhotoN(index + 1),
              photo.rejectionReason ?? l10n.profileBuilderRejected,
            ].join(': '),
          ),
    ];
  }
}

/// A picture with a few words under it.
class _Tile extends StatelessWidget {
  const new({
    required this.width,
    required this.label,
    required this.caption,
    required this.picture,
    this.onTap,
    super.key,
  });

  final double width;

  /// Read aloud for the whole tile.
  final String label;
  final String caption;
  final Widget picture;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) => SizedBox(
    width: width,
    child: MergeSemantics(
      child: Semantics(
        button: onTap != null,
        label: label,
        child: Pressable(
          onTap: onTap,
          child: ExcludeSemantics(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                picture,
                const SizedBox(height: 4),
                Text(
                  caption,
                  style: context.type.small.copyWith(
                    color: context.colors.ink2,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    ),
  );
}

class _AddTile extends StatelessWidget {
  const new({
    required this.size,
    required this.label,
    required this.showLabel,
    required this.busy,
    required this.busyLabel,
    required this.onTap,
    super.key,
  });

  final Size size;
  final String label;
  final bool showLabel;
  final bool busy;
  final String busyLabel;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return MergeSemantics(
      child: Semantics(
        button: true,
        label: busy ? busyLabel : label,
        child: Material(
          type: MaterialType.transparency,
          child: InkWell(
            onTap: onTap,
            borderRadius: MilaBorders.thumb,
            child: ExcludeSemantics(
              child: Ink(
                width: size.width,
                height: size.height,
                decoration: BoxDecoration(
                  color: colors.soft,
                  borderRadius: MilaBorders.thumb,
                ),
                child: Center(
                  child: busy
                      ? SizedBox.square(
                          dimension: 24,
                          child: CircularProgressIndicator(
                            strokeWidth: 2,
                            color: colors.ink,
                          ),
                        )
                      : Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            MilaIcon(
                              MilaIcons.plus,
                              size: 24,
                              color: colors.ink,
                            ),
                            if (showLabel && size.width >= 96)
                              Padding(
                                padding: const EdgeInsets.fromLTRB(6, 6, 6, 0),
                                child: Text(
                                  label,
                                  textAlign: TextAlign.center,
                                  maxLines: 2,
                                  overflow: TextOverflow.ellipsis,
                                  style: context.type.small.copyWith(
                                    color: colors.ink2,
                                  ),
                                ),
                              ),
                          ],
                        ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
