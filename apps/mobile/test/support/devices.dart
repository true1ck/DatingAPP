/// The screen shapes every screen is checked at.
library;

import 'dart:ui';

import 'package:flutter_test/flutter_test.dart';

final class Device {
  const new(this.name, this.size, [this.features = const []]);

  final String name;
  final Size size;

  /// Folds and hinges.
  final List<DisplayFeature> features;

  @override
  String toString() => name;
}

DisplayFeature _feature(
  Rect bounds,
  DisplayFeatureType type, [
  DisplayFeatureState state = DisplayFeatureState.postureFlat,
]) => DisplayFeature(bounds: bounds, type: type, state: state);

abstract final class Devices {
  static const small = Device('320x568', Size(320, 568));
  static const compact = Device('360x640', Size(360, 640));
  static const narrow = Device('344x882', Size(344, 882));
  static const phone = Device('390x844', Size(390, 844));
  static const large = Device('412x915', Size(412, 915));
  static const largest = Device('440x956', Size(440, 956));
  static const short = Device('360x380', Size(360, 380));
  static const landscape = Device('844x390', Size(844, 390));
  static const tabletPortrait = Device('820x1180', Size(820, 1180));
  static const tabletLandscape = Device('1366x1024', Size(1366, 1024));

  static final Device foldFlat = Device('673x841 fold', const Size(673, 841), [
    _feature(
      const Rect.fromLTRB(336.5, 0, 336.5, 841),
      DisplayFeatureType.fold,
    ),
  ]);

  static final Device foldHalfOpen = Device(
    '673x841 fold half open',
    const Size(673, 841),
    [
      _feature(
        const Rect.fromLTRB(336.5, 0, 336.5, 841),
        DisplayFeatureType.fold,
        DisplayFeatureState.postureHalfOpened,
      ),
    ],
  );

  static final Device hinge = Device('841x701 hinge', const Size(841, 701), [
    _feature(const Rect.fromLTWH(416.5, 0, 8, 701), DisplayFeatureType.hinge),
  ]);

  static final Device flip = Device('360x880 fold', const Size(360, 880), [
    _feature(
      const Rect.fromLTRB(0, 440, 360, 440),
      DisplayFeatureType.fold,
      DisplayFeatureState.postureHalfOpened,
    ),
  ]);

  static final List<Device> all = [
    small,
    compact,
    narrow,
    phone,
    large,
    largest,
    foldFlat,
    foldHalfOpen,
    hinge,
    flip,
    short,
    landscape,
    tabletPortrait,
    tabletLandscape,
  ];
}

/// Shows the test at this shape, and puts the view back afterwards.
void useDevice(WidgetTester tester, Device device) {
  tester.view
    ..devicePixelRatio = 1
    ..physicalSize = device.size
    ..displayFeatures = device.features;
  addTearDown(tester.view.reset);
}
