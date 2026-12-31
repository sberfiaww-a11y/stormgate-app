import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/physics.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import '../platform/engine.dart';
import 'theme.dart';

/// Главная кнопка. Жемчужная, пока нужно действие. Во время подключения её ледяной ореол дышит и по кольцу бежит свет.
/// С включённым соединением она становится тёмным стеклом в спокойном изумрудном сиянии.
///
/// Всё движение рисует один холст: дерево виджетов в кадре не перестраивается.
class PowerButton extends StatefulWidget {
  const PowerButton({super.key, required this.state, required this.label, required this.onTap, this.size = 236});

  final LinkState state;
  final String label;
  final VoidCallback? onTap;
  final double size;

  @override
  State<PowerButton> createState() => _PowerButtonState();
}

class _PowerButtonState extends State<PowerButton> with TickerProviderStateMixin {
  /// Нажатие: 1 в покое, меньше под пальцем.
  late final AnimationController _press = AnimationController.unbounded(vsync: this, value: 1);

  /// 0: отключено, 1: подключено.
  late final AnimationController _glow = AnimationController.unbounded(vsync: this, value: _glowTarget);

  /// 0…1: насколько видны бегущий свет и дыхание.
  late final AnimationController _work = AnimationController(vsync: this, duration: Motion.calm, value: _working ? 1 : 0);
  late final AnimationController _turn = AnimationController(vsync: this, duration: const Duration(milliseconds: 2600));
  bool _still = false;
  bool _focused = false;

  bool get _working => widget.state == LinkState.connecting || widget.state == LinkState.stopping;
  double get _glowTarget => widget.state == LinkState.on ? 1 : 0;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _still = Motion.reduced(context);
    _breathe();
  }

  @override
  void didUpdateWidget(PowerButton old) {
    super.didUpdateWidget(old);
    if (old.state == widget.state) return;
    if (_still) {
      _glow.value = _glowTarget;
      _work.value = _working ? 1 : 0;
    } else {
      unawaited(_glow.animateWith(SpringSimulation(Motion.glow, _glow.value, _glowTarget, _glow.velocity)));
      unawaited(_work.animateTo(_working ? 1 : 0, curve: Motion.ease));
    }
    _breathe();
    if (widget.state == LinkState.on) unawaited(HapticFeedback.mediumImpact());
  }

  /// Ореол дышит, пока соединение включается или выключается. В остальное время кнопка неподвижна: открытый экран
  /// не тратит заряд на то, чего не видно.
  void _breathe() {
    final moving = !_still && _working;
    if (moving && !_turn.isAnimating) unawaited(_turn.repeat());
    if (!moving && _turn.isAnimating) _turn.stop();
  }

  void _lean(double target) {
    if (_still) return;
    unawaited(_press.animateWith(SpringSimulation(Motion.button, _press.value, target, _press.velocity)));
  }

  void _tap() {
    unawaited(HapticFeedback.heavyImpact());
    widget.onTap?.call();
  }

  @override
  void dispose() {
    _press.dispose();
    _glow.dispose();
    _work.dispose();
    _turn.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Semantics(
        container: true,
        button: true,
        enabled: widget.onTap != null,
        label: widget.label,
        excludeSemantics: true,
        onTap: widget.onTap == null ? null : _tap,
        child: FocusableActionDetector(
          enabled: widget.onTap != null,
          mouseCursor: SystemMouseCursors.click,
          actions: {
            ActivateIntent: CallbackAction<ActivateIntent>(onInvoke: (_) {
              _tap();
              return null;
            }),
          },
          onShowFocusHighlight: (focused) {
            if (mounted) setState(() => _focused = focused);
          },
          child: GestureDetector(
            behavior: HitTestBehavior.translucent,
            onTapDown: (_) => _lean(0.93),
            onTapUp: (_) => _lean(1),
            onTapCancel: () => _lean(1),
            onTap: widget.onTap == null ? null : _tap,
            child: RepaintBoundary(
              child: CustomPaint(
                size: Size.square(widget.size),
                painter: _PowerPainter(press: _press, glow: _glow, work: _work, turn: _turn, focused: _focused),
              ),
            ),
          ),
        ),
      );
}

