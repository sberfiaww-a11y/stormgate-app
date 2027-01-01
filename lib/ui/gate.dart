import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';

import '../core/core_api.dart';
import '../platform/engine.dart';
import 'theme.dart';
import 'vector.dart';

/// «Просвет»: стена вертикальных ламелей, стрельчатый проём света, лёд с отражением и кот.
///
/// Геометрия та же, что на сайте и в Mini App. Ширина проёма здесь означает только одно: состояние туннеля.

double _clamp(double value) => value < 0 ? 0 : (value > 1 ? 1 : value);
double _mix(double a, double b, double t) => a + (b - a) * t;
double _square(double value) => value * value;

/// Плавная ступень между [from] и [to]; границы можно давать и в обратном порядке.
double _step(double from, double to, double value) {
  final t = _clamp((value - from) / (to - from));
  return t * t * (3 - 2 * t);
}

/// Половина ширины стрельчатой арки на высоте [y].
double _arch(double y, double wide, double high) {
  final radius = (wide * wide + high * high) / (2 * wide), at = math.min(y.abs(), high);
  return math.sqrt(math.max(0, radius * radius - at * at)) - radius + wide;
}

/// Положение створок и света. Его задаёт только настоящее состояние соединения: см. [GatePose.of].
@immutable
class GatePose {
  const GatePose({
    this.open = 0,
    this.slit = 0,
    this.power = 1,
    this.mint = 0,
    this.fault = 0,
    this.split = 0,
    this.sweep = 0,
    this.rift = 0,
  });

  /// 0: створки сомкнуты, 1: раскрыты.
  final double open;

  /// Толщина щели между сомкнутыми створками.
  final double slit;

  /// Сила света.
  final double power;

  /// 0: ледяной свет, 1: мятный свет подтверждённого соединения.
  final double mint;

  /// 0…1: насколько свет стал коралловым.
  final double fault;

  /// 0…1: насколько разошлись верхняя и нижняя половины створок.
  final double split;

  /// 0…1: виден ли свет, который проходит за ламелями.
  final double sweep;

  /// 0…1: виден ли тёмный разрыв, который проходит по свету.
  final double rift;

  static const GatePose closed = GatePose(slit: 1.9);
  static const GatePose starting = GatePose(slit: 2.7, sweep: 1);
  // A slightly wider, cold slit: the native session is up, but no route evidence yet.
  static const GatePose checking = GatePose(open: 0.16, slit: 3.2, sweep: 0.6);
  static const GatePose unverified = GatePose(slit: 2.7, rift: 0.55);
  static const GatePose opened = GatePose(open: 1, mint: 1);
  static const GatePose restoring = GatePose(open: 0.42, rift: 1);
  static const GatePose jammed = GatePose(slit: 1.9, fault: 1, split: 1);

  /// Приветствие после входа: ворота открыты, но свет остаётся ледяным, ведь соединения ещё нет.
  static const GatePose welcome = GatePose(open: 1);

  /// Доступ закончился: щель едва светится.
  static const GatePose dormant = GatePose(slit: 1.2, power: 0.55);

  /// Раскрывает ворота единственный случай: туннель подтверждён и выбранный маршрут отвечает.
  factory GatePose.of(LinkState link, {bool reconnecting = false, bool problem = false, bool verified = false, bool unavailable = false}) =>
      switch (link) {
        LinkState.on =>
          problem
              ? jammed
              : verified
              ? opened
              : unavailable
              ? unverified
              : checking,
        LinkState.connecting => reconnecting ? restoring : starting,
        LinkState.off => problem ? jammed : closed,
        LinkState.stopping => closed,
      };

  static GatePose lerp(GatePose a, GatePose b, double t) => GatePose(
    open: _mix(a.open, b.open, t),
    slit: _mix(a.slit, b.slit, t),
    power: _mix(a.power, b.power, t),
    mint: _mix(a.mint, b.mint, t),
    fault: _mix(a.fault, b.fault, t),
    split: _mix(a.split, b.split, t),
    sweep: _mix(a.sweep, b.sweep, t),
    rift: _mix(a.rift, b.rift, t),
  );

  /// Свет в пути: только пока ядро действительно запускается или восстанавливает соединение.
  bool get travels => sweep > 0 || rift > 0;

  GatePose copyWith({double? slit}) =>
      GatePose(open: open, slit: slit ?? this.slit, power: power, mint: mint, fault: fault, split: split, sweep: sweep, rift: rift);

