/// What happens to a picture on the phone before it is sent.
library;

import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:image/image.dart' as img;
import 'package:mila/core/logger.dart';
import 'package:mila/core/platform/platform.dart';

/// The picture is first brought to this shorter side, which is enough for any
/// crop worth keeping and quick to work with.
const workingShortSide = 1440;

/// Photos are sent 1080 wide and 1350 tall.
const sentWidth = 1080;
const sentHeight = 1350;

/// A crop narrower than this looks soft on a modern screen.
const minimumWidth = 720;

/// Width and height from the file's header, or null if it is not a picture.
({int width, int height})? pictureSize(Uint8List bytes) {
  try {
    final info = img.findDecoderForData(bytes)?.startDecode(bytes);
    return info == null ? null : (width: info.width, height: info.height);
  } on Object {
    // A truncated file can fail with an error, not only an exception.
    return null;
  }
}

/// The widest 4:5 crop a picture of this size can give.
int cropWidthOf(int width, int height) => math.min(width, height * 4 ~/ 5);

Uint8List turnClockwise(Uint8List jpeg) =>
    img.encodeJpg(img.copyRotate(img.decodeJpg(jpeg)!, angle: 90), quality: 92);

/// The part of a picture to keep, in the picture's own pixels.
typedef CropPart = ({
  Uint8List bytes,
  double left,
  double top,
  double width,
  double height,
});

/// The picture to send: 1080 by 1350 JPEG with nothing else in the file. Null
/// when the bytes can't be read.
Uint8List? finishCrop(CropPart crop) {
  final image = img.decodeImage(crop.bytes);
  if (image == null) return null;
  final width = crop.width.round().clamp(1, image.width);
  final height = crop.height.round().clamp(1, image.height);
  final part = img.copyCrop(
    image,
    x: crop.left.round().clamp(0, image.width - width),
    y: crop.top.round().clamp(0, image.height - height),
    width: width,
    height: height,
  );
  return img.encodeJpg(
    img.copyResize(
      part,
      width: sentWidth,
      height: sentHeight,
      interpolation: width > sentWidth
          ? img.Interpolation.average
          : img.Interpolation.cubic,
    ),
    quality: 85,
  );
}

enum PickProblem { unreadable, tooSmall, unavailable }

/// The picture waiting to be cropped.
@immutable
final class PickedPhoto {
  const new(this.bytes, {this.replacing});

  final Uint8List bytes;

  /// The photo it will take the place of.
  final String? replacing;
}

final pickedPhotoProvider = NotifierProvider<PickedPhotoNotifier, PickedPhoto?>(
  PickedPhotoNotifier.new,
);

class PickedPhotoNotifier extends Notifier<PickedPhoto?> {
  @override
  PickedPhoto? build() => null;

  // ignore: use_setters_to_change_properties, reads as an event at the caller.
  void keep(PickedPhoto photo) => state = photo;

  void clear() => state = null;
}

/// Takes or chooses a picture and gets it ready to crop. True when there is
/// one to crop, false when the member changed their mind, or why it can't be
/// used.
Future<({bool ready, PickProblem? problem})> pickPhoto(
  WidgetRef ref,
  PhotoSource source, {
  String? replacing,
}) async {
  final picker = ref.read(photoPickerProvider);
  final encoder = ref.read(photoEncoderProvider);
  final keeper = ref.read(pickedPhotoProvider.notifier);
  final Uint8List? chosen;
  try {
    chosen = await picker.pick(source);
  } on Exception catch (error) {
    logError('photo picker', error);
    return (ready: false, problem: PickProblem.unavailable);
  }
  if (chosen == null) return (ready: false, problem: null);
  final Uint8List jpeg;
  try {
    jpeg = await encoder.toJpeg(
      chosen,
      shortSide: workingShortSide,
      quality: 92,
    );
  } on UnsupportedImage {
    return (ready: false, problem: PickProblem.unreadable);
  }
  final size = pictureSize(jpeg);
  if (size == null) return (ready: false, problem: PickProblem.unreadable);
  if (cropWidthOf(size.width, size.height) < minimumWidth) {
    return (ready: false, problem: PickProblem.tooSmall);
  }
  keeper.keep(PickedPhoto(jpeg, replacing: replacing));
  return (ready: true, problem: null);
}
