/// Photos on their way to the server. They keep going while the member does
/// other things, one at a time so that each gets its own place.
library;

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:mila/core/errors.dart';
import 'package:mila/core/ids.dart';
import 'package:mila/core/session.dart';
import 'package:mila/data/providers.dart';
import 'package:mila/domain/enums.dart';
import 'package:mila/features/profile_builder/application/builder.dart';

enum UploadStage { queued, sending, failed, refused }

@immutable
final class Upload {
  const new({
    required this.id,
    required this.jpeg,
    this.replacing,
    this.stage = UploadStage.queued,
    this.error,
    this.refusal,
  });

  /// The photo id, the same on every retry so the photo is added once.
  final String id;
  final Uint8List jpeg;

  /// The photo this one takes the place of.
  final String? replacing;
  final UploadStage stage;

  /// Why it did not arrive; trying again may work.
  final AppError? error;

  /// Why the server would not have this picture.
  final UploadRejection? refusal;

  Upload at(UploadStage stage, {AppError? error, UploadRejection? refusal}) =>
      Upload(
        id: id,
        jpeg: jpeg,
        replacing: replacing,
        stage: stage,
        error: error,
        refusal: refusal,
      );
}

final uploadsProvider = NotifierProvider<UploadsNotifier, List<Upload>>(
  UploadsNotifier.new,
);

class UploadsNotifier extends Notifier<List<Upload>> {
  bool _sending = false;

  @override
  List<Upload> build() {
    ref.watch(sessionProvider.select((session) => session.userId));
    return const [];
  }

  void add(Uint8List jpeg, {String? replacing}) {
    state = [...state, Upload(id: newId(), jpeg: jpeg, replacing: replacing)];
    unawaited(_pump());
  }

  void retry(String id) {
    _move(id, UploadStage.queued);
    unawaited(_pump());
  }

  void discard(String id) => state = [
    for (final upload in state)
      if (upload.id != id) upload,
  ];

  void _move(
    String id,
    UploadStage stage, {
    AppError? error,
    UploadRejection? refusal,
  }) => state = [
    for (final upload in state)
      if (upload.id == id)
        upload.at(stage, error: error, refusal: refusal)
      else
        upload,
  ];

  Future<void> _pump() async {
    if (_sending) return;
    _sending = true;
    try {
      while (ref.mounted) {
        final next = state
            .where((upload) => upload.stage == UploadStage.queued)
            .firstOrNull;
        if (next == null) break;
        await _send(next);
      }
    } finally {
      _sending = false;
    }
  }

  Future<void> _send(Upload upload) async {
    _move(upload.id, UploadStage.sending);
    try {
      final repository = ref.read(profileRepositoryProvider);
      final photos = await repository.photos();
      final position =
          photos
              .where((photo) => photo.id == upload.replacing)
              .firstOrNull
              ?.position ??
          _freePlace(photos);
      if (position == null) {
        discard(upload.id);
        return;
      }
      final result = await repository.uploadPhoto(
        photoId: upload.id,
        position: position,
        jpeg: upload.jpeg,
      );
      if (!ref.mounted) return;
      if (result.moderation == ModerationStatus.rejected) {
        _move(
          upload.id,
          UploadStage.refused,
          refusal: result.reason ?? UploadRejection.other,
        );
        return;
      }
      if (ref.read(builderProvider.exists)) {
        await ref.read(builderProvider.notifier).reload();
      }
      if (ref.mounted) discard(upload.id);
    } on AppError catch (error) {
      if (ref.mounted) _move(upload.id, UploadStage.failed, error: error);
    }
  }

  static int? _freePlace(List<OwnPhoto> photos) {
    final taken = {for (final photo in photos) photo.position};
    for (var place = 0; place < photoLimit; place++) {
      if (!taken.contains(place)) return place;
    }
    return null;
  }
}