  List<double> get _values => [open, slit, power, mint, fault, split, sweep, rift];

  @override
  bool operator ==(Object other) => other is GatePose && listEquals(other._values, _values);

  @override
  int get hashCode => Object.hashAll(_values);

  @override
  String toString() => 'GatePose(open $open, slit $slit, power $power, mint $mint, fault $fault, split $split, sweep $sweep, rift $rift)';
}

/// Цвета сцены. [light] описывает свет по высоте, от льда к острию; [lit] красит ламель у проёма.
@immutable
class GateLight {
  const GateLight({
    required this.wall,
    required this.lit,
    required this.edge,
    required this.core,
    required this.light,
    required this.floor,
    required this.cat,
    required this.mirror,
  });

  final Color wall, lit, edge, core, floor, cat;
  final List<Color> light;
  final double mirror;

  bool get day => wall.r > 0.5;

  static const GateLight night = GateLight(
    wall: Color(0xFF080C12),
    lit: Color(0xFF2C547E),
    edge: Color(0xFFB0DAFF),
    core: Color(0xFFFFFFFF),
    light: [Color(0xFFFFFFFF), Color(0xFFE2F0FC), Color(0xFF78B0DE), Color(0xFF346098)],
    floor: Color(0xFF0C121B),
    cat: Color(0xFF05090F),
    mirror: 0.62,
  );

  static const GateLight mintNight = GateLight(
    wall: Color(0xFF080C12),
    lit: Color(0xFF245C68),
    edge: Color(0xFFAAF6E2),
    core: Color(0xFFFFFFFF),
    light: [Color(0xFFFFFFFF), Color(0xFFD6FAEE), Color(0xFF66CEB6), Color(0xFF227076)],
    floor: Color(0xFF0C121B),
    cat: Color(0xFF05090F),
    mirror: 0.62,
  );

  static const GateLight coralNight = GateLight(
    wall: Color(0xFF080C12),
    lit: Color(0xFF443F50),
    edge: Color(0xFFFFCEC0),
    core: Color(0xFFFFFFFF),
    light: [Color(0xFFFFFFFF), Color(0xFFFFC2AE), Color(0xFFE88070), Color(0xFF6C3436)],
    floor: Color(0xFF0C121B),
    cat: Color(0xFF05090F),
    mirror: 0.62,
  );

  static const GateLight noon = GateLight(
    wall: Color(0xFFE4E8ED),
    lit: Color(0xFFFAFCFF),
    edge: Color(0xFFFFFFFF),
    core: Color(0xFFD6FAFF),
    light: [Color(0xFFB0EEFF), Color(0xFF70BAFF), Color(0xFF2A6AFA), Color(0xFF0C42E8)],
    floor: Color(0xFFECF2F8),
    cat: Color(0xFF071020),
    mirror: 0.48,
  );

  static const GateLight mintNoon = GateLight(
    wall: Color(0xFFE4E8ED),
    lit: Color(0xFFFAFCFF),
    edge: Color(0xFFFFFFFF),
    core: Color(0xFFD4FFF9),
    light: [Color(0xFFACF3F4), Color(0xFF69C2F8), Color(0xFF266EF6), Color(0xFF0C42E8)],
    floor: Color(0xFFECF2F8),
    cat: Color(0xFF071020),
    mirror: 0.48,
  );

  static const GateLight coralNoon = GateLight(
    wall: Color(0xFFE4E8ED),
    lit: Color(0xFFFAFCFF),
    edge: Color(0xFFFFFFFF),
    core: Color(0xFFFFE6E0),
    light: [Color(0xFFFFD6CE), Color(0xFFF08276), Color(0xFFC8463C), Color(0xFFA02A28)],
    floor: Color(0xFFECF2F8),
    cat: Color(0xFF071020),
    mirror: 0.48,
  );

  static GateLight lerp(GateLight a, GateLight b, double t) {
    if (t <= 0) return a;
    if (t >= 1) return b;
    Color at(Color from, Color to) => Color.lerp(from, to, t)!;
    return GateLight(
      wall: at(a.wall, b.wall),
      lit: at(a.lit, b.lit),
      edge: at(a.edge, b.edge),
      core: at(a.core, b.core),
      light: [for (final (i, color) in a.light.indexed) at(color, b.light[i])],
      floor: at(a.floor, b.floor),
      cat: at(a.cat, b.cat),
      mirror: _mix(a.mirror, b.mirror, t),
    );
  }

