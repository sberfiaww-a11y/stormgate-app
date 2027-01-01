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
        reverseTransitionDuration: Motion.quick,
        pageBuilder: (context, animation, secondary) => builder(context),
        transitionsBuilder: (context, animation, secondary, child) {
          if (Motion.reduced(context)) return child;
          return FadeTransition(
            opacity: secondary.drive(Tween<double>(begin: 1, end: 0).chain(CurveTween(curve: Motion.ease))),
            child: SlideTransition(
              position: _slide(secondary, Offset.zero, const Offset(-0.04, 0), Motion.ease),
              child: FadeTransition(
                opacity: animation.drive(CurveTween(curve: Motion.ease)),
                child: SlideTransition(
                  position: _slide(animation, const Offset(0.06, 0), Offset.zero, Motion.ease),
                  child: child,
                ),
              ),
            ),
          );
        },
      );
}

/// Вопрос, который нельзя пропустить: на телефоне внизу, под большим пальцем, в широком окне посередине.
/// `true`: клиент согласился.
Future<bool> ask(
  BuildContext context, {
  required String title,
  required String text,
  required String yes,
  required String no,
  bool danger = false,
}) async {
  final answer = await Navigator.of(context).push<bool>(
    PageRouteBuilder<bool>(
      opaque: false,
      barrierDismissible: true,
      barrierColor: lightAppearance(context) ? const Color(0x6B0A1524) : const Color(0xB3020408),
      barrierLabel: no,
      transitionDuration: Motion.calm,
      reverseTransitionDuration: Motion.quick,
      pageBuilder: (context, animation, secondary) => Align(
        alignment: MediaQuery.sizeOf(context).width >= 700 ? Alignment.center : Alignment.bottomCenter,
        child: SafeArea(
          minimum: const EdgeInsets.all(12),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 440),
            child: Panel(
              radius: 30,
              padding: const EdgeInsets.fromLTRB(24, 26, 24, 24),
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Semantics(header: true, child: Text(title, style: Font.display.copyWith(fontSize: 24))),
                    const SizedBox(height: 10),
                    Text(text, style: Font.note.onSurface(context)),
                    const SizedBox(height: 24),
                    IceButton(text: yes, look: danger ? ButtonLook.danger : ButtonLook.pearl, onTap: () => Navigator.of(context).pop(true)),
                    const SizedBox(height: 10),
                    IceButton(text: no, onTap: () => Navigator.of(context).pop(false)),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
      transitionsBuilder: (context, animation, secondary, child) => Motion.reduced(context)
          ? child
          : FadeTransition(
              opacity: animation,
              child: SlideTransition(position: _slide(animation, const Offset(0, 0.08), Offset.zero, Motion.ease), child: child),
            ),
    ),
  );
  return answer ?? false;
}

/// Короткие сообщения внизу экрана. Подложка тёмная в обеих темах: она отделяет слова от любого содержимого под ними.
class Notices extends StatefulWidget {
  const Notices({super.key, required this.controller, required this.strings, required this.child, this.told});

  final AppController controller;
  final Strings strings;
  final Widget child;

  /// Сказано ли то же самое на самом экране. Повторять причину сбоя в сообщении тогда незачем.
  final bool Function(Notice notice)? told;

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
    if (notice == null || !mounted || (widget.told?.call(notice) ?? false)) return;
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
    final notice = _shown, day = lightAppearance(context);
    return Stack(
      fit: StackFit.expand,
      children: [
        widget.child,
        if (notice != null)
          IgnorePointer(
            child: SafeArea(
              minimum: const EdgeInsets.all(16),
              child: Align(
                alignment: Alignment.bottomCenter,
                child: AnimatedSlide(
                  offset: Offset(0, _visible ? 0 : 0.4),
                  duration: Motion.of(context, Motion.calm),
                  curve: Motion.ease,
                  child: AnimatedOpacity(
                    opacity: _visible ? 1 : 0,
                    duration: Motion.of(context, Motion.quick),
                    child: Semantics(
                      liveRegion: true,
                      child: Container(
                        constraints: const BoxConstraints(maxWidth: 440),
                        padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 15),
                        decoration: BoxDecoration(
                          borderRadius: BorderRadius.circular(18),
                          color: day ? Ice.pearl.inDaylight : Ice.toneHigh,
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            DecoratedBox(
                              decoration: BoxDecoration(shape: BoxShape.circle, color: notice.bad ? Ice.bad : Ice.ok),
                              child: const SizedBox.square(dimension: 7),
                            ),
                            const SizedBox(width: 13),
                            Flexible(
                              child: Text(
                                widget.strings.notices[notice.code] ?? '',
                                style: Font.strong.copyWith(fontSize: 15, color: Ice.text),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
      ],
    );
  }
}
