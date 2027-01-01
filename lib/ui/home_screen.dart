import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/widgets.dart';

import '../config.dart';
import '../core/account.dart';
import '../core/core_api.dart';
import '../core/core_config.dart';
import '../core/format.dart';
import '../l10n/strings.dart';
import '../platform/engine.dart';
import '../state/controller.dart';
import 'controls.dart';
import 'gate.dart';
import 'glyphs.dart';
import 'locations_screen.dart';
import 'metel.dart';
import 'overlay.dart';
import 'power_button.dart';
import 'profile_screen.dart';
import 'theme.dart';

/// Каталог в широком окне уже на экране: строка маршрута не открывает его, а ставит курсор в поиск.
class RouteSearchIntent extends Notification {}

class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key, required this.controller});

  final AppController controller;

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  final FocusNode _search = FocusNode();

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => NotificationListener<RouteSearchIntent>(
    onNotification: (_) {
      _search.requestFocus();
      return true;
    },
    child: ListenableBuilder(
      listenable: widget.controller,
      builder: (context, _) {
        final controller = widget.controller, strings = Strings.of(controller.language);
        return isWide(context)
            ? _WideHome(controller: controller, strings: strings, search: _search)
            : _TallHome(controller: controller, strings: strings);
      },
    ),
  );
}

/// Доступ закончился, и туннеля нет: вместо подключения предлагаем то, что вернёт доступ.
bool _shut(AppController controller) => controller.account != null && !controller.hasAccess && controller.link == LinkState.off;

/// Access actions come exclusively from this account's real links.
String? _accessLink(AppController controller) {
  final url = switch (controller.account?.state) {
    AccessState.deviceLimit => controller.session?.devicesUrl,
    AccessState.paused => controller.session?.helpUrl,
    _ => controller.session?.renewUrl,
  };
  return url == null || url.isEmpty ? null : url;
}

/// Слово состояния и пояснение к нему. Берутся только из состояния контроллера.
(String, String) _status(AppController controller, Strings strings) {
  if (controller.awaitingStopAck) return (strings.stateOff, strings.stopWaiting);
  if (_shut(controller)) {
    final (title, note) = switch (controller.account!.state) {
      AccessState.paused => (strings.paused, strings.pausedNote),
      AccessState.deviceLimit => (strings.devicesFull, strings.devicesFullNote),
      AccessState.active || AccessState.expired => (strings.expired, strings.expiredNote),
    };
    return (title, _accessLink(controller) == null ? strings.refreshAccessNote : note);
  }
  final proxy = controller.activeMode == TunnelMode.proxy;
  return switch (controller.link) {
    LinkState.off when controller.linkProblem != null => (
      controller.linkProblem == NoticeCode.revoked ? strings.interrupted : strings.error,
      strings.problemNote(controller.linkProblem!),
    ),
    LinkState.off => (strings.stateOff, strings.hintOff),
    LinkState.connecting when controller.reconnecting => (strings.reconnect, strings.hintReconnect),
    LinkState.connecting => (strings.stateConnecting, strings.hintConnecting),
    LinkState.stopping when controller.canRetryStop => (strings.stopUnknown, strings.problemNote(NoticeCode.stopUnconfirmed)),
    LinkState.stopping => (strings.stateStopping, ''),
    LinkState.on when controller.routeSilent => (strings.stateSilent, proxy ? strings.proxyRouteSilentNote : strings.hintSilent),
    LinkState.on when controller.routePhase == RoutePhase.unavailable => (
      strings.routeUnverified,
      proxy ? strings.proxyRouteUnverifiedNote : strings.routeUnverifiedNote,
    ),
    LinkState.on when !controller.routeVerified => (
      strings.routeChecking,
      proxy ? strings.proxyRouteCheckingNote : strings.routeCheckingNote,
    ),
    LinkState.on => (strings.stateOn, proxy ? strings.hintProxy : strings.hintOn),
  };
}