  static GateLight of(GatePose pose, {required bool day}) {
    final calm = lerp(day ? noon : night, day ? mintNoon : mintNight, pose.mint);
    return lerp(calm, day ? coralNoon : coralNight, pose.fault);
  }
}

/// Где на холсте стоят ворота. Все числа в логических пикселях.
@immutable
class GateFrame {
  const GateFrame({
    required this.size,
    required this.x,
    required this.base,
    required this.wide,
    required this.high,
    required this.pitch,
    required this.cat,
    this.catX = 0.44,
  });

  /// Ставит проём так, чтобы его свет поднимался от льда [base] до линии [top].
  ///
  /// Шаг ламелей и ось округлены до целых точек экрана [pixel], иначе ровный ряд рябил бы на обычных мониторах.
  factory GateFrame.fit(Size size, {required double base, required double top, required double pixel, double slender = 0.21}) {
    double snap(double value) => (value * pixel).round() / pixel;
    final high = math.max(60.0, (base - top) / reach), wide = high * slender;
    return GateFrame(
      size: size,
      x: snap(size.width / 2),
      base: snap(base),
      wide: wide,
      high: high,
      pitch: math.max(snap(wide / 7), 3 / pixel),
      cat: high * 0.2347,
    );
  }

  /// Свет за ламелями поднимается выше самого проёма во столько раз и расходится во столько раз шире.
  static const double reach = 1.16;
  static const double spread = 3.6;

  final Size size;

  /// Ось проёма и линия льда.
  final double x, base;

  /// Половина ширины проёма внизу, его высота и шаг ламелей.
  final double wide, high, pitch;

  /// Рост кота и его место: доля роста вправо от оси.
  final double cat, catX;

  /// Область, нажатие на которую равно нажатию на ворота.
  Rect get touch {
    final half = math.max(wide * 2.1, 64.0);
    return Rect.fromLTRB(math.max(0, x - half), math.max(0, base - high * 1.06), math.min(size.width, x + half), base + cat * 0.5);
  }

  @override
  bool operator ==(Object other) =>
      other is GateFrame &&
      other.size == size &&
      other.x == x &&
      other.base == base &&
      other.wide == wide &&
      other.high == high &&
      other.pitch == pitch &&
      other.cat == cat &&
      other.catX == catX;

  @override
  int get hashCode => Object.hash(size, x, base, wide, high, pitch, cat, catX);
}

/// Один кадр сцены. Рисунок зависит только от параметров: одинаковые дают одинаковый.
class GateDrawing {
  GateDrawing({required this.frame, required this.pose, required this.light, this.travel = 0});

  final GateFrame frame;
  final GatePose pose;
  final GateLight light;

  /// Где сейчас проходит свет или разрыв: от -1 слева до 1 справа.
  final double travel;

  static final Path _cat = svgPath(
    'M70 62C66 46 64 26 66 10C76 16 85 24 91 32C97 30 103 30 109 32C115 24 124 16 134 10C136 26 134 46 130 62'
    'C131 72 127 82 119 89C118 96 122 104 128 113C140 131 150 155 153 184C155 206 152 226 146 238C160 241 178 240 192 233'
    'C200 229 206 223 210 216C213 221 211 229 204 236C192 248 172 252 150 252L52 252C46 246 44 232 45 214C46 176 56 138 72 113'
    'C78 104 82 96 81 89C73 82 69 72 70 62Z',
  );

  double get _outerWide => frame.wide * GateFrame.spread;
  double get _outerHigh => frame.high * GateFrame.reach;

  /// Щель и её ореол заданы для шага 6,6 и растут вместе с воротами. В раскрытом проёме она растворяется.
  double get _slit => pose.slit * frame.pitch / 6.6;
  double get _slitShown => 1 - _step(0.18, 0.5, pose.open);
  double get _glow => math.max(pose.open, math.min(0.42, pose.slit * 0.16));

