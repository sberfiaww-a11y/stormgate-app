import 'dart:async';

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
import 'glyphs.dart';
import 'locations_screen.dart';
import 'metel.dart';
import 'overlay.dart';
import 'power_button.dart';
import 'profile_screen.dart';
import 'theme.dart';

class HomeScreen extends StatelessWidget {
  const HomeScreen({super.key, required this.controller});

  final AppController controller;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: controller,
        builder: (context, _) {
          final strings = Strings.of(controller.language);
          return SafeArea(
            child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 480),
                child: CustomScrollView(slivers: [
                  SliverFillRemaining(
                    hasScrollBody: false,
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(18, 14, 18, 18),
                      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                        _Header(controller: controller, strings: strings),
                        const Spacer(),
                        const SizedBox(height: 14),
                        _Status(controller: controller, strings: strings),
                        const SizedBox(height: 4),
                        Center(
                          child: PowerButton(
                            state: controller.link,
                            label: controller.link == LinkState.off ? strings.connect : strings.disconnect,
                            onTap: controller.link == LinkState.stopping ? null : () => unawaited(controller.toggle()),
                          ),
                        ),
                        SessionPanel(controller: controller, strings: strings),
                        const Spacer(),
                        const SizedBox(height: 16),
                        LocationCard(controller: controller, strings: strings),
                        const SizedBox(height: 10),
                        AccountStrip(controller: controller, strings: strings),
                      ]),
                    ),
                  ),
                ]),
              ),
            ),
          );
        },
      );
}

class _Header extends StatelessWidget {
  const _Header({required this.controller, required this.strings});

  final AppController controller;
  final Strings strings;

  @override
  Widget build(BuildContext context) => Row(children: [
        const MetelBadge(size: 46),
        const SizedBox(width: 13),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            const BoltText('StormGate ⚡', style: Font.title),
            if (seasonWinter) Text(strings.newYear, style: Font.small.copyWith(color: Ice.ice)),
          ]),
        ),
        GlyphButton(
          glyph: Glyph.user,
          label: strings.profile,
          onTap: () => unawaited(Navigator.of(context).push<void>(GlideRoute<void>(builder: (_) => ProfileScreen(controller: controller)))),
        ),
      ]);
}

class _Status extends StatelessWidget {
  const _Status({required this.controller, required this.strings});

  final AppController controller;
  final Strings strings;

  @override
  Widget build(BuildContext context) {
    final silent = controller.link == LinkState.on && controller.routeSilent;
    final (title, hint, color) = switch (controller.link) {
      LinkState.off => (strings.stateOff, strings.hintOff, Ice.muted),
      LinkState.connecting => (strings.stateConnecting, strings.hintConnecting, Ice.cyan),
      LinkState.stopping => (strings.stateStopping, '', Ice.muted),
      LinkState.on when silent => (strings.stateOn, strings.hintSilent, Ice.bad),
      LinkState.on => (strings.stateOn, controller.activeMode == TunnelMode.proxy ? strings.hintProxy : strings.hintOn, Ice.ok),
    };
    return Semantics(
      liveRegion: true,
      container: true,
      child: Column(children: [
        AnimatedSwitcher(
          duration: Motion.quick,
          child: Row(key: ValueKey(title), mainAxisAlignment: MainAxisAlignment.center, children: [
            StateDot(color: color, live: controller.link == LinkState.on && !silent),
            const SizedBox(width: 11),
            Flexible(child: Text(title, style: Font.title.copyWith(fontSize: 22))),
          ]),
        ),
        const SizedBox(height: 5),
        AnimatedSwitcher(
          duration: Motion.quick,
          child: Text(hint, key: ValueKey(hint), textAlign: TextAlign.center, style: Font.note.copyWith(color: silent ? Ice.badInk : Ice.muted)),
        ),
      ]),
    );
  }
}

/// Таймер и скорость. Место под них занято всегда, поэтому экран не прыгает при подключении.
class SessionPanel extends StatelessWidget {
  const SessionPanel({super.key, required this.controller, required this.strings});