/// Ворота вместе с их единственным действием.
PowerButton _power(
  AppController controller,
  Strings strings, {
  required GateFrame frame,
  required Widget Function(BuildContext context, Widget gate, Widget action) builder,
}) {
  final shut = _shut(controller), url = _accessLink(controller);
  final devices = shut && controller.account!.state == AccessState.deviceLimit && url != null;
  final label = switch (controller.link) {
    LinkState.off when controller.awaitingStopAck => controller.canRetryStop ? strings.retry : strings.finishing,
    LinkState.off when shut && url == null => strings.refresh,
    LinkState.off when devices => strings.manageDevices,
    LinkState.off when shut && controller.account!.state == AccessState.paused => strings.support,
    LinkState.off when shut => strings.renew,
    LinkState.off when controller.linkProblem != null => strings.retry,
    LinkState.off => strings.connect,
    LinkState.connecting => strings.cancel,
    LinkState.stopping when controller.canRetryStop => strings.retry,
    LinkState.on || LinkState.stopping => strings.disconnect,
  };
  final VoidCallback? action = switch (controller.link) {
    LinkState.off when controller.awaitingStopAck => controller.canRetryStop ? () => unawaited(controller.disconnect()) : null,
    LinkState.stopping when controller.canRetryStop => () => unawaited(controller.disconnect()),
    LinkState.stopping => null,
    // The rendered action stays a stop if OFF arrives before the tap.
    LinkState.on || LinkState.connecting => () => unawaited(controller.disconnect()),
    LinkState.off when shut && url != null => () => unawaited(controller.open(url)),
    LinkState.off when shut => controller.refreshing ? null : () => unawaited(controller.refresh()),
    LinkState.off => () => unawaited(controller.connect()),
  };
  return PowerButton(
    state: controller.link,
    label: label,
    onTap: action,
    stopAction: controller.link != LinkState.off || controller.awaitingStopAck,
    frame: frame,
    reconnecting: controller.reconnecting,
    verified: controller.routeVerified,
    unavailable: controller.routePhase == RoutePhase.unavailable,
    problem: controller.linkProblem != null || controller.routeSilent,
    dormant: shut,
    traffic: controller.traffic,
    builder: builder,
  );
}

// ---------------- телефон ----------------

/// Сцена от края до края, под льдом слово, кнопка и одна строка маршрута. На 390×844 всё помещается без прокрутки.
class _TallHome extends StatelessWidget {
  const _TallHome({required this.controller, required this.strings});

  final AppController controller;
  final Strings strings;

