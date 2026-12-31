import 'dart:async';

import 'package:flutter/widgets.dart';

import '../l10n/strings.dart';
import '../state/controller.dart';
import 'controls.dart';
import 'theme.dart';

/// Движение по кривой без подписок: такие объекты можно создавать в каждом кадре, и после них ничего не остаётся.
Animation<Offset> _slide(Animation<double> along, Offset from, Offset to, Curve curve) =>
    along.drive(Tween<Offset>(begin: from, end: to).chain(CurveTween(curve: curve)));

/// Переход между экранами: новый мягко въезжает справа, прежний чуть отступает.
class GlideRoute<T> extends PageRouteBuilder<T> {
  GlideRoute({required WidgetBuilder builder, super.settings})
      : super(
          transitionDuration: Motion.calm,
          reverseTransitionDuration: const Duration(milliseconds: 300),
          pageBuilder: (context, animation, secondary) => builder(context),
          transitionsBuilder: (context, animation, secondary, child) {
            if (Motion.reduced(context)) return child;
            return FadeTransition(
              opacity: secondary.drive(Tween<double>(begin: 1, end: 0).chain(CurveTween(curve: Motion.ease))),
              child: SlideTransition(
                position: _slide(secondary, Offset.zero, const Offset(-0.06, 0), Motion.ease),
                child: FadeTransition(
                  opacity: animation.drive(CurveTween(curve: Motion.ease)),
                  child: SlideTransition(
                    position: _slide(animation, const Offset(0.09, 0), Offset.zero, Motion.ease),
                    child: child,
                  ),
                ),
              ),
            );
          },
        );
}

/// Шторка с вопросом. `true`: клиент согласился.
Future<bool> ask(
  BuildContext context, {
  required String title,
  required String text,
  required String yes,
  required String no,
  bool danger = false,
}) async {
  final answer = await Navigator.of(context).push<bool>(PageRouteBuilder<bool>(
    opaque: false,
    barrierDismissible: true,
    barrierColor: const Color(0xA6020408),
    barrierLabel: no,
    transitionDuration: Motion.calm,
    reverseTransitionDuration: Motion.quick,
    pageBuilder: (context, animation, secondary) => Align(
      alignment: Alignment.bottomCenter,
      child: SafeArea(
        minimum: const EdgeInsets.all(14),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 460),
          child: Glass(
            night: true,
            radius: 28,
            padding: const EdgeInsets.fromLTRB(20, 22, 20, 20),
            child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Semantics(header: true, child: Text(title, style: Font.title.copyWith(fontSize: 21))),
              const SizedBox(height: 8),
              Text(text, style: Font.note.copyWith(fontSize: 15)),
              const SizedBox(height: 20),
              IceButton(text: yes, look: danger ? ButtonLook.danger : ButtonLook.pearl, onTap: () => Navigator.of(context).pop(true)),
              const SizedBox(height: 10),
              IceButton(text: no, onTap: () => Navigator.of(context).pop(false)),
            ]),
          ),
        ),
      ),
    ),
    transitionsBuilder: (context, animation, secondary, child) => Motion.reduced(context)
        ? child
        : FadeTransition(
            opacity: animation,
            child: SlideTransition(
              position: _slide(animation, const Offset(0, 0.25), Offset.zero, Motion.glide),
              child: child,
            ),
          ),
  ));
  return answer ?? false;
}

/// Короткие сообщения внизу экрана.
class Notices extends StatefulWidget {
  const Notices({super.key, required this.controller, required this.strings, required this.child});

  final AppController controller;
  final Strings strings;
  final Widget child;

  @override
  State<Notices> createState() => _NoticesState();
}

class _NoticesState extends State<Notices> {
  Notice? _shown;
  bool _visible = false;
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    widget.controller.notice.addListener(_receive);
  }

  void _receive() {
    final notice = widget.controller.notice.value;
    if (notice == null || !mounted) return;
    _timer?.cancel();
    _timer = Timer(Duration(milliseconds: notice.bad ? 4600 : 2800), () {
      if (mounted) setState(() => _visible = false);
    });
    setState(() {
      _shown = notice;
      _visible = true;
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    widget.controller.notice.removeListener(_receive);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final notice = _shown;
    return Stack(fit: StackFit.expand, children: [
      widget.child,
      if (notice != null)
        IgnorePointer(
          child: SafeArea(
            minimum: const EdgeInsets.all(18),
            child: Align(
              alignment: Alignment.bottomCenter,
              child: AnimatedSlide(
                offset: Offset(0, _visible ? 0 : 0.6),
                duration: Motion.calm,
                curve: Motion.glide,
                child: AnimatedOpacity(
                  opacity: _visible ? 1 : 0,
                  duration: Motion.quick,
                  child: Semantics(
                    liveRegion: true,
                    child: Container(
                      constraints: const BoxConstraints(maxWidth: 440),
                      padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 13),
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(16),
                        color: const Color(0xFF111927),
                        border: Border.all(color: const Color(0x29DCECFF)),
                        boxShadow: const [BoxShadow(color: Color(0x66000000), blurRadius: 44, offset: Offset(0, 18))],
                      ),
                      child: Row(mainAxisSize: MainAxisSize.min, children: [
                        StateDot(color: notice.bad ? Ice.bad : Ice.ok),
                        const SizedBox(width: 12),
                        Flexible(child: Text(widget.strings.notices[notice.code] ?? '', style: Font.strong.copyWith(fontSize: 15))),
                      ]),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
    ]);
  }
}