  final AppController controller;
  final Strings strings;

  @override
  Widget build(BuildContext context) {
    final since = controller.since;
    final on = controller.link == LinkState.on && since != null;
    return AnimatedOpacity(
      opacity: on ? 1 : 0,
      duration: Motion.calm,
      curve: Motion.ease,
      child: ExcludeSemantics(
        excluding: !on,
        child: Column(children: [
          SessionClock(since: on ? since : null, now: controller.now),
          const SizedBox(height: 14),
          ValueListenableBuilder<Traffic>(
            valueListenable: controller.traffic,
            builder: (context, traffic, _) => Row(children: [
              Expanded(child: _Speed(glyph: Glyph.down, title: strings.download, bytes: traffic.down, russian: controller.russian)),
              const SizedBox(width: 10),
              Expanded(child: _Speed(glyph: Glyph.up, title: strings.upload, bytes: traffic.up, russian: controller.russian)),
            ]),
          ),
        ]),
      ),
    );
  }
}

/// Часы сеанса. Каждая цифра меняется отдельно, поэтому в секунду движется только то, что изменилось.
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
    final still = Motion.reduced(context);
    return Semantics(
      container: true,
      label: text,
      excludeSemantics: true,
      child: Row(mainAxisAlignment: MainAxisAlignment.center, mainAxisSize: MainAxisSize.min, children: [
        for (final (place, sign) in text.split('').indexed)
          still || sign == ':'
              ? Text(sign, style: Font.clock)
              : AnimatedSwitcher(
                  duration: const Duration(milliseconds: 280),
                  switchInCurve: Motion.glide,
                  switchOutCurve: Curves.easeOut,
                  transitionBuilder: (child, animation) => FadeTransition(
                    opacity: animation,
                    child: SlideTransition(position: Tween<Offset>(begin: const Offset(0, 0.35), end: Offset.zero).animate(animation), child: child),
                  ),
                  child: Text(sign, key: ValueKey('$place$sign'), style: Font.clock),
                ),
      ]),
    );
  }
}

class _Speed extends StatelessWidget {
  const _Speed({required this.glyph, required this.title, required this.bytes, required this.russian});

  final Glyph glyph;
  final String title;
  final int bytes;
  final bool russian;

  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 15, vertical: 11),
        decoration: BoxDecoration(borderRadius: BorderRadius.circular(17), color: Ice.well, border: Border.all(color: Ice.line)),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            GlyphIcon(glyph, size: 14, color: Ice.cyan),
            const SizedBox(width: 7),
            Flexible(child: Text(title, maxLines: 1, overflow: TextOverflow.ellipsis, style: Font.small)),
          ]),
          const SizedBox(height: 3),
          TweenAnimationBuilder<double>(
            tween: Tween<double>(end: bytes.toDouble()),
            duration: Motion.reduced(context) ? Duration.zero : const Duration(milliseconds: 650),
            curve: Motion.ease,
            builder: (context, value, _) {
              final (amount, unit) = formatSpeed(value.round(), russian: russian);
              return Text.rich(
                TextSpan(children: [
                  TextSpan(text: amount, style: Font.figure),
                  TextSpan(text: ' $unit', style: Font.small),
                ]),
                maxLines: 1,
              );
            },
          ),
        ]),
      );
}

/// Выбранная локация. Нажатие открывает список.
class LocationCard extends StatelessWidget {
  const LocationCard({super.key, required this.controller, required this.strings});

  final AppController controller;
  final Strings strings;