  @override
  Widget build(BuildContext context) {
    final view = MediaQuery.sizeOf(context), safe = MediaQuery.paddingOf(context), type = typeScale(context);
    final tight = view.height < 720;
    // Место от льда до слова, само слово с пояснением и всё, что ниже. Высота слова не зависит от состояния:
    // кнопка остаётся под пальцем, когда «Подключить» сменяется на «Отменить» и «Отключить».
    final above = tight ? 26.0 : 44.0, words = (tight ? 86.0 : 100.0) * math.min(type, 1.4), slot = tight ? 48.0 : 60.0;
    final below = tight ? 238.0 : 274.0;
    final least = safe.top + 56 + 150;
    final base = math.max(least, view.height - safe.bottom - above - words - below - (type - 1) * 150);
    final scene = Size(view.width, base + (tight ? 74 : 98));
    final frame = GateFrame.fit(scene, base: base, top: safe.top + (tight ? 20 : 30), pixel: MediaQuery.devicePixelRatioOf(context));
    final shut = _shut(controller);

    Widget page(Widget child) => Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 460),
        child: Padding(padding: const EdgeInsets.symmetric(horizontal: 20), child: child),
      ),
    );

    return SizedBox.expand(
      child: SingleChildScrollView(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _power(
              controller,
              strings,
              frame: frame,
              builder: (context, gate, action) => Stack(
                children: [
                  Positioned(left: 0, top: 0, child: gate),
                  Padding(
                    padding: EdgeInsets.only(top: base + above),
                    child: page(
                      Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          ConstrainedBox(
                            constraints: BoxConstraints(minHeight: words),
                            child: Align(
                              alignment: Alignment.bottomCenter,
                              child: _Words(controller: controller, strings: strings, size: tight ? 34 : 40),
                            ),
                          ),
                          SizedBox(height: tight ? 14 : 18),
                          action,
                        ],
                      ),
                    ),
                  ),
                  Positioned(
                    left: 20,
                    right: 12,
                    top: safe.top + (tight ? 6 : 8),
                    child: _Header(controller: controller, strings: strings),
                  ),
                ],
              ),
            ),
            SizedBox(height: tight ? 8 : 10),
            page(
              Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (!shut) LocationCard(controller: controller, strings: strings),
                  SizedBox(height: tight ? 2 : 6),
                  ConstrainedBox(
                    constraints: BoxConstraints(minHeight: slot),
                    child: Center(
                      heightFactor: 1,
                      child: _Slot(controller: controller, strings: strings),
                    ),
                  ),
                  const Divider(),
                  AccountStrip(controller: controller, strings: strings),
                  SizedBox(height: safe.bottom + (tight ? 2 : 8)),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Что важно именно сейчас: скорость, запасной маршрут, быстрый возврат или восстановление доступа.
class _Slot extends StatelessWidget {
  const _Slot({required this.controller, required this.strings});

  final AppController controller;
  final Strings strings;

  @override
  Widget build(BuildContext context) {
    final rows = <Widget>[
      if (controller.alternative != null) _Alternative(controller: controller, strings: strings),
      if (controller.routeVerified && controller.since != null && controller.alternative == null)
        SessionPanel(controller: controller, strings: strings),
      ..._quickRows(controller, strings),
    ];
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: rows);
  }
}

List<Widget> _quickRows(AppController controller, Strings strings) {
  final last = controller.profiles?.find(controller.settings.lastConnected);
  final pinned = controller.profiles?.find(controller.settings.pinned);
  return [
    if (controller.routeSilent || controller.routePhase == RoutePhase.unavailable)
      LinkRow(glyph: Glyph.refresh, title: strings.retryRoute, onTap: () => unawaited(controller.recheckRoute())),
    if (_shut(controller) && _accessLink(controller) != null)
      LinkRow(
        glyph: Glyph.refresh,
        title: strings.refresh,
        trailing: controller.refreshing ? const Spinner(color: Ice.muted) : null,
        onTap: controller.refreshing ? null : () => unawaited(controller.refresh()),
      ),
    if (last != null && last.tag != controller.selected?.tag && controller.link == LinkState.off && controller.hasAccess)
      LinkRow(
        glyph: Glyph.refresh,
        title: strings.connectLast,
        note: strings.routeName(last),
        onTap: () => unawaited(controller.connectLast()),
      ),
    if (pinned != null && pinned.tag != controller.selected?.tag)
      LinkRow(glyph: Glyph.pin, title: strings.routeName(pinned), note: strings.pinned, onTap: () => unawaited(controller.select(pinned))),
  ];
}

// ---------------- широкое окно ----------------

/// Слева сцена во всю высоту с состоянием и действием, справа каталог со своей прокруткой.
class _WideHome extends StatelessWidget {
  const _WideHome({required this.controller, required this.strings, required this.search});

  final AppController controller;
  final Strings strings;
  final FocusNode search;

