import 'dart:math' as math;

import 'package:flutter/widgets.dart';

import '../core/profiles.dart';
import 'theme.dart';
import 'vector.dart';

/// Иконки Mini App: линия 1,8 на поле 24×24.
enum Glyph {
  user('M12 4a4 4 0 1 0 0 8 4 4 0 0 0 0-8M4 21c1.5-4 4.5-6 8-6s6.5 2 8 6'),
  bolt('M13 2 4 14h7l-1 8 9-12h-7z', filled: true),
  refresh('M20 11a8 8 0 0 0-14.9-3M4 13a8 8 0 0 0 14.9 3M5 4v4h4M19 20v-4h-4'),
  bookmark('M6 4h12v17l-6-4-6 4z'),
  bookmarkFilled('M6 4h12v17l-6-4-6 4z', filled: true),
  device('M9 2h6a2 2 0 0 1 2 2v16a2 2 0 0 1-2 2H9a2 2 0 0 1-2-2V4a2 2 0 0 1 2-2zM11 18h2'),
  calendar('M5 5h14a2 2 0 0 1 2 2v12a2 2 0 0 1-2 2H5a2 2 0 0 1-2-2V7a2 2 0 0 1 2-2zM3 10h18M8 3v4M16 3v4'),
  check('M5 12.5l4.5 4.5L19 7.5'),
  chevron('M9 6l6 6-6 6'),
  back('M15 6l-6 6 6 6'),
  headset('M4 14v-2a8 8 0 0 1 16 0v2M4 14h3v5H4zM17 14h3v5h-3z'),
  document('M7 3h7l5 5v13H7zM14 3v5h5'),
  lock('M7 11h10a2 2 0 0 1 2 2v6a2 2 0 0 1-2 2H7a2 2 0 0 1-2-2v-6a2 2 0 0 1 2-2zM8 11V7a4 4 0 0 1 8 0v4'),
  crown('M3 8l4.5 4L12 5l4.5 7L21 8l-2 11H5z'),
  signal('M4 19v-4M9 19v-8M14 19V8M19 19V4'),
  down('M12 5v14M6 13l6 6 6-6'),
  up('M12 19V5M6 11l6-6 6 6'),
  leave('M14 4H6a1 1 0 0 0-1 1v14a1 1 0 0 0 1 1h8M10 12h11M17 8l4 4-4 4'),
  paste('M9 4h6v3H9zM9 5H6a1 1 0 0 0-1 1v14a1 1 0 0 0 1 1h12a1 1 0 0 0 1-1V6a1 1 0 0 0-1-1h-3'),
  search('M20 20l-5-5M10 4a6 6 0 1 1 0 12 6 6 0 0 1 0-12'),
  sort('M4 6h16M4 12h11M4 18h6'),
  close('M6 6l12 12M18 6 6 18'),
  pin('M8 3h8l-1 6 4 5H5l4-5zM12 14v7'),
  message('M4 5h16v11H9l-5 4zM8 9h8M8 12h5'),
  external('M8 16 16.5 7.5M9 7h8v8'),
  more('M6 9.5l6 6 6-6');

  const Glyph(this.data, {this.filled = false});

  final String data;
  final bool filled;
}

/// Иконка: линия одного веса, цвет задан ночным тоном. Вместе с крупным текстом растёт и она.
class GlyphIcon extends StatelessWidget {
  const GlyphIcon(this.glyph, {super.key, this.size = 20, this.color = Ice.text});

  final Glyph glyph;
  final double size;
  final Color color;

  @override
  Widget build(BuildContext context) =>
      CustomPaint(size: Size.square(size * glyphScale(context)), painter: _GlyphPainter(glyph, color.onSurface(context)));
}

class _GlyphPainter extends CustomPainter {
  const _GlyphPainter(this.glyph, this.color);

  final Glyph glyph;
  final Color color;

  static final Map<Glyph, Path> _paths = {};

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()..color = color;
    if (!glyph.filled) {
      paint
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.8
        ..strokeCap = StrokeCap.round
        ..strokeJoin = StrokeJoin.round;
    }
    canvas
      ..save()
      ..scale(size.width / 24)
      ..drawPath(_paths[glyph] ??= svgPath(glyph.data), paint)
      ..restore();
  }

  @override
  bool shouldRepaint(_GlyphPainter old) => old.glyph != glyph || old.color != color;
}

