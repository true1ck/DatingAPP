import 'package:flutter/widgets.dart';

/// One icon: SVG path data on a 24 x 24 grid, drawn as a thin stroke.
@immutable
class MilaIconData {
  const new(this.path, {this.strokeWidth = 1.6, this.mirrorInRtl = false});

  final String path;
  final double strokeWidth;
  final bool mirrorInRtl;
}

/// Every icon the app uses. The first group is taken from the prototype.
abstract final class MilaIcons {
  static const back = MilaIconData('M15 5l-7 7 7 7', mirrorInRtl: true);
  static const chevronRight = MilaIconData('M9 6l6 6-6 6', mirrorInRtl: true);
  static const close = MilaIconData('M6 6l12 12M18 6L6 18');
  static const check = MilaIconData('M5 12.5l4.5 4.5L19 7', strokeWidth: 2);
  static const arrowRight = MilaIconData(
    'M5 12h14M13 6l6 6-6 6',
    mirrorInRtl: true,
  );
  static const more = MilaIconData(
    'M5 12h.01M12 12h.01M19 12h.01',
    strokeWidth: 3,
  );
  static const shield = MilaIconData(
    'M12 3l7 3v6c0 4.5-3 7.5-7 9-4-1.5-7-4.5-7-9V6z',
  );
  static const intros = MilaIconData('M4 6.5h16M4 12h16M4 17.5h10');
  static const dates = MilaIconData(
    'M4.5 6h15v14h-15zM4.5 10.5h15M8.5 3.5v4M15.5 3.5v4',
  );
  static const events = MilaIconData(
    'M12 3.5v3M12 17.5v3M3.5 12h3M17.5 12h3 '
    'M12 8a4 4 0 1 0 0 8 4 4 0 0 0 0-8z',
  );
  static const you = MilaIconData(
    'M12 12a4 4 0 1 0 0-8 4 4 0 0 0 0 8z '
    'M4.5 20.5c1-4 4-6 7.5-6s6.5 2 7.5 6',
  );
  static const plus = MilaIconData('M12 5v14M5 12h14');
  static const minus = MilaIconData('M5 12h14');
  static const lock = MilaIconData(
    'M6.5 10.5h11v10h-11zM8.5 10.5V7.5a3.5 3.5 0 0 1 7 0v3',
  );
  static const pen = MilaIconData('M4 20l4-1 10.5-10.5-3-3L5 16z');

