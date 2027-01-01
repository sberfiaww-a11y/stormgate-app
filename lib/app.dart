import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import 'core/settings.dart';
import 'l10n/strings.dart';
import 'state/controller.dart';
import 'ui/backdrop.dart';
import 'ui/home_screen.dart';
import 'ui/login_screen.dart';
import 'ui/startup_screen.dart';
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
    _lifecycle = AppLifecycleListener(onShow: () => widget.controller.setVisible(true), onHide: () => widget.controller.setVisible(false));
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
    builder: (context, child) => ListenableBuilder(
      listenable: widget.controller,
      child: child,
      builder: (context, inner) {
        final media = MediaQuery.of(context);
        final brightness = switch (widget.controller.settings.appearance) {
          AppearanceMode.system => media.platformBrightness,
          AppearanceMode.day => Brightness.light,
          AppearanceMode.night => Brightness.dark,
        };
        return MediaQuery(
          data: media.copyWith(platformBrightness: brightness),
          child: Builder(
            builder: (context) => DefaultTextStyle(
              style: Font.base.onSurface(context),
              child: AnnotatedRegion<SystemUiOverlayStyle>(
                value: SystemUiOverlayStyle(
                  statusBarColor: const Color(0x00000000),
                  statusBarIconBrightness: brightness == Brightness.light ? Brightness.dark : Brightness.light,
                  statusBarBrightness: brightness,
                  systemNavigationBarColor: const Color(0x00000000),
                  systemNavigationBarIconBrightness: brightness == Brightness.light ? Brightness.dark : Brightness.light,
                  systemNavigationBarContrastEnforced: false,
                ),
                child: Backdrop(
                  child: Notices(
                    controller: widget.controller,
                    strings: Strings.of(widget.controller.language),
                    told: _told,
                    child: inner!,
                  ),
                ),
              ),
            ),
          ),
        );
      },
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
  late bool _hasBooted = widget.controller.booted;
  bool _firstReadyFrame = false;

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
    if (!controller.booted) return;
    if (!_hasBooted) {
      // Cached credentials restore directly, never play a fictitious post-login passage.
      _hasBooted = true;
      _inside = controller.signedIn;
      _firstReadyFrame = true;
    } else {
      _pass(controller);
    }
    // Вход пропал, пока открыт другой экран: возвращаемся к коду.
    if (controller.booted && !controller.signedIn) Navigator.of(context).popUntil((route) => route.isFirst);
    if (controller.signedIn && controller.replacementCode != null && !_asking) unawaited(_replace());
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
    final controller = widget.controller, strings = Strings.of(controller.language);
    if (!mounted || !controller.signedIn || controller.replacementCode == null || _asking) return;
    final intent = controller.replacementIntent;
    _asking = true;
    try {
      final agreed = await ask(context, title: strings.replaceTitle, text: strings.replaceText, yes: strings.replaceYes, no: strings.cancel);
      if (!mounted) return;
      if (agreed) {
        await controller.replaceAccount(intent);
      } else {
        controller.dropReplacement(intent);
      }
    } finally {
      _asking = false;
      // A new link received during the first modal has its own consent.
      if (mounted && controller.signedIn && controller.replacementCode != null) unawaited(_replace());
    }
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: widget.controller,
    builder: (context, _) {
      final controller = widget.controller;
      final fromStartup = _firstReadyFrame;
      _firstReadyFrame = false;
      // Remove the loading semantics immediately. Only the live destination fades in.
      return TweenAnimationBuilder<double>(
        key: ValueKey(controller.booted),
        tween: Tween(begin: fromStartup ? .64 : 1, end: 1),
        duration: Motion.of(context, Motion.quick),
        curve: Motion.ease,
        builder: (_, opacity, child) => Opacity(opacity: opacity, child: child),
        child: AnimatedSwitcher(
          duration: Motion.of(context, Motion.calm),
          switchInCurve: Motion.ease,
          switchOutCurve: Curves.easeIn,
          child: !controller.booted
              ? StartupScreen(key: const ValueKey('boot'), controller: controller)
              : controller.signedIn && _inside
              ? HomeScreen(key: const ValueKey('home'), controller: controller)
              : LoginScreen(
                  key: const ValueKey('login'),
                  controller: controller,
                  strings: Strings.of(controller.language),
                  entered: controller.signedIn,
                ),
        ),
      );
    },
  );
}
