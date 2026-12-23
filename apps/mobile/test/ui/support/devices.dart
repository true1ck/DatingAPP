import 'dart:ui';

/// The window sizes every layout is checked at, in logical pixels.
class Device {
  const new(
    this.name,
    this.size, {
    this.top = 0,
    this.bottom = 0,
    this.features = const [],
  });

  final String name;
  final Size size;

  /// Safe areas: status bar and home indicator.
  final double top;
  final double bottom;
  final List<DisplayFeature> features;

  @override
  String toString() => name;
}

DisplayFeature _fold(
  Rect bounds, {
  DisplayFeatureState state = DisplayFeatureState.postureFlat,
  DisplayFeatureType type = DisplayFeatureType.fold,
}) => DisplayFeature(bounds: bounds, type: type, state: state);

const Device smallPhone = Device('small-320x568', Size(320, 568), top: 20);
const Device oldAndroid = Device('phone-360x640', Size(360, 640), top: 24);
const Device foldOuter = Device('fold-outer-344x882', Size(344, 882), top: 32);
const Device phone = Device(
  'phone-390x844',
  Size(390, 844),
  top: 47,
  bottom: 34,
);
const Device android = Device('phone-412x915', Size(412, 915), top: 32);
const Device largePhone = Device(
  'phone-440x956',
  Size(440, 956),
  top: 59,
  bottom: 34,
);
const Device flipCover = Device('cover-360x380', Size(360, 380));
const Device landscape = Device(
  'landscape-844x390',
  Size(844, 390),
  bottom: 21,
);
const Device tabletPortrait = Device(
  'tablet-820x1180',
  Size(820, 1180),
  top: 24,
  bottom: 20,
);
const Device tablet = Device('tablet-1366x1024', Size(1366, 1024), top: 24);

final Device bookFlat = Device(
  'book-673x841',
  const Size(673, 841),
  top: 32,
  features: [_fold(const Rect.fromLTRB(336.5, 0, 336.5, 841))],
);
final Device bookHalf = Device(
  'book-half-673x841',
  const Size(673, 841),
  top: 32,
  features: [
    _fold(
      const Rect.fromLTRB(336.5, 0, 336.5, 841),
      state: DisplayFeatureState.postureHalfOpened,
    ),
  ],
);
final Device dualScreen = Device(
  'hinge-841x701',
  const Size(841, 701),
  top: 24,
  features: [
    _fold(
      const Rect.fromLTRB(416.5, 0, 424.5, 701),
      type: DisplayFeatureType.hinge,
    ),
  ],
);
final Device tableTop = Device(
  'tabletop-360x880',
  const Size(360, 880),
  top: 32,
  features: [
    _fold(
      const Rect.fromLTRB(0, 440, 360, 440),
      state: DisplayFeatureState.postureHalfOpened,
    ),
  ],
);

final List<Device> allDevices = [
  smallPhone,
  oldAndroid,
  foldOuter,
  phone,
  android,
  largePhone,
  flipCover,
  landscape,
  bookFlat,
  bookHalf,
  dualScreen,
  tableTop,
  tabletPortrait,
  tablet,
];