  @override
  Widget build(BuildContext context) => Row(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      Expanded(child: LayoutBuilder(builder: (context, room) => _stage(context, room.biggest))),
      SizedBox(
        width: paneWidth(context),
        child: ColoredBox(
          color: Ice.glass.onSurface(context),
          child: LocationsScreen(controller: controller, embedded: true, searchNode: search),
        ),
      ),
    ],
  );

  Widget _stage(BuildContext context, Size room) {
    final safe = MediaQuery.paddingOf(context), scale = typeScale(context);
    final compact = room.width < 690, tightFacts = room.width < 620;
    final verified = controller.routeVerified && controller.since != null;
    final shut = _shut(controller);
    final quick = [
      if (controller.alternative != null) _Alternative(controller: controller, strings: strings),
      ..._quickRows(controller, strings),
    ];
    // The reflection ends ABOVE the text. The information rail may grow or scroll instead
    // of colliding with the bright arch, especially in a narrow, short desktop window.
    final rail =
        (tightFacts
            ? (verified ? 275.0 : 224.0)
            : compact || (verified && room.width < 900)
            ? 220.0
            : 182.0) +
        (scale - 1) * 160 +
        (quick.isEmpty ? 0 : 70) +
        safe.bottom;
    final scene = Size(room.width, math.max(226, room.height - rail));
    final reflected = (scene.height * 0.19).clamp(52.0, 106.0);
    final frame = GateFrame.fit(scene, base: scene.height - reflected, top: safe.top + 32, pixel: MediaQuery.devicePixelRatioOf(context));
    final floor = Ice.night.onSurface(context);
    final route = shut ? null : LocationCard(controller: controller, strings: strings, plain: true);
    final session = verified ? SessionPanel(controller: controller, strings: strings) : null;
    final account = AccountStrip(controller: controller, strings: strings);
    final inset = compact ? 22.0 : 32.0;
    return _power(
      controller,
      strings,
      frame: frame,
      builder: (context, gate, action) => SingleChildScrollView(
        child: ColoredBox(
          color: floor,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              SizedBox.fromSize(
                size: scene,
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    gate,
                    Positioned(
                      left: 0,
                      right: 0,
                      bottom: 0,
                      height: reflected * 0.65,
                      child: IgnorePointer(
                        child: DecoratedBox(
                          decoration: BoxDecoration(
                            gradient: LinearGradient(
                              begin: Alignment.topCenter,
                              end: Alignment.bottomCenter,
                              colors: [floor.withValues(alpha: 0), floor],
                            ),
                          ),
                        ),
                      ),
                    ),
                    Positioned(
                      left: inset,
                      right: inset - 5,
                      top: safe.top + 15,
                      child: _Header(controller: controller, strings: strings),
                    ),
                  ],
                ),
              ),
              Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 1100),
                  child: Padding(
                    padding: EdgeInsets.fromLTRB(inset, 4, inset, safe.bottom + 16),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Row(
                          crossAxisAlignment: CrossAxisAlignment.center,
                          children: [
                            Expanded(
                              child: _Words(
                                controller: controller,
                                strings: strings,
                                size: tightFacts
                                    ? 32
                                    : compact
                                    ? 36
                                    : 44,
                                start: true,
                              ),
                            ),
                            SizedBox(width: compact ? 12 : 32),
                            SizedBox(
                              width: tightFacts
                                  ? 146
                                  : compact
                                  ? 176
                                  : 210,
                              child: action,
                            ),
                          ],
                        ),
                        if (quick.isNotEmpty) ...[const SizedBox(height: 8), ...quick],
                        const SizedBox(height: 12),
                        const Divider(),
                        const SizedBox(height: 7),
                        if (tightFacts) ...[
                          ?route,
                          if (session != null) ...[const SizedBox(height: 6), session],
                          const SizedBox(height: 6),
                          account,
                        ] else if (room.width < 900 && session != null) ...[
                          ?route,
                          Row(
                            children: [
                              Expanded(child: session),
                              const SizedBox(width: 24),
                              Expanded(child: account),
                            ],
                          ),
                        ] else
                          Row(
                            crossAxisAlignment: CrossAxisAlignment.center,
                            children: [
                              if (route != null) ...[Expanded(flex: 10, child: route), const SizedBox(width: 20)],
                              if (session != null) ...[Expanded(flex: 9, child: session), const SizedBox(width: 20)],
                              Expanded(flex: 12, child: account),
                            ],
                          ),
                      ],
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

// ---------------- детали ----------------

/// Знак, название и профиль поверх стены. Если вышла новая версия, об этом говорит вторая строка.
class _Header extends StatelessWidget {
  const _Header({required this.controller, required this.strings});

  final AppController controller;
  final Strings strings;

  @override
  Widget build(BuildContext context) {
    final update = controller.update, small = compactType(context);
    final offer = update == null ? '' : fill(strings.updateReady, {'version': update.version});
    final brand = update != null
        ? Brand(line: offer, lineColor: Ice.accent, small: small)
        : Brand(line: seasonWinter ? strings.newYear : '', small: small);
    return Row(
      children: [
        Expanded(
          child: Align(
            alignment: Alignment.centerLeft,
            child: update == null
                ? brand
                : Pressable(
                    label: offer,
                    onTap: () => unawaited(controller.open('${update.url}')),
                    builder: (_, _) => ConstrainedBox(constraints: const BoxConstraints(minHeight: 46), child: brand),
                  ),
          ),
        ),
        const SizedBox(width: 8),
        GlyphButton(
          glyph: Glyph.user,
          label: strings.profile,
          onTap: () => unawaited(Navigator.of(context).push<void>(GlideRoute<void>(builder: (_) => ProfileScreen(controller: controller)))),
        ),
      ],
    );
  }
}

/// Крупное слово состояния, часы сеанса и пояснение.
class _Words extends StatelessWidget {
  const _Words({required this.controller, required this.strings, required this.size, this.start = false});

  final AppController controller;
  final Strings strings;
  final double size;

  /// В широком окне слово стоит слева от ворот, на телефоне по их оси.
  final bool start;

  @override
  Widget build(BuildContext context) {
    final (title, hint) = _status(controller, strings);
    final since = controller.since, clock = controller.routeVerified && since != null;
    // Слово и так крупное: вслед за настройкой системы оно растёт меньше обычного текста, иначе не помещалось бы в строку.
    final scaler = MediaQuery.textScalerOf(context).clamp(maxScaleFactor: 1.3), letter = title.length > 16 ? size * 0.76 : size;
    final side = start ? Alignment.bottomLeft : Alignment.bottomCenter;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: start ? CrossAxisAlignment.start : CrossAxisAlignment.center,
      children: [
        Semantics(
          container: true,
          liveRegion: true,
          label: hint.isEmpty ? title : '$title. $hint',
          excludeSemantics: true,
          // The old status must never overlap the new route hint, even for one frame.
          child: SizedBox(
            height: scaler.scale(size) * 1.1,
            child: FittedBox(
              fit: BoxFit.scaleDown,
              alignment: side,
              child: Text(
                title,
                maxLines: 1,
                softWrap: false,
                textScaler: scaler,
                style: Font.hero.copyWith(fontSize: letter, letterSpacing: letter * -0.04),
              ),
            ),
          ),
        ),
        SizedBox(height: start ? 6 : 4),
        // Высота строки общая для часов и пояснения: слово над ней не сдвигается от состояния к состоянию.
        ConstrainedBox(
          constraints: BoxConstraints(minHeight: MediaQuery.textScalerOf(context).scale(22) * 1.24),
          child: Wrap(
            alignment: start ? WrapAlignment.start : WrapAlignment.center,
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 12,
            children: [
              if (clock) SessionClock(since: since, now: controller.now),
              if (hint.isNotEmpty)
                ExcludeSemantics(
                  child: BalancedText(hint, align: start ? TextAlign.start : TextAlign.center, style: Font.note.onSurface(context)),
                ),
            ],
          ),
        ),
      ],
    );
  }
}

