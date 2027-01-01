import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/services.dart' show TextInputAction;
import 'package:flutter/widgets.dart';

import '../core/format.dart';
import '../core/profiles.dart';
import '../l10n/strings.dart';
import '../state/controller.dart';
import 'controls.dart';
import 'glyphs.dart';
import 'theme.dart';

/// Один каталог для телефона и для правой половины широкого окна.
class LocationsScreen extends StatefulWidget {
  const LocationsScreen({super.key, required this.controller, this.embedded = false, this.searchNode});

  final AppController controller;

  /// Каталог стоит рядом со сценой: выбор маршрута никуда не возвращает.
  final bool embedded;
  final FocusNode? searchNode;

  @override
  State<LocationsScreen> createState() => _LocationsScreenState();
}

class _LocationsScreenState extends State<LocationsScreen> {
  int _tab = 0;
  bool _byDelay = false;
  final TextEditingController _field = TextEditingController();
  final FocusNode _own = FocusNode();
  final Set<LocationGroup> _open = {};

  FocusNode get _focus => widget.searchNode ?? _own;

  @override
  void initState() {
    super.initState();
    _focus.addListener(_redraw);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) unawaited(widget.controller.measure());
    });
  }

  void _redraw() {
    if (mounted) setState(() {});
  }

  @override
  void didUpdateWidget(LocationsScreen old) {
    super.didUpdateWidget(old);
    final previous = old.searchNode ?? _own;
    if (previous != _focus) {
      previous.removeListener(_redraw);
      _focus.addListener(_redraw);
    }
  }

  @override
  void dispose() {
    _focus.removeListener(_redraw);
    _field.dispose();
    _own.dispose();
    super.dispose();
  }

  void _all() {
    _field.clear();
    setState(() => _tab = 0);
  }

  /// Маршруты по группам с учётом вкладки, поиска и порядка. Группы всегда идут в закреплённом порядке.
  Map<LocationGroup, List<ServerProfile>> _sorted(AppController controller, Strings strings, String query) {
    final settings = controller.settings, groups = <LocationGroup, List<ServerProfile>>{};
    int rank(ServerProfile profile) => switch (controller.pingOf(profile).state) {
      PingState.reached => 0,
      PingState.measuring => 1,
      PingState.unknown => 2,
      PingState.silent => 3,
    };
    for (final group in LocationGroup.values) {
      final rows = [
        for (final profile in controller.profiles?.of(group) ?? const <ServerProfile>[])
          if ((_tab == 0 || (_tab == 1 ? settings.favorites.contains(profile.tag) : settings.recent.contains(profile.tag))) &&
              (query.isEmpty || '${profile.tag} ${strings.routeName(profile)} ${strings.groupName(group)}'.toLowerCase().contains(query)))
            profile,
      ];
      if (_tab == 2) rows.sort((a, b) => settings.recent.indexOf(a.tag).compareTo(settings.recent.indexOf(b.tag)));
      if (_byDelay) {
        final place = {for (final (i, profile) in rows.indexed) profile.tag: i};
        rows.sort((a, b) {
          final byRank = rank(a).compareTo(rank(b));
          if (byRank != 0) return byRank;
          final byTime = controller.pingOf(a).milliseconds.compareTo(controller.pingOf(b).milliseconds);
          return byTime != 0 ? byTime : place[a.tag]!.compareTo(place[b.tag]!);
        });
      }
      if (rows.isNotEmpty) groups[group] = rows;
    }
    return groups;
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: widget.controller,
    builder: (context, _) {
      final controller = widget.controller, strings = Strings.of(controller.language);
      final query = _field.text.trim().toLowerCase(), searching = query.isNotEmpty;
      final groups = _sorted(controller, strings, query);
      final measure = IceButton(
        text: controller.measuring ? strings.measuring : strings.measure,
        label: strings.measureLabel,
        glyph: Glyph.signal,
        compact: true,
        busy: controller.measuring,
        onTap: controller.profiles == null ? null : () => unawaited(controller.measure()),
      );

      GroupCard card(LocationGroup group, List<ServerProfile> rows) {
        final automatic = group == LocationGroup.auto, free = automatic || _tab != 0 || searching;
        return GroupCard(
          controller: controller,
          group: group,
          strings: strings,
          profiles: rows,
          expanded: free || _open.contains(group),
          onToggle: free ? null : () => setState(() => _open.remove(group) || _open.add(group)),
          automatic: automatic && _tab == 0 && !searching,
          embedded: widget.embedded,
          showPin: _tab == 1,
        );
      }

      // Автовыбор подходит большинству, поэтому стоит первым и отдельно. Поиск и вкладки относятся ко всем маршрутам.
      final auto = _tab == 0 && !searching ? groups.remove(LocationGroup.auto) : null;
      final catalogue = groups.isEmpty
          ? _Nothing(
              title: searching
                  ? strings.noResults
                  : switch (_tab) {
                      1 => strings.noFavorites,
                      2 => strings.noRecent,
                      _ => strings.noProfiles,
                    },
              note: _tab == 1 && !searching ? strings.noFavoritesNote : null,
              action: _tab == 0 && !searching ? null : IceButton(text: strings.showAllLocations, onTap: _all),
            )
          : Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                for (final (place, entry) in groups.entries.indexed) ...[if (place > 0) const Divider(), card(entry.key, entry.value)],
              ],
            );
      const inset = EdgeInsets.symmetric(horizontal: 16, vertical: 6);
      final children = <Widget>[
        if (auto != null) ...[_sheet(card(LocationGroup.auto, auto), inset), const SizedBox(height: 14)],
        _search(context, strings),
        const SizedBox(height: 10),
        Segments(titles: [strings.all, strings.favorites, strings.recent], index: _tab, onChanged: (index) => setState(() => _tab = index)),
        _order(context, strings),
        if (auto == null || groups.isNotEmpty) _sheet(catalogue, groups.isEmpty ? const EdgeInsets.fromLTRB(20, 24, 20, 20) : inset),
        if (groups.isNotEmpty) ...[
          const SizedBox(height: 14),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 4),
            child: Text(strings.measureNote, style: Font.small.onSurface(context)),
          ),
        ],
      ];
      if (!widget.embedded) return ScreenFrame(title: strings.locations, strings: strings, action: measure, children: children);
      return SafeArea(
        left: false,
        bottom: false,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(28, 22, 24, 14),
              child: Row(
                children: [
                  Expanded(
                    child: Semantics(
                      header: true,
                      child: Text(
                        strings.locations,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: Font.display.copyWith(fontSize: 25),
                      ),
                    ),
                  ),
                  const SizedBox(width: 10),
                  measure,
                ],
              ),
            ),
            Expanded(
              child: ListView(
                primary: false,
                padding: EdgeInsets.fromLTRB(24, 2, 24, 24 + MediaQuery.paddingOf(context).bottom),
                children: children,
              ),
            ),
          ],
        ),
      );
    },
  );

  /// На телефоне группы лежат на карточке. Правая панель сама поверхность, и вторая карточка в ней лишняя.
  Widget _sheet(Widget child, EdgeInsets inset) => widget.embedded
      ? Padding(
          padding: EdgeInsets.symmetric(vertical: inset.vertical / 2, horizontal: 4),
          child: child,
        )
      : Panel(padding: inset, child: child);

  Widget _search(BuildContext context, Strings strings) {
    final active = _focus.hasFocus;
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      excludeFromSemantics: true,
      onTap: _focus.requestFocus,
      child: CustomPaint(
        foregroundPainter: active ? FocusRing(Ice.accent.onSurface(context), 14) : null,
        child: DecoratedBox(
          decoration: BoxDecoration(color: Ice.well.onSurface(context), borderRadius: BorderRadius.circular(17)),
          child: Padding(
            padding: const EdgeInsets.only(left: 16, right: 4),
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 52),
              child: Row(
                children: [
                  GlyphIcon(Glyph.search, size: 18, color: active ? Ice.text : Ice.dim),
                  const SizedBox(width: 11),
                  Expanded(
                    child: Stack(
                      alignment: Alignment.centerLeft,
                      children: [
                        if (_field.text.isEmpty)
                          ExcludeSemantics(
                            child: Text(
                              strings.searchRoutes,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: Font.note.copyWith(color: Ice.dim.onSurface(context)),
                            ),
                          ),
                        Semantics(
                          label: strings.searchRoutes,
                          child: EditableText(
                            controller: _field,
                            focusNode: _focus,
                            style: Font.base.onSurface(context),
                            cursorColor: Ice.accent.onSurface(context),
                            backgroundCursorColor: Ice.muted.onSurface(context),
                            selectionColor: Ice.accent.onSurface(context).withValues(alpha: 0.3),
                            keyboardType: TextInputType.text,
                            textInputAction: TextInputAction.search,
                            onChanged: (_) => _redraw(),
                          ),
                        ),
                      ],
                    ),
                  ),
                  if (_field.text.isNotEmpty)
                    GlyphButton(
                      glyph: Glyph.close,
                      label: strings.clearSearch,
                      color: Ice.muted,
                      onTap: () {
                        _field.clear();
                        _redraw();
                      },
                    ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _order(BuildContext context, Strings strings) {
    final text = _byDelay ? strings.sortDelay : strings.sortDefault;
    return Align(
      alignment: Alignment.centerLeft,
      child: Pressable(
        label: '${strings.sort}: $text',
        toggled: _byDelay,
        radius: 12,
        onTap: () => setState(() => _byDelay = !_byDelay),
        builder: (context, hovered) => ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 48),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 4),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                GlyphIcon(Glyph.sort, size: 16, color: _byDelay || hovered ? Ice.accent : Ice.dim),
                const SizedBox(width: 9),
                Flexible(
                  child: Text(text, style: Font.small.copyWith(color: (_byDelay || hovered ? Ice.text : Ice.muted).onSurface(context))),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Пустой раздел: что здесь появится и как вернуться к полному списку.
class _Nothing extends StatelessWidget {
  const _Nothing({required this.title, this.note, this.action});

  final String title;
  final String? note;
  final Widget? action;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      Text(title, style: Font.title),
      if (note != null) ...[const SizedBox(height: 6), Text(note!, style: Font.note.onSurface(context))],
      if (action != null) ...[const SizedBox(height: 18), action!],
    ],
  );
}

/// Страна в каталоге: состояние видно сразу, основной и резервный маршруты раскрываются нажатием.
class GroupCard extends StatelessWidget {
  const GroupCard({
    super.key,
    required this.controller,
    required this.group,
    required this.strings,
    required this.profiles,
    required this.expanded,
    required this.onToggle,
    required this.automatic,
    required this.embedded,
    required this.showPin,
  });

  final AppController controller;
  final LocationGroup group;
  final Strings strings;
  final List<ServerProfile> profiles;
  final bool expanded, automatic, embedded, showPin;
  final VoidCallback? onToggle;

  /// Лучший из замеров: по нему свёрнутую страну уже можно сравнить с другими.
  Ping get _best {
    Ping best = Ping.unknown;
    for (final profile in profiles) {
      final ping = controller.pingOf(profile);
      if (ping.state != PingState.reached) continue;
      if (best.state != PingState.reached || ping.milliseconds < best.milliseconds) best = ping;
    }
    return best;
  }

  @override
  Widget build(BuildContext context) {
    final (word, tone) = switch (controller.stateOf(group)) {
      GroupState.online => (strings.online, Ice.ok),
      GroupState.offline => (strings.offline, Ice.bad),
      GroupState.checking => (strings.checking, Ice.muted),
      GroupState.unknown => (strings.noData, Ice.muted),
    };
    final title = strings.groupName(group), best = _best, large = compactType(context);
    final name = BoltText(title, style: Font.strong.copyWith(fontSize: 17), multiline: large);
    final metadata = Wrap(
      crossAxisAlignment: WrapCrossAlignment.center,
      spacing: 9,
      runSpacing: 2,
      children: [
        Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            StateDot(color: tone, size: 6),
            const SizedBox(width: 6),
            Flexible(
              child: Text(word, style: Font.small.copyWith(color: tone.onSurface(context))),
            ),
          ],
        ),
        if (onToggle != null) Text(strings.routes(profiles.length), style: Font.small.onSurface(context)),
      ],
    );
    final arrow = AnimatedRotation(
      turns: expanded ? 0.5 : 0,
      duration: Motion.of(context, Motion.quick),
      child: const GlyphIcon(Glyph.more, size: 17, color: Ice.dim),
    );
    final head = ConstrainedBox(
      constraints: const BoxConstraints(minHeight: 66),
      child: large
          ? Padding(
              padding: const EdgeInsets.symmetric(vertical: 12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  name,
                  const SizedBox(height: 6),
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      FlagIcon(group, size: 26),
                      const SizedBox(width: 8),
                      Expanded(child: metadata),
                      if (onToggle != null) ...[const SizedBox(width: 4), arrow],
                    ],
                  ),
                ],
              ),
            )
          : Row(
              children: [
                FlagIcon(group, size: 34),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [name, const SizedBox(height: 1), metadata],
                  ),
                ),
                if (onToggle != null) ...[
                  if (!expanded && best.state == PingState.reached) ...[const SizedBox(width: 10), PingText(ping: best, strings: strings)],
                  const SizedBox(width: 12),
                  arrow,
                ],
              ],
            ),
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (onToggle == null)
          head
        else
          Pressable(
            key: ValueKey('group-${group.name}'),
            label: '$title. $word. ${strings.routes(profiles.length)}',
            expanded: expanded,
            scale: 0.99,
            onTap: onToggle,
            builder: (_, _) => head,
          ),
        if (automatic)
          Padding(
            padding: const EdgeInsets.only(bottom: 6),
            child: Text(strings.automaticNote, style: Font.small.copyWith(color: Ice.muted.onSurface(context))),
          ),
        if (expanded)
          for (final profile in profiles)
            _RouteRow(key: ValueKey(profile.tag), controller: controller, profile: profile, strings: strings, embedded: embedded, showPin: showPin),
        if (expanded) const SizedBox(height: 8),
      ],
    );
  }
}

