import 'dart:async';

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
  final GlobalKey<NavigatorState> _navigator = GlobalKey();
  late final AppLifecycleListener _lifecycle;

  /// Причину сбоя соединения главный экран уже называет словами под воротами.
  bool _told(Notice notice) => notice.code == widget.controller.linkProblem && !(_navigator.currentState?.canPop() ?? false);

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
        color: Ice.night.onSurface(context),
        debugShowCheckedModeBanner: false,
        navigatorKey: _navigator,
        textStyle: Font.base.onSurface(context),
        pageRouteBuilder: <T>(RouteSettings settings, WidgetBuilder builder) => GlideRoute<T>(builder: builder, settings: settings),
        builder: (context, child) => AnnotatedRegion<SystemUiOverlayStyle>(
          value: SystemUiOverlayStyle(
            statusBarColor: const Color(0x00000000),
            statusBarIconBrightness: lightAppearance(context) ? Brightness.dark : Brightness.light,
            statusBarBrightness: lightAppearance(context) ? Brightness.light : Brightness.dark,
            systemNavigationBarColor: const Color(0x00000000),
            systemNavigationBarIconBrightness: lightAppearance(context) ? Brightness.dark : Brightness.light,
            systemNavigationBarContrastEnforced: false,
          ),
          child: Backdrop(
            child: ListenableBuilder(
              listenable: widget.controller,
              builder: (context, inner) => Notices(
                controller: widget.controller,
                strings: Strings.of(widget.controller.language),
                told: _told,
                child: inner!,
              ),
              child: child,
            ),
          ),
        ),
        home: Entrance(controller: widget.controller),
      );
}

/// Первый экран зависит от входа: код или подключение. Принятый код сначала раскрывает ворота, потом ведёт на главную.
class Entrance extends StatefulWidget {
  const Entrance({super.key, required this.controller});

  final AppController controller;

  @override
  State<Entrance> createState() => _EntranceState();
}

class _EntranceState extends State<Entrance> {
  bool _asking = false;

  /// Клиент уже за воротами. Пока идёт приветствие, вход выполнен, но экран ещё прежний.
  late bool _inside = widget.controller.signedIn;
  Timer? _passing;

  @override
  void initState() {
    super.initState();
    widget.controller.addListener(_notice);
  }

  @override
  void dispose() {
    _passing?.cancel();
    widget.controller.removeListener(_notice);
    super.dispose();
  }

  void _notice() {
    final controller = widget.controller;
    _pass(controller);
    // Вход пропал, пока открыт другой экран: возвращаемся к коду.
    if (controller.booted && !controller.signedIn) Navigator.of(context).popUntil((route) => route.isFirst);
    if (controller.replacementCode != null && !_asking) unawaited(_replace());
  }

  void _pass(AppController controller) {
    if (!controller.signedIn) {
      _passing?.cancel();
      _passing = null;
      _inside = false;
    } else if (!_inside && _passing == null) {
      // Сохранённый вход и выключенное движение ведут на главную сразу.
      if (!controller.booted || Motion.reduced(context)) {
        _inside = true;
      } else {
        _passing = Timer(Motion.gateOpen, () {
          _passing = null;
          if (mounted) setState(() => _inside = true);
        });
      }
    }
  }

  Future<void> _replace() async {
    _asking = true;
    final controller = widget.controller, strings = Strings.of(controller.language);
    final agreed = await ask(context, title: strings.replaceTitle, text: strings.replaceText, yes: strings.replaceYes, no: strings.cancel);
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
        duration: Motion.of(context, Motion.calm),
        switchInCurve: Motion.ease,
        switchOutCurve: Curves.easeIn,
        child: !controller.booted
            ? const Center(key: ValueKey('boot'), child: MetelBadge(size: 96))
            : controller.signedIn && _inside
            ? HomeScreen(key: const ValueKey('home'), controller: controller)
            : LoginScreen(
                key: const ValueKey('login'),
                controller: controller,
                strings: Strings.of(controller.language),
                entered: controller.signedIn,
              ),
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
        color: Ice.night.onSurface(context),
        textStyle: Font.base.onSurface(context),
        debugShowCheckedModeBanner: false,
        builder: (context, _) => ColoredBox(
          color: Ice.night.onSurface(context),
          child: Center(
            child: Padding(
              padding: const EdgeInsets.all(28),
              child: Column(mainAxisSize: MainAxisSize.min, children: [
                const MetelBadge(size: 84),
                const SizedBox(height: 22),
                Text(
                  'Не удалось открыть приложение.\nCould not start the app.',
                  textAlign: TextAlign.center,
                  style: Font.note.onSurface(context),
                ),
                const SizedBox(height: 20),
                IceButton(text: 'Повторить · Retry', onTap: onRetry),
              ]),
            ),
          ),
        ),
      );
}