/// Часы сеанса. Раз в секунду меняется только число: ни движения, ни сдвига соседних цифр.
class SessionClock extends StatefulWidget {
  const SessionClock({super.key, required this.since, required this.now});

  final DateTime? since;
  final DateTime Function() now;

  @override
  State<SessionClock> createState() => _SessionClockState();
}

class _SessionClockState extends State<SessionClock> {
  Timer? _timer;
  late final AppLifecycleListener _lifecycle;

  @override
  void initState() {
    super.initState();
    _lifecycle = AppLifecycleListener(onShow: _sync, onHide: () => _timer?.cancel());
    _sync();
  }

  @override
  void didUpdateWidget(SessionClock old) {
    super.didUpdateWidget(old);
    if (old.since != widget.since) _sync();
  }

  void _sync() {
    _timer?.cancel();
    if (widget.since == null) return;
    _timer = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted) setState(() {});
    });
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    _timer?.cancel();
    _lifecycle.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final since = widget.since;
    final text = formatClock(since == null ? Duration.zero : widget.now().difference(since));
    return Semantics(
      container: true,
      label: text,
      excludeSemantics: true,
      child: Text(text, maxLines: 1, style: Font.clock.copyWith(color: Ice.text.onSurface(context))),
    );
  }
}

/// Текущий маршрут одной строкой: флаг, имя, измеренная задержка. Нажатие открывает список.
class LocationCard extends StatelessWidget {
  const LocationCard({super.key, required this.controller, required this.strings, this.plain = false});