class _PowerPainter extends CustomPainter {
  _PowerPainter({required this.press, required this.glow, required this.work, required this.turn, required this.focused})
      : super(repaint: Listenable.merge([press, glow, work, turn]));

  final Animation<double> press;
  final Animation<double> glow;
  final Animation<double> work;
  final Animation<double> turn;
  final bool focused;

  static const Color _emerald = Color(0xFF5EE0C0); // изумруд с каплей льда

  static Color _mix(Color a, Color b, double t) => Color.lerp(a, b, t.clamp(0.0, 1.0))!;

  @override
  void paint(Canvas canvas, Size size) {
    final center = size.center(Offset.zero);
    final on = glow.value.clamp(0.0, 1.0);
    final busy = work.value;
    final breath = 0.5 - 0.5 * math.cos(turn.value * 2 * math.pi);
    final radius = size.width * 0.33 * press.value;
    final light = _mix(Ice.cyan, _emerald, on);

    // Ореол.
    final strength = 0.16 + busy * (0.10 + 0.26 * breath) + on * (0.20 + 0.05 * breath);
    final reach = radius * (1.42 + 0.10 * busy * breath + 0.05 * on);
    canvas.drawCircle(
      center,
      reach,
      Paint()
        ..shader = ui.Gradient.radial(
          center,
          reach,
          [light.withValues(alpha: strength), light.withValues(alpha: strength * 0.45), light.withValues(alpha: 0)],
          [radius / reach * 0.86, radius / reach * 1.12, 1],
        ),
    );

    // Кольцо: тонкое в покое, цветное при соединении.
    final ring = radius * 1.17;
    canvas.drawCircle(
      center,
      ring,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.4
        ..color = _mix(Ice.edge, _emerald.withValues(alpha: 0.6), on),
    );
    if (busy > 0.01) {
      final start = turn.value * 4 * math.pi;
      final arc = Rect.fromCircle(center: center, radius: ring);
      canvas.drawArc(
        arc,
        start,
        1.9,
        false,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2.6
          ..strokeCap = StrokeCap.round
          ..shader = SweepGradient(
            colors: [Ice.ice.withValues(alpha: 0), Ice.pearlTop.withValues(alpha: busy)],
            stops: const [0, 0.302],
            transform: GradientRotation(start),
          ).createShader(arc),
      );
    }

    // Диск: жемчуг переходит в ночное стекло.
    final disc = Rect.fromCircle(center: center, radius: radius);
    canvas
      ..drawCircle(
        center + Offset(0, radius * 0.10),
        radius,
        Paint()
          ..color = const Color(0x80000000)
          ..maskFilter = MaskFilter.blur(BlurStyle.normal, radius * 0.18),
      )
      ..drawCircle(
        center,
        radius,
        Paint()
          ..shader = ui.Gradient.linear(
            disc.topCenter,
            disc.bottomCenter,
            [_mix(Ice.pearlTop, const Color(0xFF1B2A3C), on), _mix(Ice.pearlLow, const Color(0xFF090F18), on)],
          ),
      )
      ..drawCircle(
        center,
        radius - 0.6,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.2
          ..shader = ui.Gradient.linear(
            disc.topCenter,
            disc.bottomCenter,
            [_mix(Ice.pearlTop, const Color(0x99D7FBEF), on), _mix(const Color(0x33BFD9F2), const Color(0x1434D399), on)],
          ),
      );

    // Знак включения.
    final arm = radius * 0.30;
    final glyph = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = radius * 0.075
      ..strokeCap = StrokeCap.round
      ..color = _mix(Ice.onPearl, Ice.mint, on);
    canvas
      ..drawArc(Rect.fromCircle(center: center + Offset(0, arm * 0.08), radius: arm), -math.pi / 2 + 0.72, 2 * math.pi - 1.44, false, glyph)
      ..drawLine(center + Offset(0, -arm * 1.12), center + Offset(0, -arm * 0.08), glyph);

    if (focused) {
      canvas.drawCircle(
        center,
        radius + 5,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2
          ..color = Ice.cyan,
      );
    }
  }

  @override
  bool shouldRepaint(_PowerPainter old) => old.focused != focused;
}
