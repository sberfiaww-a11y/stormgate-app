import 'dart:async';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/scheduler.dart';
import 'package:flutter/widgets.dart';

import '../config.dart';
import 'theme.dart';

/// Фон экранов: ровный тон стены. В новогодней сборке поверх сцены идёт редкий снег.
///
/// Обычная сборка здесь не рисует ни одного лишнего кадра. Снег лежит отдельным слоем и не вызывает перестройку
/// интерфейса, скрытое приложение его останавливает, а настройка «Уменьшить движение» убирает совсем.
class Backdrop extends StatefulWidget {
  const Backdrop({super.key, required this.child, this.winter = seasonWinter});

  final Widget child;
  final bool winter;

  @override
  State<Backdrop> createState() => _BackdropState();
}

class _BackdropState extends State<Backdrop> with SingleTickerProviderStateMixin {
  final ValueNotifier<double> _time = ValueNotifier(40);
  final Stopwatch _watch = Stopwatch();
  late final Ticker _ticker = createTicker((_) => _time.value = 40 + _watch.elapsedMilliseconds / 1000);
  late final AppLifecycleListener _lifecycle;
  bool _still = false;
  bool _hidden = false;

  @override
  void initState() {
    super.initState();
    _lifecycle = AppLifecycleListener(onShow: () => _hide(false), onHide: () => _hide(true));
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _still = Motion.reduced(context);
    _run();
  }

  @override
  void didUpdateWidget(Backdrop old) {
    super.didUpdateWidget(old);
    _run();
  }

  void _hide(bool hidden) {
    _hidden = hidden;
    _run();
  }

  void _run() {
    final snowing = widget.winter && !_still && !_hidden;
    if (snowing && !_ticker.isActive) {
      _watch.start();
      unawaited(_ticker.start());
    }
    if (!snowing && _ticker.isActive) {
      _watch.stop();
      _ticker.stop();
    }
  }

  @override
  void dispose() {
    _ticker.dispose();
    _lifecycle.dispose();
    _time.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ColoredBox(
    color: Ice.night.onSurface(context),
    child: Stack(
      fit: StackFit.expand,
      children: [
        widget.child,
        if (widget.winter && !_still)
          IgnorePointer(
            child: RepaintBoundary(
              child: CustomPaint(painter: _SnowPainter(_time, day: lightAppearance(context))),
            ),
          ),
      ],
    ),
  );
}

/// Снег по двум осям: снежинка падает строго вниз, а весь слой покачивает ветер. Два слоя дают глубину.
/// Каждый слой рисуется одним вызовом, поэтому дешевле обычной картинки.
class _SnowPainter extends CustomPainter {
  _SnowPainter(this.time, {required this.day}) : super(repaint: time);

  final ValueNotifier<double> time;

  /// Днём белый снег на светлой стене не виден, поэтому он чуть синее.
  final bool day;

  static final List<_Layer> _layers = [
    _Layer(seed: 7, count: 30, radius: 0.95, alpha: 0.5, speed: 14, sway: 9, period: 15),
    _Layer(seed: 23, count: 16, radius: 1.55, alpha: 0.55, speed: 22, sway: 19, period: 19),
  ];

  @override
  void paint(Canvas canvas, Size size) {
    for (final layer in _layers) {
      layer.paint(canvas, size, time.value, day ? const Color(0xFF8FB2DC) : const Color(0xFFF0F8FF));
    }
  }

  @override
  bool shouldRepaint(_SnowPainter old) => old.day != day;
}

class _Layer {
  _Layer({
    required int seed,
    required this.count,
    required double radius,
    required this.alpha,
    required this.speed,
    required this.sway,
    required this.period,
  }) : _paint = Paint()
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
  final double alpha;
  final double speed;
  final double sway;
  final double period;
  final Paint _paint;
  final List<Offset> _places = [];
  final List<double> _pace = [];
  late final Float32List _points;

  void paint(Canvas canvas, Size size, double time, Color color) {
    final wind = sway * math.sin(time * 2 * math.pi / period);
    final height = size.height + 16;
    for (var i = 0; i < count; i++) {
      _points[i * 2] = _places[i].dx * size.width + wind;
      _points[i * 2 + 1] = (_places[i].dy * height + speed * _pace[i] * time) % height - 8;
    }
    canvas.drawRawPoints(ui.PointMode.points, _points, _paint..color = color.withValues(alpha: alpha));
  }
}