  static const chevronDown = MilaIconData('M6 9l6 6 6-6');
  static const arrowUp = MilaIconData('M12 19V5M6 11l6-6 6 6');
  static const arrowDown = MilaIconData('M12 5v14M6 13l6 6 6-6');
  static const camera = MilaIconData(
    'M4 8h3.5l1.5-2.5h6L16.5 8H20v11H4z '
    'M12 10a3.5 3.5 0 1 0 0 7 3.5 3.5 0 0 0 0-7z',
  );
  static const image = MilaIconData(
    'M4.5 4.5h15v15h-15zM4.5 16l4.5-4.5 4 4 2.5-2.5 4 4M15 8.5h.01',
  );
  static const search = MilaIconData(
    'M10.5 4a6.5 6.5 0 1 0 0 13 6.5 6.5 0 0 0 0-13zM15.5 15.5L20 20',
  );
  static const share = MilaIconData(
    'M12 15V3.5M8 7.5l4-4 4 4M7.5 11h-2v9.5h13V11h-2',
  );
  static const copy = MilaIconData('M8.5 8.5h11v11h-11zM5.5 15.5h-1v-11h11v1');
  static const trash = MilaIconData(
    'M4.5 7h15M9.5 7V4.5h5V7M6.5 7l1 13h9l1-13M10 10.5v6M14 10.5v6',
  );
  static const phone = MilaIconData(
    'M7 3.5h3l1.5 4.5-2 1.5a11 11 0 0 0 5 5l1.5-2 4.5 1.5v3 '
    'a2 2 0 0 1-2 2C11 19 5 13 5 5.5a2 2 0 0 1 2-2z',
  );
  static const mapPin = MilaIconData(
    'M12 21c-4.5-4.5-7-7.8-7-11a7 7 0 0 1 14 0c0 3.2-2.5 6.5-7 11z '
    'M12 7.5a2.5 2.5 0 1 0 0 5 2.5 2.5 0 0 0 0-5z',
  );
  static const info = MilaIconData(
    'M12 3.5a8.5 8.5 0 1 0 0 17 8.5 8.5 0 0 0 0-17zM12 11v5.5M12 7.5h.01',
  );
  static const alert = MilaIconData('M12 4l9 16H3zM12 10v4.5M12 17.5h.01');
  static const offline = MilaIconData(
    'M4 4l16 16M8.5 16a5 5 0 0 1 7 0M5.5 12.5a9 9 0 0 1 4-2.1 '
    'M18.5 12.5a9 9 0 0 0-3-2M2.5 9a13 13 0 0 1 3.7-2.3 '
    'M21.5 9a13 13 0 0 0-10.5-3.3M12 19.5h.01',
  );
  static const refresh = MilaIconData(
    'M19.5 11A7.5 7.5 0 0 0 6 7.5L4.5 9.5M4.5 4.5v5h5 '
    'M4.5 13A7.5 7.5 0 0 0 18 16.5l1.5-2M19.5 19.5v-5h-5',
  );
  static const rotate = MilaIconData(
    'M4.5 12a7.5 7.5 0 1 0 2.2-5.3L4.5 9M4.5 4.5V9H9',
  );
  static const bell = MilaIconData(
    'M6 16.5V11a6 6 0 0 1 12 0v5.5l1.5 2h-15zM10 21h4',
  );
  static const flag = MilaIconData('M6 21V4h11l-2 4 2 4H6');
  static const ticket = MilaIconData(
    'M3.5 7h17v3a2 2 0 0 0 0 4v3h-17v-3a2 2 0 0 0 0-4zM14.5 7v10',
  );

  /// All icons, for the gallery and tests.
  static const Map<String, MilaIconData> all = {
    'back': back,
    'chevronRight': chevronRight,
    'chevronDown': chevronDown,
    'close': close,
    'check': check,
    'arrowRight': arrowRight,
    'arrowUp': arrowUp,
    'arrowDown': arrowDown,
    'more': more,
    'shield': shield,
    'intros': intros,
    'dates': dates,
    'events': events,
    'you': you,
    'plus': plus,
    'lock': lock,
    'pen': pen,
    'camera': camera,
    'image': image,
    'search': search,
    'share': share,
    'copy': copy,
    'trash': trash,
    'phone': phone,
    'mapPin': mapPin,
    'info': info,
    'alert': alert,
    'offline': offline,
    'refresh': refresh,
    'rotate': rotate,
    'bell': bell,
    'flag': flag,
    'ticket': ticket,
  };
}

/// Draws a [MilaIconData] in the surrounding icon colour.
class MilaIcon extends StatelessWidget {
  const new(
    this.icon, {
    this.size = 22,
    this.color,
    this.semanticLabel,
    super.key,
  });

  final MilaIconData icon;
  final double size;
  final Color? color;

  /// Read aloud when the icon carries meaning on its own.
  final String? semanticLabel;

  @override
  Widget build(BuildContext context) {
    final resolved =
        color ??
        IconTheme.of(context).color ??
        DefaultTextStyle.of(context).style.color!;
    final paint = SizedBox.square(
      dimension: size,
      child: CustomPaint(
        painter: _IconPainter(
          icon,
          resolved,
          mirror:
              icon.mirrorInRtl &&
              Directionality.of(context) == TextDirection.rtl,
        ),
      ),
    );
    final label = semanticLabel;
    if (label == null) return ExcludeSemantics(child: paint);
    return Semantics(label: label, image: true, child: paint);
  }
}