  final AppController controller;
  final Strings strings;

  /// Без собственной поверхности: строка лежит прямо на льду широкого окна.
  final bool plain;

  void _open(BuildContext context) {
    if (isWide(context)) {
      RouteSearchIntent().dispatch(context);
    } else {
      unawaited(Navigator.of(context).push<void>(GlideRoute<void>(builder: (_) => LocationsScreen(controller: controller))));
    }
  }

  @override
  Widget build(BuildContext context) {
    final profile = controller.selected;
    if (profile == null) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(strings.noProfiles, textAlign: plain ? TextAlign.start : TextAlign.center, style: Font.note.onSurface(context)),
          const SizedBox(height: 10),
          IceButton(text: strings.refresh, busy: controller.refreshing, onTap: () => unawaited(controller.refresh())),
        ],
      );
    }
    final name = strings.routeName(profile);
    // Keep the long route on its own line regardless of the current ping.
    final stacked = compactType(context) || (!plain && MediaQuery.sizeOf(context).width < 440 && name.length > 14);
    final latency = ValueListenableBuilder<Map<String, Ping>>(
      valueListenable: controller.pings,
      builder: (context, _, _) => PingText(
        ping: switch (controller.routePhase) {
          RoutePhase.checking => Ping.measuring,
          RoutePhase.unavailable => Ping.unknown,
          _ => controller.pingOf(profile),
        },
        strings: strings,
        quiet: true,
        slats: plain,
      ),
    );
    final flag = AnimatedSwitcher(
      duration: Motion.of(context, Motion.quick),
      child: FlagIcon(profile.group, key: ValueKey(profile.group), size: plain ? 34 : 30),
    );
    return Pressable(
      onTap: () => _open(context),
      label: '${strings.chooseLocation}: $name',
      radius: 18,
      builder: (context, hovered) => AnimatedContainer(
        duration: Motion.of(context, Motion.quick),
        constraints: BoxConstraints(minHeight: MediaQuery.sizeOf(context).height < 720 ? 56 : 60),
        padding: EdgeInsets.symmetric(horizontal: plain ? 0 : 16, vertical: 10),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(18),
          color:
              (plain
                      ? Ice.none
                      : hovered
                      ? Ice.raise
                      : Ice.glass)
                  .onSurface(context),
        ),
        child: Row(
          children: [
            flag,
            const SizedBox(width: 13),
            Expanded(
              child: stacked
                  ? Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(name, style: Font.strong),
                        latency,
                      ],
                    )
                  : Text(name, style: Font.strong),
            ),
            if (!stacked) ...[const SizedBox(width: 10), latency],
            const SizedBox(width: 10),
            GlyphIcon(plain ? Glyph.search : Glyph.chevron, size: plain ? 18 : 16, color: hovered ? Ice.text : Ice.dim),
          ],
        ),
      ),
    );
  }
}