class _RouteRow extends StatelessWidget {
  const _RouteRow({super.key, required this.controller, required this.profile, required this.strings, required this.embedded, required this.showPin});

  final AppController controller;
  final ServerProfile profile;
  final Strings strings;
  final bool embedded, showPin;

  @override
  Widget build(BuildContext context) {
    final chosen = controller.selected?.tag == profile.tag, saved = controller.settings.favorites.contains(profile.tag);
    final large = MediaQuery.textScalerOf(context).scale(16) > 21, name = strings.routeName(profile);
    final title = Text(
      name,
      maxLines: large ? null : 2,
      overflow: large ? null : TextOverflow.ellipsis,
      style: Font.strong.copyWith(fontSize: 15.5, fontWeight: FontWeight(chosen ? 560 : 450)),
    );
    final ping = PingText(ping: controller.pingOf(profile), strings: strings);
    void choose() {
      unawaited(controller.select(profile));
      if (!embedded) unawaited(Navigator.of(context).maybePop());
    }

    final bookmark = Pressable(
      onTap: () => unawaited(controller.toggleFavorite(profile)),
      label: '${saved ? strings.unsaveLocation : strings.saveLocation}: $name',
      toggled: saved,
      radius: 14,
      builder: (_, hovered) => SizedBox(
        width: 44,
        height: 48,
        child: Center(
          child: GlyphIcon(
            saved ? Glyph.bookmarkFilled : Glyph.bookmark,
            size: 18,
            color: saved
                ? Ice.accent
                : hovered
                ? Ice.text
                : Ice.dim,
          ),
        ),
      ),
    );
    final pin = GlyphButton(
      glyph: Glyph.pin,
      label: '${controller.settings.pinned == profile.tag ? strings.unpin : strings.pin}: $name',
      color: controller.settings.pinned == profile.tag ? Ice.accent : Ice.dim,
      onTap: () => unawaited(controller.pin(profile)),
    );
    if (large) {
      // At 200%, route names own a full line. Independent bookmark and pin controls sit
      // by the latency below, rather than narrowing the word to a few characters.
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 4),
        child: DecoratedBox(
          decoration: BoxDecoration(borderRadius: BorderRadius.circular(14), color: (chosen ? Ice.raise : Ice.none).onSurface(context)),
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 4, horizontal: 6),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Pressable(
                  label: name,
                  selected: chosen,
                  radius: 10,
                  onTap: choose,
                  builder: (context, hovered) => ConstrainedBox(
                    constraints: const BoxConstraints(minHeight: 48),
                    child: Align(alignment: Alignment.centerLeft, child: title),
                  ),
                ),
                Row(
                  children: [
                    if (chosen) ...[const GlyphIcon(Glyph.check, size: 16, color: Ice.accent), const SizedBox(width: 6)],
                    Expanded(child: ping),
                    const SizedBox(width: 2),
                    bookmark,
                    if (showPin && saved) pin,
                  ],
                ),
              ],
            ),
          ),
        ),
      );
    }
    return Row(
      children: [
        Expanded(
          child: Pressable(
            onTap: choose,
            label: name,
            selected: chosen,
            radius: 14,
            builder: (context, hovered) => AnimatedContainer(
              duration: Motion.of(context, Motion.quick),
              constraints: const BoxConstraints(minHeight: 48),
              padding: const EdgeInsets.fromLTRB(10, 8, 10, 8),
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(14),
                color:
                    (chosen
                            ? Ice.raise
                            : hovered
                            ? Ice.line
                            : Ice.none)
                        .onSurface(context),
              ),
              child: Row(
                children: [
                  SizedBox(
                    width: 24,
                    child: Align(
                      alignment: Alignment.centerLeft,
                      child: chosen ? const GlyphIcon(Glyph.check, size: 17, color: Ice.accent) : null,
                    ),
                  ),
                  Expanded(child: title),
                  const SizedBox(width: 8),
                  ping,
                ],
              ),
            ),
          ),
        ),
        const SizedBox(width: 2),
        bookmark,
        if (showPin && saved) pin,
      ],
    );
  }
}