  /// Стена рисуется один раз и ложится на холст дважды: прямо и отражением.
  void paint(Canvas canvas) {
    final size = frame.size, base = frame.base, floor = Rect.fromLTRB(0, base, size.width, size.height);
    final recorder = ui.PictureRecorder();
    _wall(Canvas(recorder));
    final wall = recorder.endRecording();
    final shift = pose.split * math.min(frame.pitch * 0.6, 7), crack = base - frame.high * 0.52;

    canvas
      ..save()
      ..clipRect(Offset.zero & size)
      ..drawRect(Rect.fromLTRB(0, 0, size.width, base), Paint()..color = light.wall);
    if (shift > 0.01) {
      // Заевшие створки: верх и низ разошлись.
      _half(canvas, wall, Rect.fromLTRB(0, 0, size.width, crack), shift);
      _half(canvas, wall, Rect.fromLTRB(0, crack, size.width, base), -shift);
    } else {
      _half(canvas, wall, Rect.fromLTRB(0, 0, size.width, base), 0);
    }

    if (floor.height > 0) {
      canvas
        ..drawRect(floor, Paint()..color = light.floor)
        ..save()
        ..clipRect(floor)
        ..translate(0, 2 * base)
        ..scale(1, -1)
        ..save()
        ..translate(-shift, 0)
        ..drawPicture(wall)
        ..restore();
      // Кот отражается размыто: девять бледных копий вместо фильтра, который пришлось бы считать в каждом кадре.
      for (var i = 0; i < 9; i++) {
        _drawCat(canvas, alpha: 0.155, lift: frame.cat * (0.02 - i * 0.0225), rim: false);
      }
      canvas.restore();
      // Лёд темнеет к зрителю и без шва переходит в фон экрана.
      // Отражение берёт оттенок света: белое пятно на льду не должно стать серым.
      final ice = Color.lerp(light.floor, light.light[light.day ? 1 : 3], (light.day ? 0.10 : 0.34) * pose.open)!, mirror = light.mirror;
      canvas
        ..drawRect(
          floor,
          Paint()
            ..shader = ui.Gradient.linear(
              floor.topLeft,
              floor.bottomLeft,
              [ice.withValues(alpha: 1 - mirror), ice.withValues(alpha: 1 - mirror * 0.62), light.wall.withValues(alpha: 0.94), light.wall],
              const [0, 0.42, 0.86, 1],
            ),
        )
        ..drawRect(
          Rect.fromLTWH(0, base - 0.5, size.width, 1),
          Paint()..color = light.day ? const Color(0xFFFFFFFF).withValues(alpha: 0.5) : light.edge.withValues(alpha: 0.1 + 0.1 * pose.open),
        );
    }
    _drawCat(canvas);
    canvas.restore();
    wall.dispose();
  }

  void _half(Canvas canvas, ui.Picture wall, Rect part, double shift) => canvas
    ..save()
    ..clipRect(part)
    ..translate(shift, 0)
    ..drawPicture(wall)
    ..restore();

