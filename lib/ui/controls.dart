import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import 'glyphs.dart';
import 'theme.dart';

/// Основа всех нажатий: пружина, наведение, видимый фокус с клавиатуры, Enter и пробел, подпись для чтения вслух.
class Pressable extends StatefulWidget {
  const Pressable({
    super.key,
    required this.onTap,
    required this.builder,
    this.label,
    this.selected,
    this.toggled,
    this.radius = 15,
    this.scale = 0.965,
    this.haptic = true,
  });

  /// `null`: нажать нельзя.
  final VoidCallback? onTap;
  final Widget Function(BuildContext context, bool hovered) builder;
  final String? label;
  final bool? selected;
  final bool? toggled;
  final double radius;
  final double scale;
  final bool haptic;

  @override
  State<Pressable> createState() => _PressableState();
}

class _PressableState extends State<Pressable> {
  bool _pressed = false;
  bool _hovered = false;
  bool _focused = false;

  void _press(bool pressed) {
    if (_pressed != pressed && mounted) setState(() => _pressed = pressed);
  }

  void _tap() {
    final onTap = widget.onTap;
    if (onTap == null) return;
    if (widget.haptic) unawaited(HapticFeedback.lightImpact());
    onTap();
  }

  @override
  Widget build(BuildContext context) {
    final enabled = widget.onTap != null;
    final still = Motion.reduced(context);
    return Semantics(
      container: true,
      button: widget.toggled == null,
      enabled: enabled,
      selected: widget.selected,
      toggled: widget.toggled,
      label: widget.label,
      excludeSemantics: widget.label != null,
      onTap: enabled ? _tap : null,
      child: FocusableActionDetector(
        enabled: enabled,
        mouseCursor: enabled ? SystemMouseCursors.click : MouseCursor.defer,
        actions: {
          ActivateIntent: CallbackAction<ActivateIntent>(onInvoke: (_) {
            _tap();
            return null;
          }),
        },
        onShowHoverHighlight: (hovered) {
          if (mounted) setState(() => _hovered = hovered);
        },
        onShowFocusHighlight: (focused) {
          if (mounted) setState(() => _focused = focused);
        },
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTapDown: enabled ? (_) => _press(true) : null,
          onTapUp: enabled ? (_) => _press(false) : null,
          onTapCancel: enabled ? () => _press(false) : null,
          onTap: enabled ? _tap : null,
          child: AnimatedScale(
            scale: _pressed && !still ? widget.scale : 1,
            duration: _pressed ? Motion.press : Motion.release,
            curve: _pressed ? Curves.easeOut : Motion.spring,
            child: DecoratedBox(
              position: DecorationPosition.foreground,
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(widget.radius),
                border: _focused ? Border.all(color: Ice.cyan, width: 2) : null,
              ),
              child: widget.builder(context, _hovered && enabled),
            ),
          ),
        ),
      ),
    );
  }
}

enum ButtonLook { pearl, glass, quiet, danger }

class IceButton extends StatelessWidget {
  const IceButton({
    super.key,
    required this.text,
    required this.onTap,
    this.label,
    this.glyph,
    this.look = ButtonLook.glass,
    this.busy = false,
    this.compact = false,
  });

  final String text;
  final VoidCallback? onTap;