/// Измеренная задержка: число и пять ламелей рядом, чем их больше, тем быстрее ответ.
/// «Измеряем», «Нет данных» и «Недоступен» остаются словами. [quiet] молчит, пока замера не было.
class PingText extends StatelessWidget {
  const PingText({super.key, required this.ping, required this.strings, this.quiet = false, this.slats = true});

  final Ping ping;
  final Strings strings;
  final bool quiet;
  final bool slats;

  static int _slats(int milliseconds) => math.max(1, 5 - [60, 110, 180, 300].where((limit) => milliseconds > limit).length);

  @override
  Widget build(BuildContext context) {
    final value = ping.milliseconds;
    if (ping.state != PingState.reached) {
      final (word, tone) = switch (ping.state) {
        PingState.measuring => (strings.measuring, Ice.dim),
        PingState.silent => (strings.offline, Ice.bad),
        _ => (quiet ? '' : strings.noData, Ice.dim),
      };
      return word.isEmpty ? const SizedBox.shrink() : Text(word, style: Font.small.copyWith(color: tone.onSurface(context)));
    }
    final tone = value <= 180 ? Ice.ok : (value <= 300 ? Ice.accent : Ice.muted);
    final latency = Text(fill(strings.milliseconds, {'value': value}), style: Font.count.copyWith(color: Ice.text.onSurface(context)));
    // Numeric latency remains readable at 200%. The redundant five-slat meter gives way
    // before text wraps; neither the digits nor the unit are clipped in a narrow route row.
    if (!slats || compactType(context)) return latency;
    return Wrap(
      spacing: 8,
      runSpacing: 2,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        Slats(filled: _slats(value), total: 5, color: tone, height: 11, width: 2, gap: 2),
        latency,
      ],
    );
  }
}