  void _wall(Canvas canvas) {
    final day = light.day, x = frame.x, base = frame.base, width = frame.size.width;
    final wide = frame.wide, high = frame.high, pitch = frame.pitch, open = pose.open, power = pose.power, glow = _glow;
    final outerWide = _outerWide, outerHigh = _outerHigh;
    if (open > 0.001 || pose.sweep > 0.001) _behind(canvas);

    // Одинаковые для всех ламелей величины: высоты строк и ширина арок на них.
    final rows = (outerHigh / 9).round().clamp(26, 64);
    final heights = [for (var k = 0; k <= rows; k++) outerHigh * 1.02 * k / rows];
    final inner = [for (final y in heights) _arch(y, wide, high) * open];
    final outer = [for (final y in heights) _arch(y, outerWide, outerHigh)];
    final tintHeights = [for (var k = 0; k <= 5; k++) outerHigh * 1.25 * k / 5];
    double nearAt(double far, double y) =>
        math.exp(-math.max(far - _arch(y, wide, high) * open, 0) / wide * 0.52) * (1 - 0.8 * _step(0.72, 1.45, y / high)) * glow * power;

    double gapAt(double dx, double far, int k) {
      final d = far - inner[k];
      var gap = math.max(
        0.965 * _step(pitch * 0.35, -pitch * 1.15, d),
        0.50 * math.exp(-math.max(d, 0) / wide * 0.96) * _step(0, wide * 1.25, outer[k] - far) * open,
      );
      if (pose.sweep > 0) {
        gap = math.max(
          gap,
          0.34 *
              math.exp(-_square((dx - travel * wide * 2.6) / (wide * 0.62))) *
              _step(outerHigh * 0.98, outerHigh * 0.30, heights[k]) *
              pose.sweep *
              power,
        );
      }
      if (pose.rift > 0) gap *= 1 - 0.96 * pose.rift * math.exp(-_square((dx - travel * wide * 2.1) / (wide * 0.42)));
      return gap;
    }

    final top = outerHigh * 1.02, half = List<double>.filled(rows + 1, 0), fill = Paint(), stroke = Paint()..style = PaintingStyle.stroke;
    stroke.strokeWidth = math.max(0.5, pitch * 0.055);
    final reach = (math.max(x, width - x) / pitch).ceil() + 1;
    for (var i = -reach; i < reach; i++) {
      final cx = x + (i + 0.5) * pitch;
      if (cx < -pitch || cx > width + pitch) continue;
      final dx = cx - x, far = dx.abs(), side = dx < 0 ? 1.0 : -1.0;
      var shut = true;
      for (var k = 0; k <= rows; k++) {
        final gap = gapAt(dx, far, k);
        if (gap > 0.01) shut = false;
        // Сомкнутые ламели заходят друг за друга, иначе сквозь шов просвечивала бы нитка света.
        half[k] = 0.5 * pitch * math.max(0.115, 1 - gap) + 0.3 * (1 - _step(0, 0.05, gap));
      }
      Color tint(double y) {
        final near = nearAt(far, y);
        return day
            ? Color.lerp(Color.lerp(light.wall, light.lit, 0.25 + 0.75 * _clamp(near * 1.5)), const Color(0xFFC4D8F4), _clamp(0.30 * near))!
            : Color.lerp(light.wall, light.lit, _clamp(near * near * 0.85 + near * 0.12))!;
      }

      final shape = Path();
      if (shut) {
        shape.addRect(Rect.fromLTRB(cx - pitch / 2 - 0.3, 0, cx + pitch / 2 + 0.3, base));
      } else {
        shape
          ..moveTo(cx - pitch / 2 - 0.3, 0)
          ..lineTo(cx + pitch / 2 + 0.3, 0)
          ..lineTo(cx + pitch / 2 + 0.3, base - top);
        for (var k = rows; k >= 0; k--) {
          shape.lineTo(cx + half[k], base - heights[k]);
        }
        for (var k = 0; k <= rows; k++) {
          shape.lineTo(cx - half[k], base - heights[k]);
        }
        shape
          ..lineTo(cx - pitch / 2 - 0.3, base - top)
          ..close();
      }
      fill.shader = ui.Gradient.linear(
        Offset(0, base),
        Offset(0, base - outerHigh * 1.25),
        [for (final y in tintHeights) tint(y)],
        const [0, 0.2, 0.4, 0.6, 0.8, 1],
      );
      canvas.drawPath(shape, fill);

      // Объём: тень с дальней стороны, блик на кромке, обращённой к свету. К краям широкой стены рельеф тише.
      final near = nearAt(far, high * 0.15);
      final relief = 1 - 0.4 * _step(outerWide * 0.8, outerWide * 1.8, far);
      final depth = (day ? 0.10 + 0.20 * near : 0.20 + 0.22 * near) * relief,
          dark = day ? const Color(0xFF5C78A0) : const Color(0xFF000000);
      fill.shader = ui.Gradient.linear(
        Offset(cx - pitch / 2, 0),
        Offset(cx + pitch / 2, 0),
        [dark.withValues(alpha: side > 0 ? depth : 0), dark.withValues(alpha: 0.02), dark.withValues(alpha: side > 0 ? 0 : depth)],
        const [0, 0.55, 1],
      );
      canvas.drawPath(shape, fill);
      if (shut) continue;

      final shine = _clamp(near * 1.25) * (day ? 0.9 : 0.95), edge = Path();
      for (var k = 0; k <= rows; k++) {
        final at = cx + side * (half[k] - stroke.strokeWidth / 2);
        k == 0 ? edge.moveTo(at, base) : edge.lineTo(at, base - heights[k]);
      }
      stroke.shader = ui.Gradient.linear(
        Offset(0, base),
        Offset(0, base - outerHigh),
        [light.edge.withValues(alpha: shine), light.edge.withValues(alpha: shine * 0.75), light.edge.withValues(alpha: 0)],
        const [0, 0.45, 1],
      );
      canvas.drawPath(edge, stroke);
    }
    _needle(canvas);
    if (!day) {
      // Воздух вокруг света.
      final far = light.light[3], strength = 0.55 * glow * power;
      _spot(
        canvas,
        Offset(x, base - high * 0.28),
        wide * 3.1,
        high * 0.98,
        [far.withValues(alpha: strength), far.withValues(alpha: strength * 0.36), far.withValues(alpha: 0)],
        const [0, 0.5, 1],
        blend: BlendMode.plus,
      );
    }
  }