  /// Подпись для чтения вслух, если надпись на кнопке сокращена.
  final String? label;
  final Glyph? glyph;
  final ButtonLook look;
  final bool busy;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final pearl = look == ButtonLook.pearl;
    final ink = switch (look) {
      ButtonLook.pearl => Ice.onPearl,
      ButtonLook.danger => Ice.badInk,
      ButtonLook.glass || ButtonLook.quiet => Ice.text,
    };
    return Pressable(
      onTap: busy ? null : onTap,
      label: label ?? text,
      builder: (context, hovered) => AnimatedOpacity(
        opacity: onTap == null ? 0.5 : 1,
        duration: Motion.quick,
        child: AnimatedContainer(
          duration: Motion.quick,
          curve: Motion.ease,
          constraints: BoxConstraints(minHeight: compact ? 44 : 54),
          padding: EdgeInsets.symmetric(horizontal: compact ? 14 : 18, vertical: 10),
          alignment: compact ? null : Alignment.center,
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(15),
            gradient: pearl
                ? const LinearGradient(
                    begin: Alignment.topCenter, end: Alignment.bottomCenter, colors: [Ice.pearlTop, Ice.pearlLow])
                : null,
            color: switch (look) {
              ButtonLook.pearl => null,
              ButtonLook.glass => hovered ? Ice.toneHigh : Ice.tone,
              ButtonLook.quiet => hovered ? Ice.tone : const Color(0x00000000),
              ButtonLook.danger => const Color(0x1AFDA4AF),
            },
            border: switch (look) {
              ButtonLook.glass => Border.all(color: hovered ? Ice.edgeHigh : Ice.toneEdge),
              ButtonLook.danger => Border.all(color: const Color(0x42FDA4AF)),
              ButtonLook.pearl || ButtonLook.quiet => null,
            },
            boxShadow: pearl
                ? [
                    BoxShadow(
                        color: hovered ? const Color(0x5C7DD3FC) : const Color(0x387DD3FC), blurRadius: 28, offset: const Offset(0, 10)),
                    const BoxShadow(color: Color(0x73000000), blurRadius: 6, offset: Offset(0, 2)),
                  ]
                : null,
          ),
          child: Row(
            mainAxisSize: compact ? MainAxisSize.min : MainAxisSize.max,
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              if (busy) ...[
                Spinner(color: ink),
                const SizedBox(width: 10),
              ] else if (glyph != null) ...[
                GlyphIcon(glyph!, size: compact ? 17 : 19, color: pearl ? ink : Ice.cyan),
                const SizedBox(width: 9),
              ],
              Flexible(
                child: Text(text,
                    textAlign: TextAlign.center, style: Font.strong.copyWith(color: ink, fontSize: compact ? 14.5 : 16)),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Кнопка только из иконки: назад, профиль, обновить.
class GlyphButton extends StatelessWidget {
  const GlyphButton({super.key, required this.glyph, required this.label, required this.onTap});

  final Glyph glyph;
  final String label;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) => Pressable(
        onTap: onTap,
        label: label,
        radius: 14,
        builder: (context, hovered) => AnimatedContainer(
          duration: Motion.quick,
          width: 46,
          height: 46,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(14),
            color: hovered ? Ice.toneHigh : Ice.tone,
            border: Border.all(color: hovered ? Ice.edgeHigh : Ice.toneEdge),
          ),
          child: GlyphIcon(glyph),
        ),
      );
}

class Spinner extends StatefulWidget {
  const Spinner({super.key, this.color = Ice.text, this.size = 18});

  final Color color;
  final double size;

  @override
  State<Spinner> createState() => _SpinnerState();
}

class _SpinnerState extends State<Spinner> with SingleTickerProviderStateMixin {
  late final AnimationController _turn = AnimationController(vsync: this, duration: const Duration(milliseconds: 800));

  @override
  void initState() {
    super.initState();
    unawaited(_turn.repeat());
  }

  @override
  void dispose() {
    _turn.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => RotationTransition(
        turns: _turn,
        child: CustomPaint(size: Size.square(widget.size), painter: _ArcPainter(widget.color)),
      );
}

class _ArcPainter extends CustomPainter {
  const _ArcPainter(this.color);

  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.2
      ..strokeCap = StrokeCap.round;
    canvas.drawArc((Offset.zero & size).deflate(1.5), -1.4, 4.2, false, paint);
  }

  @override
  bool shouldRepaint(_ArcPainter old) => old.color != color;
}

/// Стеклянная карточка с тонкой ледяной гранью сверху. Размытия фона нет: на недорогих телефонах оно съедает кадры,
/// а тёмное стекло выглядит так же.
class Glass extends StatelessWidget {
  const Glass({super.key, required this.child, this.padding = const EdgeInsets.all(18), this.radius = 24, this.night = false});

  final Widget child;
  final EdgeInsets padding;
  final double radius;

  /// Глубокий вариант для главной карточки экрана.
  final bool night;

  @override
  Widget build(BuildContext context) => CustomPaint(
        foregroundPainter: _RimPainter(radius),
        child: DecoratedBox(
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(radius),
            color: night ? null : Ice.glass,
            gradient: night
                ? const LinearGradient(
                    begin: Alignment(-0.6, -1), end: Alignment(0.6, 1), colors: [Color(0xF01C2A40), Color(0xFA090D16)])
                : null,
            border: Border.all(color: Ice.edge),
            boxShadow: const [BoxShadow(color: Color(0x61000000), blurRadius: 40, offset: Offset(0, 18))],
          ),
          child: Padding(padding: padding, child: child),
        ),
      );
}

class _RimPainter extends CustomPainter {
  const _RimPainter(this.radius);

  final double radius;

  @override
  void paint(Canvas canvas, Size size) {
    final line = Rect.fromLTWH(radius, 0, size.width - radius * 2, 1);
    if (line.width <= 0) return;
    canvas.drawRect(
      line,
      Paint()
        ..shader = const LinearGradient(
          colors: [Color(0x00E0F2FE), Color(0x99E0F2FE), Color(0x00E0F2FE)],
          stops: [0, 0.62, 1],
        ).createShader(line),
    );
  }

  @override
  bool shouldRepaint(_RimPainter old) => old.radius != radius;
}

/// Точка состояния. У живой группы расходится тихая волна, как на сайте.
class StateDot extends StatefulWidget {
  const StateDot({super.key, required this.color, this.live = false});

  final Color color;
  final bool live;

  @override
  State<StateDot> createState() => _StateDotState();
}

class _StateDotState extends State<StateDot> with SingleTickerProviderStateMixin {
  late final AnimationController _wave = AnimationController(vsync: this, duration: const Duration(seconds: 3));

  void _sync() {
    final moving = widget.live && !Motion.reduced(context);
    if (moving && !_wave.isAnimating) unawaited(_wave.repeat());
    if (!moving && _wave.isAnimating) _wave.stop();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _sync();
  }

  @override
  void didUpdateWidget(StateDot old) {
    super.didUpdateWidget(old);
    _sync();
  }

  @override
  void dispose() {
    _wave.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) =>
      CustomPaint(size: const Size.square(8), painter: _DotPainter(_wave, widget.color, widget.live));
}

class _DotPainter extends CustomPainter {
  _DotPainter(this.wave, this.color, this.live) : super(repaint: wave);

  final Animation<double> wave;
  final Color color;
  final bool live;

  @override
  void paint(Canvas canvas, Size size) {
    final center = size.center(Offset.zero);
    if (live && wave.value > 0) {
      final spread = Curves.easeOut.transform((wave.value / 0.7).clamp(0.0, 1.0));
      canvas.drawCircle(center, 4 + 7 * spread, Paint()..color = color.withValues(alpha: 0.55 * (1 - spread)));
    }
    canvas.drawCircle(center, 4, Paint()..color = color);
  }

  @override
  bool shouldRepaint(_DotPainter old) => old.color != color || old.live != live;
}

class SwitchRow extends StatelessWidget {
  const SwitchRow({super.key, required this.title, required this.note, required this.value, required this.onChanged});

  final String title;
  final String note;
  final bool value;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) => Pressable(
        onTap: () => onChanged(!value),
        label: '$title. $note',
        toggled: value,
        scale: 0.99,
        builder: (context, hovered) => Padding(
          padding: const EdgeInsets.symmetric(vertical: 11),
          child: Row(children: [
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(title, style: Font.strong),
                const SizedBox(height: 2),
                Text(note, style: Font.small),
              ]),
            ),
            const SizedBox(width: 14),
            _Switch(value: value),
          ]),
        ),
      );
}

