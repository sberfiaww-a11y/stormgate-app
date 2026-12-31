import 'dart:async';
import 'dart:io' show Platform;

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import 'l10n/strings.dart';
import 'state/controller.dart';
import 'ui/backdrop.dart';
import 'ui/controls.dart';
import 'ui/home_screen.dart';
import 'ui/login_screen.dart';
import 'ui/metel.dart';
import 'ui/overlay.dart';
import 'ui/theme.dart';

/// Корень приложения. Готовых наборов виджетов здесь нет: весь вид собран из собственных деталей,
/// поэтому он одинаков на Android и Windows и не меняется вместе с чужой библиотекой.
class StormGateApp extends StatefulWidget {
  const StormGateApp({super.key, required this.controller});

  final AppController controller;

  @override
  State<StormGateApp> createState() => _StormGateAppState();
}

class _StormGateAppState extends State<StormGateApp> {
  late final AppLifecycleListener _lifecycle;

  @override
  void initState() {
    super.initState();
    _lifecycle = AppLifecycleListener(
      onShow: () => widget.controller.setVisible(true),
      onHide: () => widget.controller.setVisible(false),
    );
  }

  @override
  void dispose() {
    _lifecycle.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => WidgetsApp(
        title: 'StormGate',
        color: Ice.night,
        debugShowCheckedModeBanner: false,
        textStyle: Font.base.copyWith(
          fontFamily: Platform.isWindows ? 'Segoe UI Variable Display' : null,
          fontFamilyFallback: Platform.isWindows ? const ['Segoe UI'] : null,
        ),
        pageRouteBuilder: <T>(RouteSettings settings, WidgetBuilder builder) => GlideRoute<T>(builder: builder, settings: settings),
        builder: (context, child) => AnnotatedRegion<SystemUiOverlayStyle>(
          value: const SystemUiOverlayStyle(
            statusBarColor: Color(0x00000000),
            statusBarIconBrightness: Brightness.light,
            statusBarBrightness: Brightness.dark,
            systemNavigationBarColor: Color(0x00000000),
            systemNavigationBarIconBrightness: Brightness.light,
            systemNavigationBarContrastEnforced: false,
          ),
          child: Backdrop(
            child: ListenableBuilder(
              listenable: widget.controller,
              builder: (context, inner) => Notices(
                controller: widget.controller,
                strings: Strings.of(widget.controller.language),
                child: inner!,
              ),
              child: child,
            ),
          ),
        ),
        home: Gate(controller: widget.controller),
      );
}

/// Первый экран зависит от входа: код или подключение.
class Gate extends StatefulWidget {
  const Gate({super.key, required this.controller});

  final AppController controller;

  @override
  State<Gate> createState() => _GateState();
}

class _GateState extends State<Gate> {
  bool _asking = false;

  @override
  void initState() {
    super.initState();
    widget.controller.addListener(_notice);
  }

  @override
  void dispose() {
    widget.controller.removeListener(_notice);
    super.dispose();
  }

  void _notice() {
    final controller = widget.controller;
    // Вход пропал, пока открыт другой экран: возвращаемся к коду.
    if (controller.booted && !controller.signedIn) Navigator.of(context).popUntil((route) => route.isFirst);
    if (controller.replacementCode != null && !_asking) unawaited(_replace());
  }

  Future<void> _replace() async {
    _asking = true;
    final controller = widget.controller, strings = Strings.of(controller.language);
    final agreed = await ask(context,
        title: strings.replaceTitle, text: strings.replaceText, yes: strings.replaceYes, no: strings.cancel);
    _asking = false;
    if (agreed) {
      await controller.replaceAccount();
    } else {
      controller.dropReplacement();
    }
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: widget.controller,
        builder: (context, _) {
          final controller = widget.controller;
          return AnimatedSwitcher(
            duration: Motion.calm,
            switchInCurve: Motion.ease,
            switchOutCurve: Curves.easeIn,
            child: !controller.booted
                ? const Center(key: ValueKey('boot'), child: MetelBadge(size: 104))
                : controller.signedIn
                    ? HomeScreen(key: const ValueKey('home'), controller: controller)
                    : LoginScreen(key: const ValueKey('login'), controller: controller, strings: Strings.of(controller.language)),
          );
        },
      );
}

/// Приложение не смогло открыться: система не ответила. Пустой экран хуже понятного сообщения.
class BrokenStart extends StatelessWidget {
  const BrokenStart({super.key, required this.onRetry});

  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) => WidgetsApp(
        color: Ice.night,
        textStyle: Font.base,
        debugShowCheckedModeBanner: false,
        builder: (context, _) => ColoredBox(
          color: Ice.night,
          child: Center(
            child: Padding(
              padding: const EdgeInsets.all(28),
              child: Column(mainAxisSize: MainAxisSize.min, children: [
                const MetelBadge(size: 84),
                const SizedBox(height: 22),
                const Text('Не удалось открыть приложение.\nCould not start the app.', textAlign: TextAlign.center, style: Font.note),
                const SizedBox(height: 20),
                IceButton(text: 'Повторить · Retry', onTap: onRetry),
              ]),
            ),
          ),
        ),
      );
}