  /// Свет за ламелями: виден только внутри большой арки.
  void _behind(Canvas canvas) {
    final x = frame.x, base = frame.base, width = frame.size.width, wide = frame.wide, high = frame.high, power = pose.power;
    final outerWide = _outerWide, outerHigh = _outerHigh, colors = light.light, area = Rect.fromLTRB(0, base - outerHigh, width, base);
    final arch = Path()..moveTo(x - outerWide, base);
    const parts = 36;
    for (var i = 0; i <= parts; i++) {
      final y = outerHigh * i / parts;
      arch.lineTo(x - _arch(y, outerWide, outerHigh), base - y);
    }
    for (var i = parts; i >= 0; i--) {
      final y = outerHigh * i / parts;
      arch.lineTo(x + _arch(y, outerWide, outerHigh), base - y);
    }
    canvas
      ..save()
      ..clipPath(arch..close());
    if (light.day) {
      canvas.drawRect(
        area,
        Paint()..shader = ui.Gradient.linear(Offset(0, base), Offset(0, base - high * 1.02), colors, const [0, 0.26, 0.62, 1]),
      );
      final core = light.core;
      _spot(
        canvas,
        Offset(x, base - high * 0.08),
        wide * 1.05,
        high * 0.40,
        [core.withValues(alpha: 0.95), core.withValues(alpha: 0.45), core.withValues(alpha: 0)],
        const [0, 0.45, 1],
      );
    } else {
      canvas.drawRect(area, Paint()..color = Color.lerp(light.wall, colors[3], 0.62 * power)!);
      _spot(
        canvas,
        Offset(x, base - high * 0.10),
        wide * 2.1,
        high * 1.06,
        [
          colors[0].withValues(alpha: power),
          colors[0].withValues(alpha: 0.98 * power),
          colors[1].withValues(alpha: 0.95 * power),
          colors[2].withValues(alpha: 0.85 * power),
          colors[3].withValues(alpha: 0.6 * power),
        ],
        const [0, 0.36, 0.56, 0.80, 1],
        flood: true,
      );
    }
    canvas.restore();
  }

  /// Овал света: круговой градиент, растянутый до нужных полуосей. [flood] заливает и углы вокруг овала.
  void _spot(
    Canvas canvas,
    Offset center,
    double rx,
    double ry,
    List<Color> colors,
    List<double> stops, {
    BlendMode blend = BlendMode.srcOver,
    bool flood = false,
  }) => canvas
    ..save()
    ..translate(center.dx, center.dy)
    ..scale(rx, ry)
    ..drawRect(
      Rect.fromCenter(center: Offset.zero, width: flood ? 3.6 : 2, height: 2),
      Paint()
        ..blendMode = blend
        ..shader = ui.Gradient.radial(Offset.zero, 1, colors, stops),
    )
    ..restore();

  /// Игла света между сомкнутыми створками.
  void _needle(Canvas canvas) {
    final slit = _slit, shown = _slitShown * pose.power;
    if (slit <= 0.02 || shown <= 0.01) return;
    final day = light.day,
        x = frame.x,
        base = frame.base,
        top = frame.high * 0.92,
        colors = light.light,
        halo = day ? colors[2] : colors[1];
    // Ореол: два вытянутых мягких пятна. Видимого края у них нет, поэтому игла светится, а не лежит на подложке.
    void glow(double half, double height, double alpha) => _spot(
      canvas,
      Offset(x, base),
      slit * half,
      height,
      [
        for (final share in const [1.0, 0.66, 0.30, 0.09, 0.0]) halo.withValues(alpha: alpha * share * shown),
      ],
      const [0, 0.22, 0.48, 0.74, 1],
    );
    glow(11, top * 1.04, day ? 0.24 : 0.26);
    glow(4.2, top * 0.98, day ? 0.34 : 0.42);
    final half = slit * 0.62;
    canvas.drawPath(
      Path()
        ..moveTo(x - half, base)
        ..quadraticBezierTo(x - half, base - top * 0.6, x, base - top)
        ..quadraticBezierTo(x + half, base - top * 0.6, x + half, base)
        ..close(),
      Paint()
        ..shader = ui.Gradient.linear(
          Offset(0, base),
          Offset(0, base - top),
          [
            (day ? colors[2] : light.core).withValues(alpha: shown),
            (day ? colors[3] : colors[1]).withValues(alpha: 0.8 * shown),
            halo.withValues(alpha: 0),
          ],
          const [0, 0.55, 1],
        ),
    );
  }