/// Маршрут в той же стране, который ответил на замер. Сам он не включится: решает клиент.
class _Alternative extends StatelessWidget {
  const _Alternative({required this.controller, required this.strings});

  final AppController controller;
  final Strings strings;

  @override
  Widget build(BuildContext context) {
    final route = controller.alternative!;
    return Pressable(
      label: strings.routeName(route),
      hint: strings.alternativeNote,
      radius: 18,
      onTap: () => unawaited(controller.select(route)),
      builder: (context, hovered) => AnimatedContainer(
        duration: Motion.of(context, Motion.quick),
        constraints: const BoxConstraints(minHeight: 60),
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
        decoration: BoxDecoration(borderRadius: BorderRadius.circular(18), color: (hovered ? Ice.toneHigh : Ice.tone).onSurface(context)),
        child: Row(
          children: [
            FlagIcon(route.group, size: 30),
            const SizedBox(width: 13),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(strings.routeName(route), style: Font.strong),
                  Text(strings.alternativeNote, style: Font.small.copyWith(color: Ice.ok.onSurface(context))),
                ],
              ),
            ),
            const SizedBox(width: 10),
            PingText(ping: controller.pingOf(route), strings: strings, quiet: true),
          ],
        ),
      ),
    );
  }
}

/// Скорость сеанса и, по нажатию, его подробности.
class SessionPanel extends StatefulWidget {
  const SessionPanel({super.key, required this.controller, required this.strings});

  final AppController controller;
  final Strings strings;

  @override
  State<SessionPanel> createState() => _SessionPanelState();
}

class _SessionPanelState extends State<SessionPanel> {
  bool _details = false;

  @override
  Widget build(BuildContext context) {
    final controller = widget.controller, strings = widget.strings, selected = controller.selected;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(
              child: ValueListenableBuilder<Traffic>(
                valueListenable: controller.traffic,
                builder: (context, traffic, _) {
                  // До первого ответа ядра скорости ещё нет, и ноль был бы выдумкой.
                  final known = !identical(traffic, Traffic.none);
                  return _Pair(
                    _Speed(title: strings.download, glyph: Glyph.down, bytes: known ? traffic.down : null, strings: strings),
                    _Speed(title: strings.upload, glyph: Glyph.up, bytes: known ? traffic.up : null, strings: strings),
                  );
                },
              ),
            ),
            Pressable(
              label: strings.sessionDetails,
              expanded: _details,
              radius: 15,
              onTap: () => setState(() => _details = !_details),
              builder: (_, hovered) => SizedBox.square(
                dimension: 46,
                child: Center(
                  child: AnimatedRotation(
                    turns: _details ? 0.5 : 0,
                    duration: Motion.of(context, Motion.quick),
                    child: GlyphIcon(Glyph.more, size: 18, color: hovered ? Ice.text : Ice.dim),
                  ),
                ),
              ),
            ),
          ],
        ),
        if (_details)
          Padding(
            padding: const EdgeInsets.only(top: 2, bottom: 8),
            child: Text(
              '${strings.mode}: ${controller.activeMode == TunnelMode.proxy ? strings.modeProxy : strings.modeTun}\n'
              '${strings.currentLocation}: ${selected == null ? strings.noData : strings.routeName(selected)}',
              style: Font.small.copyWith(color: Ice.muted.onSurface(context), height: 1.5),
            ),
          ),
      ],
    );
  }
}

/// Два показателя рядом, а с крупным текстом друг под другом.
class _Pair extends StatelessWidget {
  const _Pair(this.first, this.second);

  final Widget first, second;

  @override
  Widget build(BuildContext context) => compactType(context)
      ? Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [first, const SizedBox(height: 8), second])
      : Row(
          children: [
            Expanded(child: first),
            const SizedBox(width: 12),
            Expanded(child: second),
          ],
        );
}

