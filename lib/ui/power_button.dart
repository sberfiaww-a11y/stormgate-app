import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import '../core/core_api.dart';
import '../platform/engine.dart';
import 'controls.dart';
import 'gate.dart';
import 'theme.dart';

/// Ворота и есть кнопка подключения.
///
/// Нажать можно и на сами створки, и на кнопку под ними: это одно действие. Подпись, фокус, Enter и пробел принадлежат
/// кнопке, поэтому для чтения вслух и клавиатуры управление здесь одно. Где стоит сцена, а где кнопка, решает [builder].
class PowerButton extends StatefulWidget {
  const PowerButton({
    super.key,
    required this.state,
    required this.label,
    required this.onTap,
    required this.stopAction,
    required this.frame,
    required this.builder,
    this.reconnecting = false,
    this.problem = false,
    this.verified = false,
    this.unavailable = false,
    this.dormant = false,
    this.look,
    this.traffic,
  });

  final LinkState state;

  /// Что произойдёт при нажатии.
  final String label;

  /// `null`: сейчас нажать нельзя.
  final VoidCallback? onTap;
  final bool stopAction;
  final GateFrame frame;
  final Widget Function(BuildContext context, Widget gate, Widget action) builder;
  final bool reconnecting, problem, verified, unavailable;

  /// Доступ закончился: щель едва светится, пока подписку не продлят.
  final bool dormant;

  /// По умолчанию жемчужной становится кнопка, которая ведёт вперёд: «Подключить» и «Повторить».
  final ButtonLook? look;
  final ValueListenable<Traffic>? traffic;

  GatePose get pose => dormant && state == LinkState.off
      ? GatePose.dormant
      : GatePose.of(state, reconnecting: reconnecting, problem: problem, verified: verified, unavailable: unavailable);

  @override
  State<PowerButton> createState() => _PowerButtonState();
}

class _PowerButtonState extends State<PowerButton> with SingleTickerProviderStateMixin {
  /// Палец или указатель на воротах: щель становится ярче сразу, ещё до ответа движка.
  late final AnimationController _touch = AnimationController(vsync: this, duration: Motion.release);
  bool _over = false;
  bool _pressed = false;

  @override
  void didUpdateWidget(PowerButton old) {
    super.didUpdateWidget(old);
    if (!old.verified && widget.verified && widget.state == LinkState.on) unawaited(HapticFeedback.mediumImpact());
    if (old.stopAction != widget.stopAction || (old.onTap != null && widget.onTap == null)) {
      _lean(over: false, pressed: false);
    }
  }

  void _lean({bool? over, bool? pressed}) {
    _over = over ?? _over;
    _pressed = pressed ?? _pressed;
    final target = widget.onTap == null
        ? 0.0
        : _pressed
        ? 1.0
        : _over
        ? 0.45
        : 0.0;
    if (Motion.reduced(context)) {
      _touch.value = target;
    } else if (_touch.value != target) {
      unawaited(_touch.animateTo(target, curve: Curves.easeOut));
    }
  }

  void _tap() {
    unawaited(HapticFeedback.heavyImpact());
    widget.onTap?.call();
  }

  @override
  void dispose() {
    _touch.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final enabled = widget.onTap != null;
    final gate = SizedBox.fromSize(
      size: widget.frame.size,
      child: Stack(
        children: [
          GateScene(frame: widget.frame, pose: widget.pose, touch: _touch, traffic: widget.traffic),
          Positioned.fromRect(
            rect: widget.frame.touch,
            child: MouseRegion(
              cursor: enabled ? SystemMouseCursors.click : MouseCursor.defer,
              onEnter: (_) => _lean(over: true),
              onExit: (_) => _lean(over: false),
              child: GestureDetector(
                // A native state change must cancel a gesture aimed at the old action.
                key: ValueKey(widget.stopAction),
                behavior: HitTestBehavior.opaque,
                excludeFromSemantics: true,
                onTapDown: enabled ? (_) => _lean(pressed: true) : null,
                onTapUp: enabled ? (_) => _lean(pressed: false) : null,
                onTapCancel: enabled ? () => _lean(pressed: false) : null,
                onTap: enabled ? _tap : null,
              ),
            ),
          ),
        ],
      ),
    );
    final forward = widget.state == LinkState.off;
    final action = IceButton(
      key: ValueKey(widget.stopAction),
      text: widget.label,
      look: widget.look ?? (forward ? ButtonLook.pearl : ButtonLook.tone),
      haptic: false,
      onTap: enabled ? _tap : null,
      onTouch: ({required hovered, required pressed}) => _lean(over: hovered, pressed: pressed),
    );
    return widget.builder(context, gate, action);
  }
}