/// Общая рамка вторых экранов: назад, название, действие и прокрутка.
class ScreenFrame extends StatelessWidget {
  const ScreenFrame({super.key, required this.title, required this.strings, required this.children, this.action, this.width = 520});

  final String title;
  final Strings strings;
  final List<Widget> children;
  final Widget? action;

  /// Наибольшая ширина содержимого.
  final double width;

  @override
  Widget build(BuildContext context) {
    final stacked = MediaQuery.sizeOf(context).width <= 480 && MediaQuery.textScalerOf(context).scale(16) > 21;
    final side = math.max(20.0, (MediaQuery.sizeOf(context).width - width) / 2);
    // Клавиатура закрывает низ списка: прокрутка должна доставать и до закрытого.
    final bottom = math.max(MediaQuery.paddingOf(context).bottom, MediaQuery.viewInsetsOf(context).bottom);
    return SafeArea(
      bottom: false,
      child: Column(
        children: [
          Padding(
            padding: EdgeInsets.fromLTRB(side - 11, 10, side, 10),
            child: Row(
              children: [
                GlyphButton(glyph: Glyph.back, label: strings.back, onTap: () => unawaited(Navigator.of(context).maybePop())),
                const SizedBox(width: 6),
                Expanded(
                  child: Semantics(
                    header: true,
                    child: Text(title, maxLines: 1, overflow: TextOverflow.ellipsis, style: Font.display.copyWith(fontSize: 25)),
                  ),
                ),
                if (!stacked && action != null) ...[const SizedBox(width: 10), action!],
              ],
            ),
          ),
          Expanded(
            child: ListView(
              padding: EdgeInsets.fromLTRB(side, 6, side, 24 + bottom),
              children: [
                if (stacked && action != null) Padding(padding: const EdgeInsets.only(bottom: 12), child: action),
                ...children,
              ],
            ),
          ),
        ],
      ),
    );
  }
}