/// Подпись и значение без подложки.
class _Fact extends StatelessWidget {
  const _Fact({required this.title, required this.child, this.glyph});

  final String title;
  final Widget child;
  final Glyph? glyph;

  @override
  Widget build(BuildContext context) => Column(
    mainAxisSize: MainAxisSize.min,
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (glyph != null) ...[GlyphIcon(glyph!, size: 13, color: Ice.accent), const SizedBox(width: 4)],
          Flexible(
            child: Text(title, maxLines: 1, overflow: TextOverflow.ellipsis, style: Font.small.onSurface(context).copyWith(fontSize: 13)),
          ),
        ],
      ),
      const SizedBox(height: 1),
      child,
    ],
  );
}

class _Speed extends StatelessWidget {
  const _Speed({required this.title, required this.glyph, required this.bytes, required this.strings});

  final String title;
  final Glyph glyph;

  /// `null`: ядро ещё ничего не сообщило.
  final int? bytes;
  final Strings strings;

  @override
  Widget build(BuildContext context) {
    final value = bytes;
    final (amount, unit) = formatSpeed(value ?? 0, russian: strings.code == 'ru');
    return Semantics(
      container: true,
      label: value == null ? '$title: ${strings.noData}' : '$title: $amount $unit',
      excludeSemantics: true,
      child: _Fact(
        title: title,
        glyph: glyph,
        child: FittedBox(
          fit: BoxFit.scaleDown,
          alignment: Alignment.centerLeft,
          child: Text.rich(
            TextSpan(
              children: [
                TextSpan(text: value == null ? '—' : amount, style: Font.figure),
                if (value != null) TextSpan(text: ' $unit', style: Font.small.onSurface(context)),
              ],
            ),
            maxLines: 1,
          ),
        ),
      ),
    );
  }
}

/// Срок и места одной тихой строкой. Нажатие открывает управление устройствами, рядом поддержка.
class AccountStrip extends StatelessWidget {
  const AccountStrip({super.key, required this.controller, required this.strings});

  final AppController controller;
  final Strings strings;

  @override
  Widget build(BuildContext context) {
    final account = controller.account, session = controller.session;
    if (account == null) return const SizedBox.shrink();
    final support = session?.supportUrl ?? '', manage = session?.devicesUrl ?? '';
    final limit = account.deviceLimit;
    final term = account.unlimited
        ? strings.unlimited
        : fill(strings.until, {'date': formatDate(account.expiresAt, russian: controller.russian)});
    final places = fill(strings.devicesOf, {'used': account.devices, 'limit': limit == 0 ? '∞' : limit});
    final value = Font.count.copyWith(color: Ice.text.onSurface(context), fontSize: 15);
    final facts = ConstrainedBox(
      constraints: BoxConstraints(minHeight: MediaQuery.sizeOf(context).height < 720 ? 46 : 52),
      child: _Pair(
        _Fact(
          title: strings.accessTerm,
          child: Text(term, style: value),
        ),
        _Fact(
          title: strings.devices,
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (limit > 0 && limit <= 12) ...[
                Slats(filled: account.devices, total: limit, height: 13, color: account.devices >= limit ? Ice.muted : Ice.accent),
                const SizedBox(width: 8),
              ],
              Flexible(child: Text(places, style: value)),
            ],
          ),
        ),
      ),
    );
    final summary = '${strings.accessTerm}: $term. ${strings.devices}: $places';
    return Row(
      children: [
        Expanded(
          child: manage.isEmpty
              ? Semantics(container: true, label: summary, excludeSemantics: true, child: facts)
              : Pressable(
                  label: '${strings.manageDevices}. $summary',
                  radius: 14,
                  onTap: () => unawaited(controller.open(manage)),
                  builder: (_, _) => facts,
                ),
        ),
        if (support.isNotEmpty)
          GlyphButton(glyph: Glyph.headset, label: strings.support, color: Ice.muted, onTap: () => unawaited(controller.open(support))),
      ],
    );
  }
}
