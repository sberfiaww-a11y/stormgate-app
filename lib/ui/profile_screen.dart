import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';

import '../config.dart';
import '../core/account.dart';
import '../core/core_config.dart';
import '../core/format.dart';
import '../core/settings.dart';
import '../l10n/strings.dart';
import '../state/controller.dart';
import 'controls.dart';
import 'glyphs.dart';
import 'locations_screen.dart' show ScreenFrame;
import 'overlay.dart';
import 'theme.dart';

class ProfileScreen extends StatelessWidget {
  const ProfileScreen({super.key, required this.controller});

  final AppController controller;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: controller,
        builder: (context, _) {
          final strings = Strings.of(controller.language);
          return ScreenFrame(
            title: strings.profile,
            strings: strings,
            children: [
              AccountCard(controller: controller, strings: strings),
              const SizedBox(height: 12),
              SettingsCard(controller: controller, strings: strings),
              const SizedBox(height: 12),
              _ServiceCard(controller: controller, strings: strings),
              const SizedBox(height: 12),
              IceButton(
                text: strings.signOut,
                glyph: Glyph.leave,
                look: ButtonLook.quiet,
                onTap: () => unawaited(_signOut(context, strings)),
              ),
              const SizedBox(height: 10),
              Text(fill(strings.version, {'version': appVersion}), textAlign: TextAlign.center, style: Font.small),
            ],
          );
        },
      );

  Future<void> _signOut(BuildContext context, Strings strings) async {
    final navigator = Navigator.of(context);
    final agreed = await ask(context,
        title: strings.signOutTitle, text: strings.signOutText, yes: strings.signOut, no: strings.cancel, danger: true);
    if (!agreed) return;
    await controller.signOut();
    navigator.popUntil((route) => route.isFirst);
  }
}

class AccountCard extends StatelessWidget {
  const AccountCard({super.key, required this.controller, required this.strings});

  final AppController controller;
  final Strings strings;

  @override
  Widget build(BuildContext context) {
    final account = controller.account;
    if (account == null) return const SizedBox.shrink();
    final russian = controller.russian, open = controller.hasAccess;
    final days = account.daysLeft(controller.now());
    final (status, color) = switch (account.state) {
      AccessState.paused => (strings.paused, Ice.bad),
      AccessState.deviceLimit => (strings.devicesFull, Ice.bad),
      _ when !open => (strings.expired, Ice.bad),
      _ when account.unlimited => (strings.unlimited, Ice.ok),
      _ => (fill(strings.left, {'days': formatDays(days, russian: russian)}), days <= 3 ? Ice.bad : Ice.ok),
    };
    final limit = account.deviceLimit;
    return Glass(
      night: true,
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(children: [
          Expanded(child: Text(account.name, maxLines: 2, overflow: TextOverflow.ellipsis, style: Font.title.copyWith(fontSize: 21))),
          const SizedBox(width: 12),
          StateDot(color: color),
          const SizedBox(width: 8),
          Flexible(child: Text(status, textAlign: TextAlign.end, style: Font.strong.copyWith(fontSize: 14, color: color))),
        ]),
        const SizedBox(height: 14),
        Row(children: [
          Expanded(child: _Fact(title: strings.tariff, value: account.tariff)),
          const SizedBox(width: 10),
          Expanded(
            child: _Fact(
              title: strings.devices,
              value: fill(strings.devicesOf, {'used': account.devices, 'limit': limit == 0 ? '∞' : limit}),
              share: limit == 0 ? null : (account.devices / limit).clamp(0.0, 1.0),
            ),
          ),
        ]),
        if (!account.unlimited) ...[
          const SizedBox(height: 10),
          Text(fill(strings.until, {'date': formatDate(account.expiresAt, russian: russian)}), style: Font.small),
        ],
        const SizedBox(height: 16),
        IceButton(
          text: strings.renew,
          look: ButtonLook.pearl,
          glyph: Glyph.crown,
          onTap: () => unawaited(controller.open(controller.session?.renewUrl ?? '')),
        ),
        const SizedBox(height: 10),
        IceButton(
          text: strings.refresh,
          glyph: Glyph.refresh,
          busy: controller.refreshing,
          onTap: () => unawaited(controller.refresh()),
        ),
      ]),
    );
  }
}