  void _drawCat(Canvas canvas, {double alpha = 1, double lift = 0, bool rim = true}) {
    final scale = frame.cat / 252, open = pose.open;
    if (scale <= 0) return;
    canvas
      ..save()
      ..translate(frame.x + frame.catX * frame.cat - 100 * scale, frame.base + 0.06 * frame.cat - 252 * scale + lift)
      ..scale(scale)
      ..drawPath(_cat, Paint()..color = light.cat.withValues(alpha: alpha));
    // Кромка, обращённая к свету.
    final shine = light.day ? 0.55 * (1 - open) : (0.34 * open + 0.9 * (1 - open)) * pose.power;
    if (rim && shine > 0.01) {
      final color = light.day ? light.light[2] : light.edge;
      canvas
        ..clipPath(_cat)
        ..drawPath(
          _cat,
          Paint()
            ..style = PaintingStyle.stroke
            ..strokeWidth = light.day ? 5 : 7
            ..shader = ui.Gradient.linear(const Offset(44, 0), const Offset(165, 0), [
              color.withValues(alpha: shine),
              color.withValues(alpha: light.day ? 0 : .42 * (1 - open) * pose.power),
            ]),
        );
    }
    canvas.restore();
  }
}

/// Живая сцена. Движение начинается только со сменой [pose] и заканчивается вместе с ней; в покое кадров нет.
class GateScene extends StatefulWidget {
  const GateScene({super.key, required this.frame, required this.pose, this.touch, this.traffic});

  final GateFrame frame;
  final GatePose pose;

  /// 0…1: указатель над воротами или палец на них. Щель отвечает сразу, ещё до ответа движка.
  final Animation<double>? touch;

  /// Подтверждённая скорость. По ней раз в секунду чуть меняется яркость крайних ламелей.
  final ValueListenable<Traffic>? traffic;

  @override
  State<GateScene> createState() => GateSceneState();
}

class GateSceneState extends State<GateScene> with TickerProviderStateMixin {
  late final AnimationController _turn = AnimationController(vsync: this, value: 1)..addStatusListener(_settled);
  late final AnimationController _travel = AnimationController(vsync: this, duration: Motion.gateSweep);
  late final AnimationController _flow = AnimationController(vsync: this, duration: const Duration(milliseconds: 700));
  late GatePose _from = widget.pose, _to = widget.pose;
  Curve _curve = Motion.ease;
  bool _still = false;

  /// Что нарисовано сейчас. Тесты сверяют это с состоянием движка.
  GatePose get shown => GatePose.lerp(_from, _to, _curve.transform(_turn.value));
  bool get moving => _turn.isAnimating || _travel.isAnimating || _flow.isAnimating;

  /// Без движения бегущий свет стоит сбоку: состояние отличимо и на неподвижном кадре.
  double get _place => _still ? 0.45 : math.sin(_travel.value * 2 * math.pi);

  @override
  void initState() {
    super.initState();
    widget.traffic?.addListener(_measure);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _still = Motion.reduced(context);
    if (_still) _finish();
    _run();
  }

  @override
  void didUpdateWidget(GateScene oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.traffic != widget.traffic) {
      oldWidget.traffic?.removeListener(_measure);
      widget.traffic?.addListener(_measure);
    }
    if (oldWidget.pose == widget.pose) return;
    _from = shown;
    _to = widget.pose;
    if (_still) return _finish();
    final wider = _to.open > _from.open + 0.5, narrower = _to.open < _from.open - 0.1;
    _curve = wider
        ? Motion.open
        : narrower
        ? Motion.close
        : Motion.ease;
    _turn.duration = wider
        ? Motion.gateOpen
        : narrower
        ? Motion.gateClose
        : Motion.calm;
    if (_to.travels && !_travel.isAnimating) _travel.value = 0;
    unawaited(_turn.forward(from: 0));
    _run();
  }

  void _finish() {
    _from = _to;
    _turn.value = 1;
  }

  void _run() {
    final moving = !_still && (_to.travels || (_turn.isAnimating && _from.travels));
    if (moving && !_travel.isAnimating) unawaited(_travel.repeat());
    if (!moving && _travel.isAnimating) _travel.stop();
  }

  void _settled(AnimationStatus status) {
    if (status == AnimationStatus.completed) _run();
  }

  void _measure() {
    final level = flowLevel(widget.traffic?.value ?? Traffic.none);
    if ((level - _flow.value).abs() < 0.01) return;
    if (_still) {
      _flow.value = level;
    } else {
      unawaited(_flow.animateTo(level, curve: Curves.easeOut));
    }
  }

  @override
  void dispose() {
    widget.traffic?.removeListener(_measure);
    _turn.dispose();
    _travel.dispose();
    _flow.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final day = lightAppearance(context), frame = widget.frame;
    return ExcludeSemantics(
      child: SizedBox.fromSize(
        size: frame.size,
        child: Stack(
          fit: StackFit.expand,
          children: [
            RepaintBoundary(
              child: CustomPaint(painter: _ScenePainter(this, frame, day: day)),
            ),
            if (widget.traffic != null)
              RepaintBoundary(
                child: CustomPaint(painter: _FlowPainter(this, frame, day: day)),
              ),
          ],
        ),
      ),
    );
  }
}