class _Switch extends StatelessWidget {
  const _Switch({required this.value});

  final bool value;

  @override
  Widget build(BuildContext context) => AnimatedContainer(
        duration: Motion.quick,
        curve: Motion.ease,
        width: 50,
        height: 30,
        padding: const EdgeInsets.all(3),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(15),
          color: value ? const Color(0x5934D399) : Ice.tone,
          border: Border.all(color: value ? const Color(0x8034D399) : Ice.toneEdge),
        ),
        child: AnimatedAlign(
          duration: Motion.release,
          curve: Motion.glide,
          alignment: value ? Alignment.centerRight : Alignment.centerLeft,
          child: Container(
            width: 22,
            height: 22,
            decoration: const BoxDecoration(
              shape: BoxShape.circle,
              gradient: LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter, colors: [Ice.pearlTop, Ice.pearlLow]),
              boxShadow: [BoxShadow(color: Color(0x66000000), blurRadius: 6, offset: Offset(0, 2))],
            ),
          ),
        ),
      );
}

/// Выбор одного из нескольких: стеклянный ползунок пружинит к выбранной подписи.
class Segments extends StatelessWidget {
  const Segments({super.key, required this.titles, required this.index, required this.onChanged});

  final List<String> titles;
  final int index;
  final ValueChanged<int> onChanged;

