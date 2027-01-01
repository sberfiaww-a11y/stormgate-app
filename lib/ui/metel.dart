import 'dart:ui' as ui;

import 'package:flutter/widgets.dart';

import '../config.dart';
import 'theme.dart';
import 'vector.dart';

/// Знак «Метель» на чистом чёрном бейдже. Координаты взяты из `index.html` сайта.
class MetelBadge extends StatelessWidget {
  const MetelBadge({super.key, required this.size, this.winter = seasonWinter});

  final double size;

  /// Новогодняя шапка. По умолчанию ею управляет флаг `SEASON_WINTER`.
  final bool winter;

  @override
  Widget build(BuildContext context) {
    final radius = BorderRadius.circular(size * 0.33);
    return DecoratedBox(
      decoration: BoxDecoration(borderRadius: radius, color: const Color(0xFF000000)),
      // Ночью чёрный бейдж почти сливается со стеной, поэтому его край обведён волосной линией.
      child: DecoratedBox(
        position: DecorationPosition.foreground,
        decoration: BoxDecoration(borderRadius: radius, border: Border.all(color: Ice.line)),
        child: ClipRRect(
          borderRadius: radius,
          child: CustomPaint(size: Size.square(size), painter: _MetelPainter(winter)),
        ),
      ),
    );
  }
}

/// Знак и название поверх стены. [line] добавляет вторую строку.
class Brand extends StatelessWidget {
  const Brand({super.key, this.line = '', this.lineColor = Ice.muted, this.small = false});

  final String line;
  final Color lineColor;
  final bool small;

  @override
  Widget build(BuildContext context) => Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      MetelBadge(size: small ? 34 : 40),
      const SizedBox(width: 11),
      Flexible(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('StormGate', maxLines: 1, overflow: TextOverflow.ellipsis, style: Font.title.copyWith(fontSize: small ? 16 : 19)),
            if (line.isNotEmpty)
              Text(
                line,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: Font.small.copyWith(color: lineColor.onSurface(context)),
              ),
          ],
        ),
      ),
    ],
  );
}

class _MetelPainter extends CustomPainter {
  const _MetelPainter(this.winter);

  final bool winter;

  static final Path _head = svgPath('M85 101 L183 156 Q256 122 329 156 L427 101 L414 234 L447 287 L413 288 L441 328 L395 324 '
      'L408 350 L304 396 L256 432 L208 396 L104 350 L117 324 L71 328 L99 288 L65 287 L98 234 Z');
  static final Path _bolt = svgPath('M234 134 L312 144 L264 183 L298 184 L233 250 L251 207 L200 207 Z');
  static final Path _ears = svgPath('M109 136 L164 172 L120 209 Z M403 136 L348 172 L392 209 Z');
  static final Path _eyes = svgPath('M125 247 Q185 253 232 283 Q213 305 189 304 Q152 301 125 247 Z '
      'M387 247 Q327 253 280 283 Q299 305 323 304 Q360 301 387 247 Z');
  static final Path _pupils = svgPath('M171 260 L186 268 L183 290 Z M341 260 L326 268 L329 290 Z');
  static final Path _nose = svgPath('M227 333 Q256 329 285 333 L256 358 Z');
  static final Path _cheeks = svgPath('M117 324 L188 344 L151 348 Z M395 324 L324 344 L361 348 Z');
  static final Path _hatShade = svgPath('M160 164Q256 122 352 164Q338 178 326 177Q256 149 186 177Q174 178 160 164Z');
  static final Path _hat =
      svgPath('M178 152C178 104 204 62 254 54C306 46 350 66 380 108C362 102 346 104 335 114C338 127 338 140 336 153Q256 114 178 152Z');
  static final Path _hatFold = svgPath('M335 114C322 96 302 86 280 84C304 80 334 84 380 108C362 102 346 104 335 114Z');
  static final Path _hatShine = svgPath('M196 137C200 104 220 78 252 70C230 86 216 108 214 132Z');
  static final Path _fur = svgPath('M170 170Q152 166 155 150Q158 137 172 138Q176 127 190 129Q198 118 212 122Q222 111 236 117'
      'Q246 108 258 115Q270 108 280 117Q294 111 302 122Q316 118 323 129Q337 127 341 138Q355 138 357 151Q359 166 342 170'
      'Q256 130 170 170ZM379 88Q388 84 393 92Q403 93 402 103Q409 110 402 117Q403 128 393 129Q387 137 379 132Q370 137 365 129'
      'Q355 128 356 117Q349 110 356 103Q355 93 365 92Q370 84 379 88Z');

  static Paint _fill(int color) => Paint()..color = Color(color);

  static Paint _fade(Offset from, Offset to, List<int> colors, List<double> stops) =>
      Paint()..shader = ui.Gradient.linear(from, to, [for (final color in colors) Color(color)], stops);

  static final Paint _face = _fade(const Offset(0, 101), const Offset(0, 432),
      const [0xFFFFFFFF, 0xFFF2F9FF, 0xFFC9EDFF, 0xFF87DAFF, 0xFF3CC8FC], const [0, 0.5, 0.72, 0.88, 1]);
  static final Paint _boltPaint =
      _fade(const Offset(0, 140), const Offset(0, 250), const [0xFF0045F6, 0xFF0084FF, 0xFF0CCBFF], const [0, 0.55, 1]);
  static final Paint _earPaint = _fade(const Offset(0, 136), const Offset(0, 209), const [0xFF0533E8, 0xFF003EF4], const [0, 1]);
  static final Paint _cheekPaint = _fade(const Offset(0, 324), const Offset(0, 348), const [0xFF1F8BFF, 0xFF4CB7FF], const [0, 1]);
  static final Paint _hatPaint =
      _fade(const Offset(200, 50), const Offset(330, 160), const [0xFFFF4257, 0xFFE01F3D, 0xFFAD1030], const [0, 0.55, 1]);
  static final Paint _furPaint =
      _fade(const Offset(0, 88), const Offset(0, 172), const [0xFFFFFFFF, 0xFFF3F9FF, 0xFFB9DBF7], const [0, 0.6, 1]);

  @override
  void paint(Canvas canvas, Size size) {
    // Поле знака на сайте: viewBox="32 42 448 448".
    canvas
      ..save()
      ..scale(size.width / 448)
      ..translate(-32, -42);
    if (winter) {
      // В шапке голова чуть меньше и ниже, чтобы поместиться целиком.
      canvas
        ..translate(15.4, 41.3)
        ..scale(0.94);
    }
    canvas
      ..save()
      ..clipPath(_head)
      ..drawRect(const Rect.fromLTWH(60, 95, 392, 342), _face)
      ..drawPath(_bolt, _boltPaint)
      ..restore()
      ..drawPath(_ears, _earPaint)
      ..drawPath(_eyes, _fill(0xFF010C32))
      ..drawPath(_pupils, _fill(0xFF0EE0FF))
      ..drawPath(_nose, _fill(0xFF010B2C))
      ..drawPath(_cheeks, _cheekPaint);
    if (winter) {
      canvas
        ..save()
        ..clipPath(_head)
        ..drawPath(_hatShade, _fill(0x5C0A3F9E))
        ..drawCircle(const Offset(376, 125), 29, _fill(0x4D0A3F9E))
        ..restore()
        ..drawPath(_hat, _hatPaint)
        ..drawPath(_hatFold, _fill(0xFF8E0D26))
        ..drawPath(_hatShine, _fill(0x80FF8D98))
        ..drawPath(_fur, _furPaint);
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(_MetelPainter old) => old.winter != winter;
}