class _IconPainter extends CustomPainter {
  const new(this.icon, this.color, {required this.mirror});

  final MilaIconData icon;
  final Color color;
  final bool mirror;

  static final Map<String, Path> _cache = {};

  @override
  void paint(Canvas canvas, Size size) {
    final path = _cache[icon.path] ??= parseSvgPath(icon.path);
    final scale = size.shortestSide / 24;
    canvas.save();
    if (mirror) {
      canvas
        ..translate(size.width, 0)
        ..scale(-1, 1);
    }
    canvas
      ..scale(scale)
      ..drawPath(
        path,
        Paint()
          ..color = color
          ..style = PaintingStyle.stroke
          ..strokeWidth = icon.strokeWidth
          ..strokeCap = StrokeCap.round
          ..strokeJoin = StrokeJoin.round,
      )
      ..restore();
  }

  @override
  bool shouldRepaint(_IconPainter old) =>
      old.icon != icon || old.color != color || old.mirror != mirror;
}

final RegExp _token = RegExp(r'[A-Za-z]|-?(?:\d*\.\d+|\d+)');

/// Parses the subset of SVG path data the icons use: M L H V C S A Z, upper
/// and lower case. Arc flags must be separated by spaces.
Path parseSvgPath(String data) {
  final tokens = [for (final m in _token.allMatches(data)) m[0]!];
  final path = Path();
  var at = 0;
  var x = 0.0;
  var y = 0.0;
  var startX = 0.0;
  var startY = 0.0;
  // Second control point of the previous cubic, for S.
  Offset? control;
  var command = '';

  double next() => double.parse(tokens[at++]);
  bool isCommand(String token) => token.codeUnitAt(0) >= 0x41;

  while (at < tokens.length) {
    if (isCommand(tokens[at])) command = tokens[at++];
    final relative = command == command.toLowerCase();
    final dx = relative ? x : 0.0;
    final dy = relative ? y : 0.0;
    switch (command.toUpperCase()) {
      case 'M':
        x = next() + dx;
        y = next() + dy;
        path.moveTo(x, y);
        startX = x;
        startY = y;
        control = null;
        // Further pairs after a move are lines.
        command = relative ? 'l' : 'L';
      case 'L':
        x = next() + dx;
        y = next() + dy;
        path.lineTo(x, y);
        control = null;
      case 'H':
        x = next() + dx;
        path.lineTo(x, y);
        control = null;
      case 'V':
        y = next() + dy;
        path.lineTo(x, y);
        control = null;
      case 'C':
        final x1 = next() + dx;
        final y1 = next() + dy;
        final x2 = next() + dx;
        final y2 = next() + dy;
        x = next() + dx;
        y = next() + dy;
        path.cubicTo(x1, y1, x2, y2, x, y);
        control = Offset(x2, y2);
      case 'S':
        final x1 = control == null ? x : 2 * x - control.dx;
        final y1 = control == null ? y : 2 * y - control.dy;
        final x2 = next() + dx;
        final y2 = next() + dy;
        x = next() + dx;
        y = next() + dy;
        path.cubicTo(x1, y1, x2, y2, x, y);
        control = Offset(x2, y2);
      case 'A':
        final rx = next();
        final ry = next();
        final rotation = next();
        final large = next() != 0;
        final clockwise = next() != 0;
        x = next() + dx;
        y = next() + dy;
        path.arcToPoint(
          Offset(x, y),
          radius: Radius.elliptical(rx, ry),
          rotation: rotation,
          largeArc: large,
          clockwise: clockwise,
        );
        control = null;
      case 'Z':
        path.close();
        x = startX;
        y = startY;
        control = null;
      default:
        throw FormatException('Unsupported path command $command', data);
    }
  }
  return path;
}
