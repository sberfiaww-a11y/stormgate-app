import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import 'glyphs.dart';
import 'theme.dart';

/// Основа всех нажатий: отклик под пальцем, наведение, видимый фокус с клавиатуры, Enter и пробел, подпись для чтения вслух.
class Pressable extends StatefulWidget {
  const Pressable({
    super.key,
    required this.onTap,
    required this.builder,
    this.label,
    this.hint,
    this.selected,
    this.toggled,
    this.expanded,
    this.radius = 16,
    this.scale = 0.98,
    this.haptic = true,
    this.onTouch,
  });

  /// `null`: нажать нельзя.
  final VoidCallback? onTap;
  final Widget Function(BuildContext context, bool hovered) builder;
  final String? label;

  /// Пояснение к подписи: его читают вслух после названия.
  final String? hint;
  final bool? selected;
  final bool? toggled;
  final bool? expanded;
  final double radius;
  final double scale;
  final bool haptic;

  /// Наведение и палец на кнопке: (наведён, нажат). Ворота отвечают на это щелью света.
  final void Function({required bool hovered, required bool pressed})? onTouch;

  @override
  State<Pressable> createState() => _PressableState();
}

class _PressableState extends State<Pressable> {
  bool _pressed = false;
  bool _hovered = false;
  bool _focused = false;

  void _press(bool pressed) {
    if (_pressed == pressed || !mounted) return;
    setState(() => _pressed = pressed);
    widget.onTouch?.call(hovered: _hovered, pressed: _pressed);
  }

  void _hover(bool hovered) {
    if (_hovered == hovered || !mounted) return;
    setState(() => _hovered = hovered);
    widget.onTouch?.call(hovered: _hovered, pressed: _pressed);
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
      expanded: widget.expanded,
      label: widget.label,
      hint: widget.hint,
      excludeSemantics: widget.label != null,
      onTap: enabled ? _tap : null,
      child: FocusableActionDetector(
        enabled: enabled,
        mouseCursor: enabled ? SystemMouseCursors.click : MouseCursor.defer,
        actions: {
          ActivateIntent: CallbackAction<ActivateIntent>(
            onInvoke: (_) {
              _tap();
              return null;
            },
          ),
        },
        onShowHoverHighlight: _hover,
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
            curve: Curves.easeOut,
            child: CustomPaint(
              foregroundPainter: _focused ? FocusRing(Ice.accent.onSurface(context), widget.radius) : null,
              child: widget.builder(context, _hovered && enabled),
            ),
          ),
        ),
      ),
    );
  }
}

/// Кольцо фокуса чуть снаружи элемента: оно видно и на светлой, и на тёмной кнопке.
class FocusRing extends CustomPainter {
  const FocusRing(this.color, this.radius);

  final Color color;
  final double radius;

  @override
  void paint(Canvas canvas, Size size) => canvas.drawRRect(
    RRect.fromRectAndRadius((Offset.zero & size).inflate(3), Radius.circular(radius + 3)),
    Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2
      ..color = color,
  );

  @override
  bool shouldRepaint(FocusRing old) => old.color != color || old.radius != radius;
}

/// Жемчуг ведёт к главному действию, тон спокоен, тихая кнопка видна только при наведении.
enum ButtonLook { pearl, tone, quiet, danger }

class IceButton extends StatelessWidget {
  const IceButton({
    super.key,
    required this.text,
    required this.onTap,
    this.label,
    this.glyph,
    this.look = ButtonLook.tone,
    this.busy = false,
    this.compact = false,
    this.haptic = true,
    this.onTouch,
  });

  final String text;
  final VoidCallback? onTap;

  /// Подпись для чтения вслух, если надпись на кнопке сокращена.
  final String? label;
  final Glyph? glyph;
  final ButtonLook look;
  final bool busy;
  final bool compact;
  final bool haptic;
  final void Function({required bool hovered, required bool pressed})? onTouch;

