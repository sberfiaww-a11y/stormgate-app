import 'dart:async';

import 'package:flutter/widgets.dart';

import '../core/format.dart';
import '../core/profiles.dart';
import '../l10n/strings.dart';
import '../state/controller.dart';
import 'controls.dart';
import 'glyphs.dart';
import 'theme.dart';

/// Четыре группы в порядке сервиса, внутри каждой её профили. Статус группы считается только по собственному замеру.
class LocationsScreen extends StatefulWidget {
  const LocationsScreen({super.key, required this.controller});

  final AppController controller;

  @override
  State<LocationsScreen> createState() => _LocationsScreenState();
}

class _LocationsScreenState extends State<LocationsScreen> {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) unawaited(widget.controller.measure());
    });
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: widget.controller,
        builder: (context, _) {
          final controller = widget.controller, strings = Strings.of(controller.language);
          return ScreenFrame(
            title: strings.locations,
            strings: strings,
            action: IceButton(
              text: controller.measuring ? strings.measuring : strings.measure,
              label: strings.measureLabel,
              glyph: Glyph.signal,
              compact: true,
              busy: controller.measuring,
              onTap: () => unawaited(controller.measure()),
            ),
            children: [
              for (final group in LocationGroup.values)
                Padding(padding: const EdgeInsets.only(bottom: 12), child: GroupCard(controller: controller, group: group, strings: strings)),
              Padding(
                padding: const EdgeInsets.fromLTRB(6, 4, 6, 0),
                child: Text(strings.measureNote, style: Font.small),
              ),
            ],
          );
        },
      );
}

class GroupCard extends StatelessWidget {
  const GroupCard({super.key, required this.controller, required this.group, required this.strings});

  final AppController controller;
  final LocationGroup group;
  final Strings strings;

  @override
  Widget build(BuildContext context) {
    final profiles = controller.profiles?.of(group) ?? const <ServerProfile>[];
    final state = controller.stateOf(group);
    final (text, color) = switch (state) {
      GroupState.online => (strings.online, Ice.ok),
      GroupState.offline => (strings.offline, Ice.bad),
      GroupState.checking => (strings.checking, Ice.muted),
      GroupState.unknown => (strings.unknown, Ice.muted),
    };
    return Glass(
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 8),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Semantics(
          header: true,
          container: true,
          child: Row(children: [
            FlagIcon(group, size: 32),
            const SizedBox(width: 13),
            Expanded(child: BoltText(group.title, style: Font.title.copyWith(fontSize: 18))),
            const SizedBox(width: 10),
            StateDot(color: color, live: state == GroupState.online),
            const SizedBox(width: 8),
            Text(text, style: Font.strong.copyWith(fontSize: 14, color: color)),
          ]),
        ),
        const SizedBox(height: 8),
        for (final profile in profiles) ...[
          const Divider(),
          _ProfileRow(controller: controller, profile: profile, strings: strings),
        ],
      ]),
    );
  }
}

class _ProfileRow extends StatelessWidget {
  const _ProfileRow({required this.controller, required this.profile, required this.strings});

  final AppController controller;
  final ServerProfile profile;
  final Strings strings;

  @override
  Widget build(BuildContext context) {
    final chosen = controller.selected?.tag == profile.tag;
    return Pressable(
      onTap: () {
        unawaited(controller.select(profile));
        unawaited(Navigator.of(context).maybePop());
      },
      label: profile.title,
      selected: chosen,
      radius: 12,
      scale: 0.985,
      builder: (context, hovered) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 13),
        child: Row(children: [
          AnimatedContainer(
            duration: Motion.quick,
            width: 22,
            height: 22,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: chosen ? Ice.pearlTop : const Color(0x00000000),
              border: Border.all(color: chosen ? Ice.pearlTop : hovered ? Ice.edgeHigh : Ice.toneEdge, width: 1.4),
            ),
            child: chosen ? const GlyphIcon(Glyph.check, size: 14, color: Ice.onPearl) : null,
          ),
          const SizedBox(width: 13),
          Expanded(
            child: Text(profile.title,
                maxLines: 1, overflow: TextOverflow.ellipsis, style: Font.strong.copyWith(color: chosen ? Ice.text : const Color(0xFFD6DFEC))),
          ),
          const SizedBox(width: 10),
          PingText(ping: controller.pingOf(profile), strings: strings),
        ]),
      ),
    );
  }
}

/// Задержка профиля. [quiet] не показывает прочерк там, где измерения ещё не было.
class PingText extends StatelessWidget {
  const PingText({super.key, required this.ping, required this.strings, this.quiet = false});

  final Ping ping;
  final Strings strings;
  final bool quiet;

  @override
  Widget build(BuildContext context) {
    final value = ping.milliseconds;
    return switch (ping.state) {
      PingState.measuring => const Spinner(size: 15, color: Ice.muted),
      PingState.unknown => Text(quiet ? '' : '—', style: Font.small),
      PingState.silent => Text(strings.offline, style: Font.strong.copyWith(fontSize: 14, color: Ice.bad)),
      PingState.reached => Text(
          fill(strings.milliseconds, {'value': value}),
          style: Font.strong.copyWith(
            fontSize: 14.5,
            color: value < 150 ? Ice.ok : value < 350 ? Ice.ice : Ice.muted,
            fontFeatures: const [FontFeature.tabularFigures()],
          ),
        ),
    };
  }
}

/// Общая рамка вторых экранов: назад, название, действие и прокрутка.
class ScreenFrame extends StatelessWidget {
  const ScreenFrame({super.key, required this.title, required this.strings, required this.children, this.action});

  final String title;
  final Strings strings;
  final List<Widget> children;
  final Widget? action;

  @override
  Widget build(BuildContext context) => SafeArea(
        bottom: false,
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 480),
            child: Column(children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(18, 14, 18, 12),
                child: Row(children: [
                  GlyphButton(glyph: Glyph.back, label: strings.back, onTap: () => unawaited(Navigator.of(context).maybePop())),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Semantics(
                      header: true,
                      child: Text(title, maxLines: 1, overflow: TextOverflow.ellipsis, style: Font.display.copyWith(fontSize: 23)),
                    ),
                  ),
                  if (action != null) ...[const SizedBox(width: 10), action!],
                ]),
              ),
              Expanded(
                child: ListView(
                  padding: EdgeInsets.fromLTRB(18, 4, 18, 24 + MediaQuery.paddingOf(context).bottom),
                  children: children,
                ),
              ),
            ]),
          ),
        ),
      );
}