  @override
  Widget build(BuildContext context) {
    final profile = controller.selected;
    if (profile == null) {
      return Glass(
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Text(strings.noProfiles, style: Font.note),
          const SizedBox(height: 14),
          IceButton(
            text: strings.refresh,
            glyph: Glyph.refresh,
            busy: controller.refreshing,
            onTap: () => unawaited(controller.refresh()),
          ),
        ]),
      );
    }
    return Pressable(
      onTap: () => unawaited(Navigator.of(context).push<void>(GlideRoute<void>(builder: (_) => LocationsScreen(controller: controller)))),
      label: '${strings.chooseLocation}: ${profile.group.title}, ${profile.title}',
      radius: 24,
      scale: 0.98,
      builder: (context, hovered) => Glass(
        night: true,
        padding: const EdgeInsets.fromLTRB(16, 15, 15, 15),
        child: Row(children: [
          AnimatedSwitcher(duration: Motion.quick, child: FlagIcon(profile.group, key: ValueKey(profile.group), size: 40)),
          const SizedBox(width: 14),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(profile.title, maxLines: 1, overflow: TextOverflow.ellipsis, style: Font.strong.copyWith(fontSize: 17)),
              const SizedBox(height: 2),
              BoltText(profile.group.title, style: Font.small),
            ]),
          ),
          const SizedBox(width: 10),
          ValueListenableBuilder<Map<String, Ping>>(
            valueListenable: controller.pings,
            builder: (context, _, _) => PingText(ping: controller.pingOf(profile), strings: strings, quiet: true),
          ),
          const SizedBox(width: 8),
          GlyphIcon(Glyph.chevron, size: 18, color: hovered ? Ice.text : Ice.muted),
        ]),
      ),
    );
  }
}

/// Срок и устройства одной строкой. Когда доступ закрыт, вместо них причина и путь к продлению.
class AccountStrip extends StatelessWidget {
  const AccountStrip({super.key, required this.controller, required this.strings});

  final AppController controller;
  final Strings strings;

  @override
  Widget build(BuildContext context) {
    final account = controller.account;
    if (account == null) return const SizedBox.shrink();
    final closed = !controller.hasAccess;
    final reason = switch (account.state) {
      AccessState.paused => strings.paused,
      AccessState.deviceLimit => strings.devicesFull,
      AccessState.active || AccessState.expired => strings.expired,
    };
    final update = controller.update;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      if (closed)
        Glass(
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Text(reason, style: Font.strong.copyWith(color: Ice.badInk)),
            const SizedBox(height: 12),
            IceButton(
              text: strings.renew,
              look: ButtonLook.pearl,
              glyph: Glyph.crown,
              onTap: () => unawaited(controller.open(controller.session?.renewUrl ?? '')),
            ),
          ]),
        )
      else
        Row(children: [
          Expanded(
            child: _Badge(
              glyph: Glyph.calendar,
              text: account.unlimited
                  ? strings.unlimited
                  : fill(strings.until, {'date': formatDate(account.expiresAt, russian: controller.russian)}),
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: _Badge(
              glyph: Glyph.device,
              text: fill(strings.devicesOf, {'used': account.devices, 'limit': account.deviceLimit == 0 ? '∞' : account.deviceLimit}),
              label: strings.devices,
            ),
          ),
        ]),
      if (update != null) ...[
        const SizedBox(height: 10),
        IceButton(
          text: fill(strings.updateReady, {'version': update.version}),
          glyph: Glyph.down,
          onTap: () => unawaited(controller.open('${update.url}')),
        ),
      ],
    ]);
  }
}

class _Badge extends StatelessWidget {
  const _Badge({required this.glyph, required this.text, this.label});

  final Glyph glyph;
  final String text;
  final String? label;

  @override
  Widget build(BuildContext context) => Semantics(
        label: label == null ? text : '$label: $text',
        excludeSemantics: true,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 11),
          decoration: BoxDecoration(borderRadius: BorderRadius.circular(15), color: Ice.glass, border: Border.all(color: Ice.edge)),
          child: Row(mainAxisAlignment: MainAxisAlignment.center, children: [
            GlyphIcon(glyph, size: 16, color: Ice.cyan),
            const SizedBox(width: 8),
            Flexible(child: Text(text, maxLines: 1, overflow: TextOverflow.ellipsis, style: Font.strong.copyWith(fontSize: 14.5))),
          ]),
        ),
      );
}