  @override
  Widget build(BuildContext context) {
    final radius = compact ? 14.0 : 17.0;
    final ink = switch (look) {
      ButtonLook.pearl => Ice.onPearl,
      ButtonLook.danger => Ice.bad,
      ButtonLook.tone || ButtonLook.quiet => Ice.text,
    }.onSurface(context);
    return Pressable(
      onTap: busy ? null : onTap,
      label: label ?? text,
      radius: radius,
      haptic: haptic,
      onTouch: onTouch,
      builder: (context, hovered) => AnimatedOpacity(
        opacity: onTap == null ? 0.45 : 1,
        duration: Motion.of(context, Motion.quick),
        child: AnimatedContainer(
          duration: Motion.of(context, Motion.quick),
          curve: Motion.ease,
          constraints: BoxConstraints(minHeight: compact ? 44 : 56),
          padding: EdgeInsets.symmetric(horizontal: compact ? 15 : 20, vertical: compact ? 8 : 12),
          alignment: compact ? null : Alignment.center,
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(radius),
            color: switch (look) {
              ButtonLook.pearl => hovered ? Ice.pearlHigh : Ice.pearl,
              ButtonLook.tone => hovered ? Ice.toneHigh : Ice.tone,
              ButtonLook.quiet => hovered ? Ice.raise : Ice.none,
              ButtonLook.danger => Ice.badTone,
            }.onSurface(context),
          ),
          child: Row(
            mainAxisSize: compact ? MainAxisSize.min : MainAxisSize.max,
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              if (busy) ...[
                Spinner(color: ink),
                const SizedBox(width: 11),
              ] else if (glyph != null) ...[
                GlyphIcon(glyph!, size: compact ? 17 : 19, color: look == ButtonLook.pearl || look == ButtonLook.danger ? ink : Ice.accent),
                SizedBox(width: compact ? 8 : 10),
              ],
              Flexible(
                child: Text(
                  text,
                  textAlign: TextAlign.center,
                  style: Font.button.copyWith(color: ink, fontSize: compact ? 14.5 : null),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Кнопка только из иконки: назад, профиль, поддержка.
class GlyphButton extends StatelessWidget {
  const GlyphButton({super.key, required this.glyph, required this.label, required this.onTap, this.color = Ice.text});

  final Glyph glyph;
  final String label;
  final VoidCallback? onTap;
  final Color color;

  @override
  Widget build(BuildContext context) => Pressable(
    onTap: onTap,
    label: label,
    radius: 15,
    scale: 0.94,
    builder: (context, hovered) => AnimatedContainer(
      duration: Motion.of(context, Motion.quick),
      width: 46,
      height: 46,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(15),
        color: (hovered ? Ice.raise : Ice.none).onSurface(context),
      ),
      child: GlyphIcon(glyph, size: 22, color: color),
    ),
  );
}

/// Ожидание: свет проходит по короткому ряду ламелей. Живёт только вместе с настоящим запросом.
class Spinner extends StatefulWidget {
  const Spinner({super.key, this.color = Ice.text});

  final Color color;

  @override
  State<Spinner> createState() => _SpinnerState();
}

class _SpinnerState extends State<Spinner> with SingleTickerProviderStateMixin {
  late final AnimationController _turn = AnimationController(vsync: this, duration: const Duration(milliseconds: 1100));

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final moving = !Motion.reduced(context) && TickerMode.valuesOf(context).enabled;
    if (moving && !_turn.isAnimating) unawaited(_turn.repeat());
    if (!moving && _turn.isAnimating) _turn.stop();
  }

  @override
  void dispose() {
    _turn.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => RepaintBoundary(
    child: CustomPaint(size: const Size(20, 16), painter: _WaitPainter(_turn, widget.color.onSurface(context))),
  );
}

class _WaitPainter extends CustomPainter {
  _WaitPainter(this.turn, this.color) : super(repaint: turn);

  final Animation<double> turn;
  final Color color;

  static const int _count = 5;

  @override
  void paint(Canvas canvas, Size size) {
    const width = 2.0;
    final step = (size.width - width) / (_count - 1);
    // Свет ходит туда и обратно, как за створками ворот.
    final at = (0.5 - 0.5 * math.cos(turn.value * 2 * math.pi)) * (_count - 1);
    for (var i = 0; i < _count; i++) {
      final near = math.exp(-math.pow(i - at, 2) / 0.9);
      canvas.drawRRect(
        RRect.fromRectAndRadius(Rect.fromLTWH(i * step, 0, width, size.height), const Radius.circular(1)),
        Paint()..color = color.withValues(alpha: color.a * (0.28 + 0.72 * near)),
      );
    }
  }

  @override
  bool shouldRepaint(_WaitPainter old) => old.color != color;
}

/// Ряд ламелей показывает всё счётное: места устройств, дни, задержку. Светлые заняты, тёмные свободны.
class Slats extends StatelessWidget {
  const Slats({super.key, required this.filled, required this.total, this.color = Ice.accent, this.height = 16, this.width = 3, this.gap = 3});

  final int filled;
  final int total;
  final Color color;
  final double height;
  final double width;
  final double gap;

  @override
  Widget build(BuildContext context) {
    final count = total.clamp(1, 24), scale = glyphScale(context);
    return CustomPaint(
      size: Size(count * (width + gap) - gap, height) * scale,
      painter: _SlatsPainter(
        filled: filled.clamp(0, count),
        count: count,
        on: color.onSurface(context),
        off: Ice.text.onSurface(context).withValues(alpha: lightAppearance(context) ? 0.17 : 0.2),
        width: width * scale,
        gap: gap * scale,
      ),
    );
  }
}

class _SlatsPainter extends CustomPainter {
  const _SlatsPainter({
    required this.filled,
    required this.count,
    required this.on,
    required this.off,
    required this.width,
    required this.gap,
  });

  final int filled, count;
  final Color on, off;
  final double width, gap;

  @override
  void paint(Canvas canvas, Size size) {
    for (var i = 0; i < count; i++) {
      canvas.drawRRect(
        RRect.fromRectAndRadius(Rect.fromLTWH(i * (width + gap), 0, width, size.height), Radius.circular(width / 2)),
        Paint()..color = i < filled ? on : off,
      );
    }
  }

  @override
  bool shouldRepaint(_SlatsPainter old) =>
      old.filled != filled || old.count != count || old.on != on || old.off != off || old.width != width || old.gap != gap;
}

/// Поверхность: один ровный тон и крупное скругление. Карточка внутри карточки не нужна никогда.
class Panel extends StatelessWidget {
  const Panel({super.key, required this.child, this.padding = const EdgeInsets.all(20), this.radius = 26, this.color = Ice.glass});

  final Widget child;
  final EdgeInsets padding;
  final double radius;
  final Color color;

  @override
  Widget build(BuildContext context) => DecoratedBox(
    decoration: BoxDecoration(borderRadius: BorderRadius.circular(radius), color: color.onSurface(context)),
    child: Padding(padding: padding, child: child),
  );
}

/// Точка состояния. Она неподвижна и всегда стоит рядом со словом.
class StateDot extends StatelessWidget {
  const StateDot({super.key, required this.color, this.size = 7});

  final Color color;
  final double size;

  @override
  Widget build(BuildContext context) => DecoratedBox(
    decoration: BoxDecoration(shape: BoxShape.circle, color: color.onSurface(context)),
    child: SizedBox.square(dimension: size),
  );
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
      padding: const EdgeInsets.symmetric(vertical: 13),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(title, style: Font.strong),
                const SizedBox(height: 2),
                Text(note, style: Font.small.onSurface(context)),
              ],
            ),
          ),
          const SizedBox(width: 16),
          _Switch(value: value),
        ],
      ),
    ),
  );
}

