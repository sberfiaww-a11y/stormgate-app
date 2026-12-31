import 'dart:async';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/scheduler.dart';
import 'package:flutter/widgets.dart';

import '../config.dart';
import 'theme.dart';

/// Полярная ночь за экранами: медленное дыхание двух градиентов и новогодний снег.
///
/// Слой рисуется отдельно от интерфейса и не вызывает его перестройку. Без снега сияние обновляется двадцать раз
/// в секунду: движение так медленно, что чаще незачем, а батарея целее. Скрытое приложение не рисует ничего.
class Backdrop extends StatefulWidget {
  const Backdrop({super.key, required this.child, this.winter = seasonWinter});

  final Widget child;
  final bool winter;

  @override
  State<Backdrop> createState() => _BackdropState();
}

class _BackdropState extends State<Backdrop> with SingleTickerProviderStateMixin {
  static const Duration _calmFrame = Duration(milliseconds: 50);

  final ValueNotifier<double> _time = ValueNotifier(40);
  final Stopwatch _watch = Stopwatch();
  late final Ticker _ticker = createTicker((_) => _advance());
  late final AppLifecycleListener _lifecycle;
  Timer? _timer;
  bool _still = false;
  bool _hidden = false;

  @override
  void initState() {
    super.initState();
    _lifecycle = AppLifecycleListener(
      onShow: () => _hide(false),
      onHide: () => _hide(true),
    );
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _still = Motion.reduced(context);
    _run();
  }

  void _hide(bool hidden) {
    _hidden = hidden;
    _run();
  }

  void _advance() => _time.value = 40 + _watch.elapsedMilliseconds / 1000;

  void _run() {
    final moving = !_still && !_hidden;
    if (moving) {
      _watch.start();
    } else {
      _watch.stop();
    }
    final snowing = moving && widget.winter;
    if (snowing && !_ticker.isActive) unawaited(_ticker.start());
    if (!snowing && _ticker.isActive) _ticker.stop();
    _timer?.cancel();
    _timer = moving && !snowing ? Timer.periodic(_calmFrame, (_) => _advance()) : null;
  }

  @override
  void dispose() {
    _timer?.cancel();
    _ticker.dispose();
    _lifecycle.dispose();
    _time.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Stack(
        fit: StackFit.expand,
        children: [
          RepaintBoundary(child: CustomPaint(painter: _SkyPainter(_time, snow: widget.winter && !_still))),
          widget.child,
        ],
      );
}

class _SkyPainter extends CustomPainter {
  _SkyPainter(this.time, {required this.snow}) : super(repaint: time);

  final ValueNotifier<double> time;
  final bool snow;

  static final Paint _base = Paint()..color = Ice.night;
  static final List<_Light> _lights = [
    // Верхнее сияние справа и отсвет снизу: пропорции и цвета со страницы сайта.
    _Light(0xFF60A5FA, const [0.34, 0.20, 0.08, 0.02, 0], const [0, 0.32, 0.58, 0.8, 1], period: 52, phase: 0),
    _Light(0xFF38BDF8, const [0.16, 0.08, 0.02, 0], const [0, 0.4, 0.74, 1], period: 68, phase: 12),
  ];

  @override
  void paint(Canvas canvas, Size size) {
    canvas.drawRect(Offset.zero & size, _base);
    final wide = math.max(size.width * 1.3, 720.0);
    _lights[0].paint(canvas, time.value,
        center: Offset(size.width * 1.5 - wide / 2, -size.height * 0.05), radius: wide / 2, height: size.height * 0.35, sway: size);
    final low = math.max(size.width * 1.1, 640.0);
    _lights[1].paint(canvas, time.value,
        center: Offset(low / 2 - size.width * 0.24, size.height * 1.05), radius: low / 2, height: size.height * 0.25, sway: size);
    if (snow) _Snow.paint(canvas, size, time.value);
  }

  @override
  bool shouldRepaint(_SkyPainter old) => old.snow != snow;
}

/// Эллипс света. Рисунок готовится один раз, в кадре меняются только место и прозрачность.
class _Light {
  _Light(int color, List<double> alphas, List<double> stops, {required this.period, required this.phase})
      : _paint = Paint()
          ..shader = ui.Gradient.radial(
              Offset.zero, 100, [for (final alpha in alphas) Color(color).withValues(alpha: alpha)], stops);

  final Paint _paint;
  final double period;
  final double phase;

  void paint(Canvas canvas, double time,
      {required Offset center, required double radius, required double height, required Size sway}) {
    // 0…1 и обратно, без остановок на краях.
    final breath = 0.5 - 0.5 * math.cos((time + phase) * 2 * math.pi / period);
    final shift = Offset(sway.width * (0.03 - 0.08 * breath), sway.height * (-0.02 + 0.06 * breath));
    _paint.color = Color.fromRGBO(0, 0, 0, 0.55 + 0.45 * breath);
    canvas
      ..save()
      ..translate(center.dx + shift.dx, center.dy + shift.dy)
      ..scale(radius / 100, height / 100)
      ..drawCircle(Offset.zero, 100, _paint)
      ..restore();
  }
}

/// Снег по двум осям: снежинка падает строго вниз, а весь слой покачивает ветер. Два слоя дают глубину.
/// Каждый слой рисуется одним вызовом, поэтому дешевле обычной картинки.
abstract final class _Snow {
  static final List<_Layer> _layers = [
    _Layer(seed: 7, count: 30, radius: 0.95, alpha: 0.55, speed: 14, sway: 9, period: 15),
    _Layer(seed: 23, count: 16, radius: 1.55, alpha: 0.6, speed: 22, sway: 19, period: 19),
  ];

  static void paint(Canvas canvas, Size size, double time) {
    for (final layer in _layers) {
      layer.paint(canvas, size, time);
    }
  }
}

class _Layer {
  _Layer({
    required int seed,
    required this.count,
    required double radius,
    required double alpha,
    required this.speed,
    required this.sway,
    required this.period,
  }) : _paint = Paint()
          ..color = const Color(0xFFF0F8FF).withValues(alpha: alpha)
          ..strokeWidth = radius * 2
          ..strokeCap = StrokeCap.round {
    final random = math.Random(seed);
    for (var i = 0; i < count; i++) {
      _places.add(Offset(random.nextDouble(), random.nextDouble()));
      _pace.add(0.8 + random.nextDouble() * 0.4);
    }
    _points = Float32List(count * 2);
  }

  final int count;
  final double speed;
  final double sway;
  final double period;
  final Paint _paint;
  final List<Offset> _places = [];
  final List<double> _pace = [];
  late final Float32List _points;

  void paint(Canvas canvas, Size size, double time) {
    final wind = sway * math.sin(time * 2 * math.pi / period);
    final height = size.height + 16;
    for (var i = 0; i < count; i++) {
      _points[i * 2] = _places[i].dx * size.width + wind;
      _points[i * 2 + 1] = (_places[i].dy * height + speed * _pace[i] * time) % height - 8;
    }
    canvas.drawRawPoints(ui.PointMode.points, _points, _paint);
  }
}