class _Fact extends StatelessWidget {
  const _Fact({required this.title, required this.value, this.share});

  final String title;
  final String value;
  final double? share;

  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.fromLTRB(14, 11, 14, 12),
        decoration: BoxDecoration(borderRadius: BorderRadius.circular(16), color: Ice.well, border: Border.all(color: Ice.line)),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(title, style: Font.small),
          const SizedBox(height: 3),
          Text(value, maxLines: 1, overflow: TextOverflow.ellipsis, style: Font.strong),
          if (share != null) ...[
            const SizedBox(height: 9),
            ClipRRect(
              borderRadius: BorderRadius.circular(2),
              child: SizedBox(
                height: 4,
                child: Stack(fit: StackFit.expand, children: [
                  const ColoredBox(color: Ice.toneHigh),
                  FractionallySizedBox(
                    alignment: Alignment.centerLeft,
                    widthFactor: share,
                    child: ColoredBox(color: share! >= 1 ? Ice.bad : Ice.cyan),
                  ),
                ]),
              ),
            ),
          ],
        ]),
      );
}

class SettingsCard extends StatefulWidget {
  const SettingsCard({super.key, required this.controller, required this.strings});

  final AppController controller;
  final Strings strings;

  @override
  State<SettingsCard> createState() => _SettingsCardState();
}

class _SettingsCardState extends State<SettingsCard> {
  /// `null`: в этой системе такой настройки нет.
  bool? _atLogin;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  Future<void> _load() async {
    final enabled = await widget.controller.engine.launchAtLogin();
    if (mounted) setState(() => _atLogin = enabled);
  }

  Future<void> _setAtLogin(bool enabled) async {
    setState(() => _atLogin = enabled);
    await widget.controller.engine.setLaunchAtLogin(enabled);
    await _load(); // показываем то, что действительно записала система
  }

  @override
  Widget build(BuildContext context) {
    final controller = widget.controller, strings = widget.strings, settings = controller.settings;
    final modes = controller.engine.modes;
    // Меняем то, что действует сейчас, а не то, что было при рисовании: два быстрых нажатия не отменят друг друга.
    void configure(AppSettings Function(AppSettings now) change) => unawaited(controller.configure(change(controller.settings)));
    return Glass(
      padding: const EdgeInsets.fromLTRB(18, 16, 18, 10),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Semantics(header: true, child: Text(strings.settings, style: Font.title)),
        const SizedBox(height: 6),
        SwitchRow(
          title: strings.autoConnect,
          note: strings.autoConnectNote,
          value: settings.autoConnect,
          onChanged: (value) => configure((now) => now.copyWith(autoConnect: value)),
        ),
        const Divider(),
        SwitchRow(
          title: strings.lanDirect,
          note: strings.lanDirectNote,
          value: settings.lanDirect,
          onChanged: (value) => configure((now) => now.copyWith(lanDirect: value)),
        ),
        if (_atLogin != null) ...[
          const Divider(),
          SwitchRow(
            title: strings.launchAtLogin,
            note: strings.launchAtLoginNote,
            value: _atLogin!,
            onChanged: (value) => unawaited(_setAtLogin(value)),
          ),
        ],
        const Divider(),
        const SizedBox(height: 14),
        if (modes.length > 1) ...[
          Text(strings.mode, style: Font.strong),
          const SizedBox(height: 9),
          Segments(
            titles: [strings.modeTun, strings.modeProxy],
            index: settings.mode == TunnelMode.tun ? 0 : 1,
            onChanged: (index) => configure((now) => now.copyWith(mode: index == 0 ? TunnelMode.tun : TunnelMode.proxy)),
          ),
          const SizedBox(height: 8),
          Text(settings.mode == TunnelMode.tun ? strings.modeTunNote : strings.modeProxyNote, style: Font.small),
          const SizedBox(height: 18),
        ],
        Text(strings.languageTitle, style: Font.strong),
        const SizedBox(height: 9),
        Segments(
          titles: const ['Русский', 'English'],
          index: controller.russian ? 0 : 1,
          onChanged: (index) => configure((now) => now.copyWith(language: index == 0 ? 'ru' : 'en')),
        ),
        const SizedBox(height: 10),
      ]),
    );
  }
}