/// Круглый флаг группы. Системные флаги на Windows показываются буквами, поэтому они нарисованы, как на сайте.
class FlagIcon extends StatelessWidget {
  const FlagIcon(this.group, {super.key, this.size = 36});

  final LocationGroup group;
  final double size;

  @override
  Widget build(BuildContext context) => CustomPaint(
    // Белые поля флага на светлой карточке держит тонкий контур.
    foregroundPainter: _RimPainter(Ice.line.onSurface(context)),
    child: ClipOval(
      child: CustomPaint(size: Size.square(size), painter: _FlagPainter(group)),
    ),
  );
}

class _RimPainter extends CustomPainter {
  const _RimPainter(this.color);

  final Color color;

  @override
  void paint(Canvas canvas, Size size) => canvas.drawCircle(
    size.center(Offset.zero),
    size.shortestSide / 2 - 0.5,
    Paint()
      ..style = PaintingStyle.stroke
      ..color = color,
  );

  @override
  bool shouldRepaint(_RimPainter old) => old.color != color;
}

class _FlagPainter extends CustomPainter {
  const _FlagPainter(this.group);

  final LocationGroup group;

  @override
  void paint(Canvas canvas, Size size) {
    void area(int color, double left, double top, double width, double height) =>
        canvas.drawRect(Rect.fromLTWH(left, top, width, height), Paint()..color = Color(color));
    canvas
      ..save()
      ..scale(size.width / 32);
    switch (group) {
      case LocationGroup.auto:
        area(0xFF1C44B8, 0, 0, 32, 32);
        final star = Paint()..color = const Color(0xFFFFD65C);
        for (var i = 0; i < 12; i++) {
          final angle = i * math.pi / 6;
          canvas.drawCircle(Offset(16 + 9 * math.sin(angle), 16 - 9 * math.cos(angle)), 1.3, star);
        }
      case LocationGroup.russia:
        area(0xFFF7FBFF, 0, 0, 32, 11);
        area(0xFF1F55C8, 0, 11, 32, 10);
        area(0xFFDC2F3E, 0, 21, 32, 11);
      case LocationGroup.sweden:
        area(0xFF1666B0, 0, 0, 32, 32);
        area(0xFFFFD23F, 9, 0, 6, 32);
        area(0xFFFFD23F, 0, 13, 32, 6);
      case LocationGroup.finland:
        area(0xFFF7FBFF, 0, 0, 32, 32);
        area(0xFF1C4AA0, 9, 0, 6, 32);
        area(0xFF1C4AA0, 0, 13, 32, 6);
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(_FlagPainter old) => old.group != group;
}

/// Название с молнией. Системный знак цветной и на каждой платформе свой, поэтому он нарисован в ледяном тоне.
/// Для чтения вслух и поиска остаётся исходная строка.
class BoltText extends StatelessWidget {
  const BoltText(this.text, {super.key, this.style, this.multiline = false});

  final String text;
  final TextStyle? style;
  final bool multiline;

  static final RegExp _bolt = RegExp('⚡\uFE0F?');

  @override
  Widget build(BuildContext context) {
    final merged = DefaultTextStyle.of(context).style.merge(style);
    final spans = <InlineSpan>[];
    text.splitMapJoin(
      _bolt,
      onMatch: (_) {
        spans.add(
          WidgetSpan(
            alignment: PlaceholderAlignment.middle,
            child: GlyphIcon(Glyph.bolt, size: (merged.fontSize ?? 16) * 0.8, color: Ice.accent),
          ),
        );
        return '';
      },
      onNonMatch: (part) {
        if (part.isNotEmpty) spans.add(TextSpan(text: part));
        return '';
      },
    );
    return Semantics(
      label: text,
      excludeSemantics: true,
      child: Text.rich(
        TextSpan(children: spans),
        style: merged,
        maxLines: multiline ? null : 1,
        overflow: multiline ? TextOverflow.clip : TextOverflow.ellipsis,
      ),
    );
  }
}
