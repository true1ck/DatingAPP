import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/painting.dart';
import 'package:mila/ui/components/icons.dart';

/// Test-only pictures: the backlit portraits and places of the prototype,
/// drawn so that goldens can be compared with it.
@immutable
class TestPicture extends ImageProvider<TestPicture> {
  const new person({
    required this.sky,
    required this.hair,
    this.cloth = const Color(0xFF1D2633),
    this.beard = false,
    this.shift = 0,
  }) : place = null;

  const new place(String this.place)
    : sky = place,
      hair = null,
      cloth = const Color(0xFF000000),
      beard = false,
      shift = 0;

  final String sky;
  final String? hair;
  final Color cloth;
  final bool beard;
  final double shift;
  final String? place;

  static const aarav = TestPicture.person(
    sky: 'dusk',
    hair: 'short',
    beard: true,
  );
  static const aaravGarden = TestPicture.person(
    sky: 'garden',
    hair: 'short',
    cloth: Color(0xFFE8E4DA),
    beard: true,
    shift: -30,
  );
  static const aaravCafe = TestPicture.person(
    sky: 'cafe',
    hair: 'short',
    cloth: Color(0xFF141414),
    beard: true,
    shift: 40,
  );
  static const kabir = TestPicture.person(
    sky: 'city',
    hair: 'wavy',
    cloth: Color(0xFFD8D2C6),
  );
  static const priya = TestPicture.person(
    sky: 'cafe',
    hair: 'long',
    cloth: Color(0xFF7A1F1F),
  );
  static const meera = TestPicture.person(
    sky: 'garden',
    hair: 'bun',
    cloth: Color(0xFFC98A2A),
  );
  static const riya = TestPicture.person(
    sky: 'lake',
    hair: 'curly',
    cloth: Color(0xFF1F3D35),
  );

  static const Map<String, List<int>> _skies = {
    'dusk': [0xFFF6C27A, 0xFFE58A6A, 0xFF7D4E6E],
    'lake': [0xFFFAD7A0, 0xFFEC9A72, 0xFF3F5E73],
    'cafe': [0xFFF3E3C8, 0xFFD9B48A, 0xFF5A3D2A],
    'city': [0xFF9FB4D8, 0xFF5D6FA8, 0xFF1F2340],
    'garden': [0xFFD9E6C4, 0xFF8DAE7C, 0xFF2F4A33],
    'night': [0xFF3A3550, 0xFF1E1B2E, 0xFF0B0A12],
    'run': [0xFFF8E2B4, 0xFFE9B66A, 0xFF7A5A2C],
    'table': [0xFFF1D3B0, 0xFFC98C5C, 0xFF3B2418],
  };

  static const Map<String, String> _hair = {
    'short':
        'M128 205 C124 140 166 112 204 112 C246 112 282 140 274 208 '
        'C264 180 244 160 202 160 C164 160 140 178 128 205Z',
    'wavy':
        'M120 214 C108 138 158 98 206 100 C262 102 296 146 282 218 '
        'C272 186 256 166 232 158 C208 170 168 168 146 156 '
        'C132 174 124 192 120 214Z',
    'long':
        'M112 222 C100 132 150 98 202 98 C256 98 304 134 292 226 '
        'C300 300 314 372 330 430 L74 430 C92 372 104 300 112 222Z',
    'bun':
        'M126 212 C120 146 160 118 204 118 C250 118 286 146 278 214 '
        'C268 182 246 160 204 158 C162 160 136 182 126 212Z '
        'M204 76 a34 34 0 1 0 .1 0Z',
    'curly':
        'M104 230 C86 160 120 96 204 92 C290 96 322 160 302 236 '
        'C318 290 300 330 286 344 L120 344 C104 330 88 290 104 230Z',
  };

  @override
  Future<TestPicture> obtainKey(ImageConfiguration configuration) =>
      SynchronousFuture(this);

  @override
  ImageStreamCompleter loadImage(
    TestPicture key,
    ImageDecoderCallback decode,
  ) => OneFrameImageStreamCompleter(
    SynchronousFuture(ImageInfo(image: key._draw())),
  );