class _Switch extends StatelessWidget {
  const _Switch({required this.value});

  final bool value;

  @override
  Widget build(BuildContext context) => AnimatedContainer(
    duration: Motion.of(context, Motion.quick),
    curve: Motion.ease,
    width: 48,
    height: 28,
    padding: const EdgeInsets.all(4),
    decoration: BoxDecoration(borderRadius: BorderRadius.circular(14), color: (value ? Ice.accent : Ice.raise).onSurface(context)),
    child: AnimatedAlign(
      duration: Motion.of(context, Motion.quick),
      curve: Motion.ease,
      alignment: value ? Alignment.centerRight : Alignment.centerLeft,
      child: AnimatedContainer(
        duration: Motion.of(context, Motion.quick),
        width: 20,
        height: 20,
        decoration: BoxDecoration(shape: BoxShape.circle, color: (value ? Ice.onPearl : Ice.dim).onSurface(context)),
      ),
    ),
  );
}

/// Выбор одного из нескольких: светлая створка переходит к выбранной подписи.
class Segments extends StatelessWidget {
  const Segments({super.key, required this.titles, required this.index, required this.onChanged});

  final List<String> titles;
  final int index;
  final ValueChanged<int> onChanged;

  @override
  Widget build(BuildContext context) => Container(
    height: MediaQuery.textScalerOf(context).scale(15) > 20 ? MediaQuery.textScalerOf(context).scale(40) + 14 : 52,
    padding: const EdgeInsets.all(4),
    decoration: BoxDecoration(borderRadius: BorderRadius.circular(17), color: Ice.well.onSurface(context)),
    child: Stack(
      children: [
        AnimatedAlign(
          duration: Motion.of(context, Motion.quick),
          curve: Motion.ease,
          alignment: Alignment(titles.length < 2 ? 0 : -1 + 2 * index / (titles.length - 1), 0),
          child: FractionallySizedBox(
            widthFactor: 1 / titles.length,
            heightFactor: 1,
            child: DecoratedBox(
              decoration: BoxDecoration(borderRadius: BorderRadius.circular(13), color: Ice.raise.onSurface(context)),
            ),
          ),
        ),
        Row(
          children: [
            for (final (place, title) in titles.indexed)
              Expanded(
                child: Pressable(
                  onTap: () => onChanged(place),
                  label: title,
                  selected: place == index,
                  radius: 13,
                  builder: (context, hovered) => Center(
                    child: AnimatedDefaultTextStyle(
                      duration: Motion.of(context, Motion.quick),
                      style: DefaultTextStyle.of(context).style
                          .merge(Font.strong)
                          .copyWith(fontSize: 15, color: (place == index || hovered ? Ice.text : Ice.muted).onSurface(context)),
                      child: Text(title, textAlign: TextAlign.center, maxLines: 2, overflow: TextOverflow.ellipsis),
                    ),
                  ),
                ),
              ),
          ],
        ),
      ],
    ),
  );
}