class _ServiceCard extends StatelessWidget {
  const _ServiceCard({required this.controller, required this.strings});

  final AppController controller;
  final Strings strings;

  @override
  Widget build(BuildContext context) {
    final update = controller.update, support = controller.session?.supportUrl ?? '';
    return Glass(
      padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 6),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        if (support.isNotEmpty) ...[
          LinkRow(glyph: Glyph.headset, title: strings.support, onTap: () => unawaited(controller.open(support))),
          const Divider(),
        ],
        LinkRow(
          glyph: Glyph.down,
          title: update == null ? strings.updates : fill(strings.updateReady, {'version': update.version}),
          note: update?.notes[strings.code],
          onTap: () => unawaited(update == null ? controller.checkUpdate() : controller.open('${update.url}')),
        ),
        const Divider(),
        LinkRow(
          glyph: Glyph.document,
          title: strings.exportLog,
          note: strings.exportLogNote,
          onTap: () => unawaited(controller.exportJournal()),
        ),
        const Divider(),
        LinkRow(
          glyph: Glyph.lock,
          title: strings.licenses,
          onTap: () => unawaited(Navigator.of(context).push<void>(GlideRoute<void>(builder: (_) => LicensesScreen(controller: controller)))),
        ),
      ]),
    );
  }
}

/// Лицензии компонентов. Список собирает сама сборка, сведения о ядре добавлены вручную.
class LicensesScreen extends StatefulWidget {
  const LicensesScreen({super.key, required this.controller});

  final AppController controller;

  @override
  State<LicensesScreen> createState() => _LicensesScreenState();
}

class _LicensesScreenState extends State<LicensesScreen> {
  late final Future<List<(String, String)>> _entries = _collect();

  static Future<List<(String, String)>> _collect() async {
    final texts = <String, List<String>>{};
    await for (final entry in LicenseRegistry.licenses) {
      final text = entry.paragraphs.map((paragraph) => paragraph.text).join('\n\n');
      for (final package in entry.packages) {
        (texts[package] ??= []).add(text);
      }
    }
    final names = texts.keys.toList()..sort((a, b) => a.toLowerCase().compareTo(b.toLowerCase()));
    return [for (final name in names) (name, texts[name]!.join('\n\n———\n\n'))];
  }

  @override
  Widget build(BuildContext context) {
    final strings = Strings.of(widget.controller.language);
    return FutureBuilder<List<(String, String)>>(
      future: _entries,
      builder: (context, snapshot) => ScreenFrame(
        title: strings.licenses,
        strings: strings,
        children: [
          Glass(
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Text(strings.licensesText, style: Font.note.copyWith(fontSize: 15)),
              if (sourceUrl.isNotEmpty) ...[
                const SizedBox(height: 14),
                IceButton(text: strings.sourceCode, glyph: Glyph.document, onTap: () => unawaited(widget.controller.open(sourceUrl))),
              ],
            ]),
          ),
          const SizedBox(height: 12),
          if (!snapshot.hasData) const Padding(padding: EdgeInsets.all(24), child: Center(child: Spinner())),
          for (final (name, text) in snapshot.data ?? const <(String, String)>[]) _License(name: name, text: text),
        ],
      ),
    );
  }
}

class _License extends StatefulWidget {
  const _License({required this.name, required this.text});

  final String name;
  final String text;

  @override
  State<_License> createState() => _LicenseState();
}

class _LicenseState extends State<_License> {
  bool _open = false;

  @override
  Widget build(BuildContext context) => Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        LinkRow(
          glyph: Glyph.document,
          title: widget.name,
          onTap: () => setState(() => _open = !_open),
          trailing: AnimatedRotation(
            turns: _open ? 0.25 : 0,
            duration: Motion.quick,
            child: const GlyphIcon(Glyph.chevron, size: 17, color: Ice.muted),
          ),
        ),
        if (_open) Padding(padding: const EdgeInsets.only(bottom: 14), child: Text(widget.text, style: Font.small)),
        const Divider(),
      ]);
}
