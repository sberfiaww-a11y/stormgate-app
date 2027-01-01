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

bool _silent(AppController controller) => controller.link == LinkState.on && controller.routeSilent;

/// Слово состояния и пояснение к нему. Берутся только из состояния контроллера.
(String, String) _status(AppController controller, Strings strings) {
  if (_shut(controller)) {
    return switch (controller.account!.state) {
      AccessState.paused => (strings.paused, strings.pausedNote),
      AccessState.deviceLimit => (strings.devicesFull, strings.devicesFullNote),
      AccessState.active || AccessState.expired => (strings.expired, strings.expiredNote),
    };
  }
  return switch (controller.link) {
    LinkState.off when controller.linkProblem != null => (
      controller.linkProblem == NoticeCode.revoked ? strings.interrupted : strings.error,
      strings.problemNote(controller.linkProblem!),
    ),
    LinkState.off => (strings.stateOff, strings.hintOff),
    LinkState.connecting when controller.reconnecting => (strings.reconnect, strings.hintReconnect),
    LinkState.connecting => (strings.stateConnecting, strings.hintConnecting),
    LinkState.stopping => (strings.stateStopping, ''),
    LinkState.on when controller.routeSilent => (strings.stateSilent, strings.hintSilent),
    LinkState.on => (strings.stateOn, controller.activeMode == TunnelMode.proxy ? strings.hintProxy : strings.hintOn),
  };
}

/// Ворота вместе с их единственным действием.
PowerButton _power(
  AppController controller,
  Strings strings, {
  required GateFrame frame,
  required Widget Function(BuildContext context, Widget gate, Widget action) builder,
}) {
  final shut = _shut(controller), session = controller.session;
  final devices = shut && controller.account!.state == AccessState.deviceLimit && (session?.devicesUrl.isNotEmpty ?? false);
  final label = switch (controller.link) {
    LinkState.off when devices => strings.manageDevices,
    LinkState.off when shut => strings.renew,
    LinkState.off when controller.linkProblem != null => strings.retry,
    LinkState.off => strings.connect,
    LinkState.connecting => strings.cancel,
    LinkState.on || LinkState.stopping => strings.disconnect,
  };
  final VoidCallback? action = switch (controller.link) {
    LinkState.stopping => null,
    LinkState.off when devices => () => unawaited(controller.open(session!.devicesUrl)),
    LinkState.off when shut => () => unawaited(controller.open(session?.renewUrl ?? '')),
    _ => () => unawaited(controller.toggle()),
  };
  return PowerButton(
    state: controller.link,
    label: label,
    onTap: action,
    frame: frame,
    reconnecting: controller.reconnecting,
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
    final frame = GateFrame.fit(
      scene,
      base: base,
      top: safe.top + (tight ? 20 : 30),
      pixel: MediaQuery.devicePixelRatioOf(context),
    );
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
      if (controller.link == LinkState.on && controller.since != null && controller.alternative == null)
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
    if (_shut(controller))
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
      LinkRow(
        glyph: Glyph.pin,
        title: strings.routeName(pinned),
        note: strings.pinned,
        onTap: () => unawaited(controller.select(pinned)),
      ),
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
      Expanded(
        child: LayoutBuilder(builder: (context, room) => _stage(context, room.biggest)),
      ),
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
    final safe = MediaQuery.paddingOf(context), type = typeScale(context);
    final narrow = room.width < 720, shut = _shut(controller), on = controller.link == LinkState.on && controller.since != null;
    final foot = (narrow ? 262.0 : 218.0) + (type - 1) * 120 + safe.bottom;
    final base = math.max(260.0, room.height - foot);
    final frame = GateFrame.fit(
      room,
      base: base,
      top: safe.top + 34,
      pixel: MediaQuery.devicePixelRatioOf(context),
    );
    final quick = [
      if (controller.alternative != null) _Alternative(controller: controller, strings: strings),
      ..._quickRows(controller, strings),
    ];
    final session = on ? SessionPanel(controller: controller, strings: strings) : null;
    final account = AccountStrip(controller: controller, strings: strings);
    final route = shut ? null : LocationCard(controller: controller, strings: strings, plain: true);
    return _power(
      controller,
      strings,
      frame: frame,
      builder: (context, gate, action) => Stack(
        fit: StackFit.expand,
        children: [
          gate,
          Positioned(
            left: 28,
            right: 20,
            top: safe.top + 20,
            child: _Header(controller: controller, strings: strings),
          ),
          Positioned(
            left: 36,
            right: 36,
            bottom: safe.bottom + 18,
            child: Center(
              heightFactor: 1,
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 1040),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.end,
                      children: [
                        Expanded(
                          child: _Words(controller: controller, strings: strings, size: narrow ? 34 : 44, start: true),
                        ),
                        SizedBox(width: narrow ? 24 : 120),
                        ConstrainedBox(constraints: BoxConstraints(maxWidth: narrow ? 180 : 232), child: action),
                      ],
                    ),
                    if (quick.isNotEmpty) ...[
                      const SizedBox(height: 12),
                      Row(
                        children: [
                          for (final (place, row) in quick.take(2).indexed) ...[
                            if (place > 0) const SizedBox(width: 28),
                            Expanded(child: row),
                          ],
                        ],
                      ),
                    ],
                    const SizedBox(height: 18),
                    const Divider(),
                    const SizedBox(height: 10),
                    if (narrow) ...[
                      ?route,
                      const SizedBox(height: 6),
                      Row(
                        children: [
                          if (session != null) ...[Expanded(flex: 6, child: session), const SizedBox(width: 12)],
                          Expanded(flex: 7, child: account),
                        ],
                      ),
                    ] else
                      Row(
                        children: [
                          if (route != null) ...[Expanded(flex: 9, child: route), const SizedBox(width: 20)],
                          if (session != null) ...[Expanded(flex: 9, child: session), const SizedBox(width: 12)],
                          Expanded(flex: 9, child: account),
                        ],
                      ),
                  ],
                ),
              ),
            ),
          ),
        ],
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
    final since = controller.since, clock = controller.link == LinkState.on && since != null && !_silent(controller);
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
          child: AnimatedSwitcher(
            duration: Motion.of(context, Motion.quick),
            layoutBuilder: (current, previous) => Stack(alignment: side, children: [...previous, ?current]),
            child: SizedBox(
              key: ValueKey(title),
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
    final stacked = compactType(context), name = strings.routeName(profile);
    final latency = ValueListenableBuilder<Map<String, Ping>>(
      valueListenable: controller.pings,
      builder: (context, _, _) => PingText(ping: controller.pingOf(profile), strings: strings, quiet: true, slats: plain),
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
          color: (plain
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
                      children: [Text(name, style: Font.strong), latency],
                    )
                  : _RouteName(name),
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

/// Имя маршрута одной строкой. Штатные имена чуть сжимаются на самых узких экранах, длинные чужие переносятся.
class _RouteName extends StatelessWidget {
  const _RouteName(this.name);

  final String name;

  @override
  Widget build(BuildContext context) => name.length > 30
      ? Text(name, maxLines: 2, overflow: TextOverflow.ellipsis, style: Font.strong)
      : FittedBox(
          fit: BoxFit.scaleDown,
          alignment: Alignment.centerLeft,
          child: Text(name, maxLines: 1, style: Font.strong),
        );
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
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(18),
          color: (hovered ? Ice.toneHigh : Ice.tone).onSurface(context),
        ),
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
        _Fact(title: strings.accessTerm, child: Text(term, style: value)),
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