  @override
  Widget build(BuildContext context) => Container(
        height: 50,
        padding: const EdgeInsets.all(4),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(17),
          color: Ice.well,
          border: Border.all(color: Ice.edge),
        ),
        child: Stack(children: [
          AnimatedAlign(
            duration: Motion.release,
            curve: Motion.glide,
            alignment: Alignment(titles.length < 2 ? 0 : -1 + 2 * index / (titles.length - 1), 0),
            child: FractionallySizedBox(
              widthFactor: 1 / titles.length,
              heightFactor: 1,
              child: DecoratedBox(
                decoration: BoxDecoration(borderRadius: BorderRadius.circular(13), color: Ice.toneHigh, border: Border.all(color: Ice.toneEdge)),
              ),
            ),
          ),
          Row(children: [
            for (final (place, title) in titles.indexed)
              Expanded(
                child: Pressable(
                  onTap: () => onChanged(place),
                  label: title,
                  selected: place == index,
                  radius: 13,
                  builder: (context, hovered) => Center(
                    child: AnimatedDefaultTextStyle(
                      duration: Motion.quick,
                      style: DefaultTextStyle.of(context)
                          .style
                          .merge(Font.strong)
                          .copyWith(color: place == index || hovered ? Ice.text : Ice.muted, fontSize: 15),
                      child: Text(title, maxLines: 1, overflow: TextOverflow.ellipsis),
                    ),
                  ),
                ),
              ),
          ]),
        ]),
      );
}

/// Строка со значением справа или переходом.
class LinkRow extends StatelessWidget {
  const LinkRow({super.key, required this.glyph, required this.title, this.note, required this.onTap, this.trailing});

  final Glyph glyph;
  final String title;
  final String? note;
  final VoidCallback? onTap;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) => Pressable(
        onTap: onTap,
        label: note == null ? title : '$title. $note',
        scale: 0.985,
        builder: (context, hovered) => Padding(
          padding: const EdgeInsets.symmetric(vertical: 12),
          child: Row(children: [
            GlyphIcon(glyph, color: Ice.cyan),
            const SizedBox(width: 13),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(title, style: Font.strong),
                if (note != null) Padding(padding: const EdgeInsets.only(top: 2), child: Text(note!, style: Font.small)),
              ]),
            ),
            const SizedBox(width: 10),
            trailing ?? GlyphIcon(Glyph.chevron, size: 17, color: hovered ? Ice.text : Ice.muted),
          ]),
        ),
      );
}

class Divider extends StatelessWidget {
  const Divider({super.key});

  @override
  Widget build(BuildContext context) => const SizedBox(height: 1, width: double.infinity, child: ColoredBox(color: Ice.line));
}