/// Доля «наполненности» канала для яркости ламелей: логарифм, чтобы была видна и переписка, и загрузка файла.
double flowLevel(Traffic traffic) {
  final bytes = traffic.up + traffic.down;
  return bytes <= 0 ? 0 : _clamp(math.log(1 + bytes / 16384) / math.log(1 + 1024));
}

class _ScenePainter extends CustomPainter {
  _ScenePainter(this.scene, this.frame, {required this.day})
    : super(repaint: Listenable.merge([scene._turn, scene._travel, scene.widget.touch]));

  final GateSceneState scene;
  final GateFrame frame;
  final bool day;

  @override
  void paint(Canvas canvas, Size size) {
    var pose = scene.shown;
    final touch = scene.widget.touch?.value ?? 0;
    if (touch > 0 && pose.slit > 0) pose = pose.copyWith(slit: pose.slit + touch);
    GateDrawing(
      frame: frame,
      pose: pose,
      light: GateLight.of(pose, day: day),
      travel: scene._place,
    ).paint(canvas);
  }

  @override
  bool shouldRepaint(_ScenePainter old) => old.frame != frame || old.day != day || old.scene != scene;
}

/// Крайние ламели светлеют вместе со скоростью. Слой отдельный: ради него сама сцена не перерисовывается.
class _FlowPainter extends CustomPainter {
  _FlowPainter(this.scene, this.frame, {required this.day}) : super(repaint: Listenable.merge([scene._turn, scene._flow]));

  final GateSceneState scene;
  final GateFrame frame;
  final bool day;

  @override
  void paint(Canvas canvas, Size size) {
    final pose = scene.shown, level = scene._flow.value * _square(pose.open) * pose.mint;
    if (level < 0.01) return;
    final light = GateLight.of(pose, day: day), color = day ? light.light[2] : light.light[1];
    final outerWide = frame.wide * GateFrame.spread, outerHigh = frame.high * GateFrame.reach;
    final paint = Paint()..blendMode = day ? BlendMode.srcOver : BlendMode.plus;
    final last = (outerWide * 0.92 / frame.pitch).floor(), first = (frame.wide * 1.15 / frame.pitch).ceil();
    canvas.clipRect(Offset.zero & size);
    for (var i = first; i <= last; i++) {
      final far = i * frame.pitch;
      double y = 0;
      while (y < outerHigh && _arch(y, outerWide, outerHigh) > far) {
        y += outerHigh / 40;
      }
      final gap = 0.5 * math.exp(-(far - frame.wide) / frame.wide * 0.96) * frame.pitch;
      final strength = level * (day ? 0.5 : 0.42) * _step(outerWide * 0.92, frame.wide * 1.1, far);
      if (gap < 0.3 || strength < 0.01) continue;
      paint.shader = ui.Gradient.linear(
        Offset(0, frame.base),
        Offset(0, frame.base - y),
        [color.withValues(alpha: strength), color.withValues(alpha: strength * 0.6), color.withValues(alpha: 0)],
        const [0, 0.5, 1],
      );
      for (final side in const [-1, 1]) {
        final at = frame.x + side * far;
        canvas.drawRect(Rect.fromLTRB(at - gap / 2, frame.base - y, at + gap / 2, frame.base), paint);
      }
    }
  }

  @override
  bool shouldRepaint(_FlowPainter old) => old.frame != frame || old.day != day || old.scene != scene;
}