  ui.Image _draw() {
    final recorder = ui.PictureRecorder();
    final canvas = Canvas(recorder);
    const bounds = Rect.fromLTWH(0, 0, 400, 500);
    final colors = [for (final c in _skies[sky]!) Color(c)];
    canvas
      ..clipRect(bounds)
      ..drawRect(
        bounds,
        Paint()
          ..shader = ui.Gradient.linear(
            bounds.topCenter,
            bounds.bottomCenter,
            colors,
            [0, 0.55, 1],
          ),
      )
      ..saveLayer(
        bounds,
        Paint()..imageFilter = ui.ImageFilter.blur(sigmaX: 10, sigmaY: 10),
      );
    _scenery(canvas, colors.last);
    const bokeh = [
      [60.0, 90.0, 26.0],
      [330.0, 70.0, 34.0],
      [300.0, 180.0, 18.0],
      [90.0, 210.0, 14.0],
      [360.0, 280.0, 22.0],
      [40.0, 320.0, 18.0],
    ];
    for (final (i, b) in bokeh.indexed) {
      canvas.drawCircle(
        Offset(b[0], b[1]),
        b[2],
        Paint()
          ..color = const Color(0xFFFFF4DD).withValues(alpha: .18 + i % 3 * .1),
      );
    }
    canvas
      ..drawOval(
        Rect.fromCenter(
          center: const Offset(200, 170),
          width: 300,
          height: 240,
        ),
        Paint()..color = const Color(0x59FFF1D8),
      )
      ..restore();
    if (hair != null) _person(canvas);
    canvas.drawRect(
      bounds,
      Paint()
        ..shader = ui.Gradient.radial(
          const Offset(200, 210),
          340,
          [const Color(0x00000000), const Color(0x73000000)],
          [0.55, 1],
        ),
    );
    return recorder.endRecording().toImageSync(400, 500);
  }

  void _scenery(Canvas canvas, Color deep) {
    final paint = Paint()..color = deep.withValues(alpha: 0.6);
    final bright = Paint()..color = const Color(0xB3FFF6E6);
    switch (place ?? sky) {
      case 'cafe':
        canvas
          ..drawRect(const Rect.fromLTWH(30, 40, 150, 250), bright)
          ..drawRect(const Rect.fromLTWH(220, 40, 150, 250), bright)
          ..drawRect(const Rect.fromLTWH(0, 300, 400, 200), paint);
      case 'city':
        for (final r in const [
          Rect.fromLTWH(0, 210, 60, 290),
          Rect.fromLTWH(58, 160, 54, 340),
          Rect.fromLTWH(300, 190, 50, 310),
          Rect.fromLTWH(346, 240, 60, 260),
        ]) {
          canvas.drawRect(r, paint);
        }
      case 'garden':
        canvas
          ..drawCircle(const Offset(40, 120), 110, paint)
          ..drawCircle(const Offset(380, 100), 120, paint)
          ..drawCircle(const Offset(350, 330), 90, paint);
      case 'lake' || 'run' || 'table':
        canvas.drawRect(const Rect.fromLTWH(0, 320, 400, 180), paint);
    }
  }

  void _person(Canvas canvas) {
    const dark = Color(0xFF140F0D);
    const black = Color(0xFF0B0807);
    final shoulders = parseSvgPath(
      'M40 520 C52 404 118 360 200 356 C282 360 348 404 360 520Z',
    );
    final head = Path()
      ..addOval(
        Rect.fromCenter(
          center: const Offset(200, 226),
          width: 152,
          height: 188,
        ),
      );
    final locks = parseSvgPath(_hair[hair]!);
    final behind = hair == 'long' || hair == 'curly';
    final rim = Paint()
      ..color = const Color(0x8CFFE6C2)
      ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 2.2);
    canvas
      ..save()
      ..translate(shift, 0)
      ..drawPath(shoulders.shift(const Offset(-4, -4)), rim)
      ..drawPath(head.shift(const Offset(-5, -4)), rim);
    if (behind) canvas.drawPath(locks, Paint()..color = dark);
    canvas
      ..drawPath(shoulders, Paint()..color = cloth)
      ..drawPath(shoulders, Paint()..color = dark.withValues(alpha: 0.55))
      ..drawPath(
        parseSvgPath('M172 300 H228 V372 C214 384 186 384 172 372Z'),
        Paint()..color = dark,
      )
      ..drawPath(head, Paint()..color = dark);
    if (beard) {
      canvas.drawPath(
        parseSvgPath(
          'M128 236 C134 300 162 326 200 328 C238 326 266 300 272 236 '
          'C262 290 236 304 200 304 C164 304 138 290 128 236Z',
        ),
        Paint()..color = black,
      );
    }
    if (!behind) canvas.drawPath(locks, Paint()..color = black);
    canvas.restore();
  }

  @override
  bool operator ==(Object other) =>
      other is TestPicture &&
      other.sky == sky &&
      other.hair == hair &&
      other.cloth == cloth &&
      other.shift == shift &&
      other.place == place;

  @override
  int get hashCode => Object.hash(sky, hair, cloth, shift, place);
}