/// Строка с переходом: иконка, название, пояснение.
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
    builder: (context, hovered) => ConstrainedBox(
      constraints: const BoxConstraints(minHeight: 52),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 9),
        child: Row(
          children: [
            GlyphIcon(glyph, color: Ice.accent),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(title, style: Font.strong),
                  if (note != null) Padding(padding: const EdgeInsets.only(top: 1), child: Text(note!, style: Font.small.onSurface(context))),
                ],
              ),
            ),
            const SizedBox(width: 10),
            trailing ?? GlyphIcon(Glyph.chevron, size: 16, color: hovered ? Ice.text : Ice.dim),
          ],
        ),
      ),
    ),
  );
}

/// Короткий текст, строки которого близки по длине: в конце не остаётся одинокого слова.
class BalancedText extends StatelessWidget {
  const BalancedText(this.text, {super.key, required this.style, this.align = TextAlign.center});

  final String text;
  final TextStyle style;
  final TextAlign align;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, room) {
      final painter = TextPainter(
        text: TextSpan(text: text, style: DefaultTextStyle.of(context).style.merge(style)),
        textDirection: Directionality.of(context),
        textScaler: MediaQuery.textScalerOf(context),
        textAlign: align,
      )..layout(maxWidth: room.maxWidth);
      final lines = painter.computeLineMetrics().length;
      var width = room.maxWidth;
      if (lines > 1 && lines < 5 && width.isFinite) {
        // Ищем самую узкую ширину, при которой строк не становится больше.
        var low = width / 2, high = width;
        for (var i = 0; i < 7; i++) {
          final middle = (low + high) / 2;
          painter.layout(maxWidth: middle);
          painter.computeLineMetrics().length > lines ? low = middle : high = middle;
        }
        width = high.ceilToDouble();
      }
      painter.dispose();
      return ConstrainedBox(
        constraints: BoxConstraints(maxWidth: width),
        child: Text(text, textAlign: align, style: style),
      );
    },
  );
}

class Divider extends StatelessWidget {
  const Divider({super.key});

  @override
  Widget build(BuildContext context) => SizedBox(height: 1, width: double.infinity, child: ColoredBox(color: Ice.line.onSurface(context)));
}
