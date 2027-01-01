import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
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
      final account = AccountCard(controller: controller, strings: strings);
      final settings = SettingsCard(controller: controller, strings: strings);
      final service = _ServiceCard(controller: controller, strings: strings);
      final leave = [
        IceButton(text: strings.signOut, glyph: Glyph.leave, look: ButtonLook.quiet, onTap: () => unawaited(_signOut(context, strings))),
        const SizedBox(height: 8),
        Text(fill(strings.version, {'version': appVersion}), textAlign: TextAlign.center, style: Font.small.onSurface(context)),
      ];
      const gap = SizedBox(height: 12);
      if (!isWide(context)) {
        return ScreenFrame(title: strings.profile, strings: strings, children: [account, gap, settings, gap, service, gap, ...leave]);
      }
      Widget column(List<Widget> children) => Expanded(
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: children),
      );
      return ScreenFrame(
        title: strings.profile,
        strings: strings,
        width: 1000,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              column([account, gap, service]),
              const SizedBox(width: 12),
              column([settings, gap, ...leave]),
            ],
          ),
        ],
      );
    },
  );

  Future<void> _signOut(BuildContext context, Strings strings) async {
    final navigator = Navigator.of(context);
    final agreed = await ask(
      context,
      title: strings.signOutTitle,
      text: strings.signOutText,
      yes: strings.signOut,
      no: strings.cancel,
      danger: true,
    );
    if (!agreed) return;
    final cleared = await controller.signOut();
    if (cleared && navigator.mounted) navigator.popUntil((route) => route.isFirst);
  }
}

/// Подписка: сколько осталось, до какого числа, какие места заняты.
class AccountCard extends StatelessWidget {
  const AccountCard({super.key, required this.controller, required this.strings});

  final AppController controller;
  final Strings strings;

  @override
  Widget build(BuildContext context) {
    final account = controller.account;
    if (account == null) return const SizedBox.shrink();
    final open = controller.hasAccess, days = account.daysLeft(controller.now()), limit = account.deviceLimit;
    final (status, tone) = switch (account.state) {
      AccessState.paused => (strings.paused, Ice.bad),
      AccessState.deviceLimit => (strings.devicesFull, Ice.bad),
      _ when !open => (strings.expired, Ice.bad),
      _ => (strings.active, Ice.ok),
    };
    final until = account.unlimited
        ? strings.unlimited
        : fill(strings.until, {'date': formatDate(account.expiresAt, russian: controller.russian)});
    return Panel(
      padding: const EdgeInsets.fromLTRB(22, 22, 22, 22),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(account.name, maxLines: 2, overflow: TextOverflow.ellipsis, style: Font.title),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.end,
                  children: [
                    StateDot(color: tone),
                    const SizedBox(width: 8),
                    Flexible(
                      child: Text(
                        status,
                        textAlign: TextAlign.end,
                        style: Font.strong.copyWith(fontSize: 14.5, color: tone.onSurface(context)),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          if (open) ...[
            const SizedBox(height: 14),
            if (account.unlimited)
              Text(strings.unlimited, style: Font.hero.copyWith(fontSize: 38, letterSpacing: -1.5))
            else ...[
              FittedBox(
                fit: BoxFit.scaleDown,
                alignment: Alignment.centerLeft,
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.baseline,
                  textBaseline: TextBaseline.alphabetic,
                  children: [
                    Text(
                      '$days',
                      style: Font.hero.copyWith(
                        fontSize: 72,
                        height: 1,
                        fontWeight: const FontWeight(500),
                        letterSpacing: -4,
                        color: days <= 3 ? Ice.bad.onSurface(context) : null,
                      ),
                    ),
                    const SizedBox(width: 12),
                    Text(strings.daysLeft(days), style: Font.title),
                  ],
                ),
              ),
              Text(until, style: Font.note.onSurface(context)),
              const SizedBox(height: 14),
              _TermStrip(days: days, strings: strings),
            ],
          ] else ...[
            const SizedBox(height: 10),
            Text(until, style: Font.note.onSurface(context)),
          ],
          const SizedBox(height: 18),
          const Divider(),
          const SizedBox(height: 16),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: _Fact(title: strings.tariff, value: account.tariff),
              ),
              const SizedBox(width: 16),
              Expanded(
                child: _Fact(
                  title: strings.devices,
                  value: fill(strings.devicesOf, {'used': account.devices, 'limit': limit == 0 ? '∞' : limit}),
                  slats: limit > 0 && limit <= 12 ? (account.devices, limit) : null,
                ),
              ),
            ],
          ),
          const SizedBox(height: 20),
          if (account.state == AccessState.paused && (controller.session?.helpUrl ?? '').isNotEmpty) ...[
            IceButton(text: strings.support, look: ButtonLook.pearl, onTap: () => unawaited(controller.open(controller.session!.helpUrl))),
            const SizedBox(height: 10),
          ],
          if (controller.session?.renewUrl case final String renew when renew.isNotEmpty) ...[
            IceButton(text: strings.renew, look: ButtonLook.pearl, onTap: () => unawaited(controller.open(renew))),
            const SizedBox(height: 10),
          ],
          IceButton(text: strings.refresh, busy: controller.refreshing, onTap: () => unawaited(controller.refresh())),
          if (controller.session?.devicesUrl case final String manage when manage.isNotEmpty) ...[
            const SizedBox(height: 10),
            IceButton(text: strings.manageDevices, glyph: Glyph.device, onTap: () => unawaited(controller.open(manage))),
          ],
        ],
      ),
    );
  }
}

/// A thirty-day view, not an invented percentage of the subscription period.
class _TermStrip extends StatelessWidget {
  const _TermStrip({required this.days, required this.strings});
  final int days;
  final Strings strings;

  @override
  Widget build(BuildContext context) => Semantics(
    label: strings.coveredDays(days),
    container: true,
    excludeSemantics: true,
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [
            for (var i = 0; i < 30; i++)
              Container(
                width: 2.5,
                height: i % 5 == 0 ? 17 : 12,
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(2),
                  color: i < days
                      ? (days <= 3 ? Ice.bad : Ice.accent).onSurface(context)
                      : Ice.dim.onSurface(context).withValues(alpha: 0.32),
                ),
              ),
          ],
        ),
        const SizedBox(height: 5),
        Text(strings.nextMonth, style: Font.small.onSurface(context)),
      ],
    ),
  );
}

class _Fact extends StatelessWidget {
  const _Fact({required this.title, required this.value, this.slats});

  final String title;
  final String value;

  /// Занято и всего.
  final (int, int)? slats;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Text(title, style: Font.small.onSurface(context)),
      const SizedBox(height: 3),
      Row(
        children: [
          if (slats case (final used, final total)) ...[
            Slats(filled: used, total: total, height: 15, color: used >= total ? Ice.muted : Ice.accent),
            const SizedBox(width: 9),
          ],
          Flexible(
            child: Text(value, maxLines: 2, overflow: TextOverflow.ellipsis, style: Font.strong),
          ),
        ],
      ),
    ],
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
    return Panel(
      padding: const EdgeInsets.fromLTRB(22, 22, 22, 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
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
          const SizedBox(height: 16),
          if (modes.length > 1) ...[
            Text(strings.mode, style: Font.strong),
            const SizedBox(height: 9),
            Segments(
              titles: [strings.modeTun, strings.modeProxy],
              index: settings.mode == TunnelMode.tun ? 0 : 1,
              onChanged: (index) => configure((now) => now.copyWith(mode: index == 0 ? TunnelMode.tun : TunnelMode.proxy)),
            ),
            const SizedBox(height: 8),
            Text(settings.mode == TunnelMode.tun ? strings.modeTunNote : strings.modeProxyNote, style: Font.small.onSurface(context)),
            const SizedBox(height: 18),
          ],
          Text(strings.appearanceTitle, style: Font.strong),
          const SizedBox(height: 9),
          if (compactType(context))
            for (final (index, title) in [strings.appearanceSystem, strings.appearanceDay, strings.appearanceNight].indexed)
              Pressable(
                label: title,
                selected: index == settings.appearance.index,
                onTap: () => configure((now) => now.copyWith(appearance: AppearanceMode.values[index])),
                builder: (context, hovered) => ConstrainedBox(
                  constraints: const BoxConstraints(minHeight: 48),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
                    child: Row(
                      children: [
                        Expanded(child: Text(title, style: Font.strong)),
                        if (index == settings.appearance.index) const GlyphIcon(Glyph.check, color: Ice.accent),
                      ],
                    ),
                  ),
                ),
              )
          else
            Segments(
              titles: [strings.appearanceSystem, strings.appearanceDay, strings.appearanceNight],
              index: settings.appearance.index,
              onChanged: (index) => configure((now) => now.copyWith(appearance: AppearanceMode.values[index])),
            ),
          const SizedBox(height: 18),
          Text(strings.languageTitle, style: Font.strong),
          const SizedBox(height: 9),
          Segments(
            titles: const ['Русский', 'English'],
            index: controller.russian ? 0 : 1,
            onChanged: (index) => configure((now) => now.copyWith(language: index == 0 ? 'ru' : 'en')),
          ),
          const SizedBox(height: 10),
        ],
      ),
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
    return Panel(
      padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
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
            title: strings.diagnosticTitle,
            note: strings.exportLogNote,
            onTap: () {
              final report = controller.diagnosticReport();
              unawaited(
                Navigator.of(context).push<void>(
                  GlideRoute<void>(
                    builder: (_) => DiagnosticsScreen(controller: controller, report: report),
                  ),
                ),
              );
            },
          ),
          const Divider(),
          LinkRow(
            glyph: Glyph.lock,
            title: strings.licenses,
            onTap: () =>
                unawaited(Navigator.of(context).push<void>(GlideRoute<void>(builder: (_) => LicensesScreen(controller: controller)))),
          ),
        ],
      ),
    );
  }
}

/// The preview and the platform file picker receive exactly the same immutable bytes.
class DiagnosticsScreen extends StatefulWidget {
  const DiagnosticsScreen({super.key, required this.controller, required this.report});
  final AppController controller;
  final DiagnosticSnapshot report;

  @override
  State<DiagnosticsScreen> createState() => _DiagnosticsScreenState();
}

class _DiagnosticsScreenState extends State<DiagnosticsScreen> {
  bool? _copied;

  Future<void> _copy() async {
    var done = false;
    try {
      // Copy exactly the already-visible, immutable and allowlisted snapshot.
      // No automatic sharing or second fetch, even if account state later changes.
      await Clipboard.setData(ClipboardData(text: widget.report.text));
      done = true;
    } on Exception {
      // Clipboard is a local platform service and may be unavailable.
    }
    if (mounted) setState(() => _copied = done);
  }

  @override
  Widget build(BuildContext context) {
    final s = Strings.of(widget.controller.language), report = widget.report;
    return ScreenFrame(
      title: s.diagnosticTitle,
      strings: s,
      children: [
        Text(s.diagnosticNote, style: Font.note.onSurface(context)),
        const SizedBox(height: 16),
        Panel(
          child: Text(
            report.text,
            style: Font.note.copyWith(
              fontFamily: 'monospace',
              fontFamilyFallback: const ['Consolas', 'Courier New'],
              fontSize: 14,
              color: Ice.text.onSurface(context),
            ),
          ),
        ),
        const SizedBox(height: 16),
        IceButton(text: s.saveReport, glyph: Glyph.document, onTap: () => unawaited(widget.controller.exportJournal(report))),
        const SizedBox(height: 8),
        IceButton(text: s.copyReport, glyph: Glyph.paste, onTap: () => unawaited(_copy())),
        if (_copied case final bool done)
          Padding(
            padding: const EdgeInsets.only(top: 10),
            child: Semantics(
              liveRegion: true,
              child: Text(
                done ? s.reportCopied : s.reportCopyFailed,
                textAlign: TextAlign.center,
                style: Font.note.copyWith(color: (done ? Ice.ok : Ice.bad).onSurface(context)),
              ),
            ),
          ),
      ],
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
          Panel(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(strings.licensesText, style: Font.note.onSurface(context)),
                if (sourceUrl.isNotEmpty) ...[
                  const SizedBox(height: 14),
                  IceButton(text: strings.sourceCode, glyph: Glyph.document, onTap: () => unawaited(widget.controller.open(sourceUrl))),
                ],
              ],
            ),
          ),
          const SizedBox(height: 12),
          if (!snapshot.hasData)
            const Padding(
              padding: EdgeInsets.all(24),
              child: Center(child: Spinner()),
            ),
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
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      LinkRow(
        glyph: Glyph.document,
        title: widget.name,
        onTap: () => setState(() => _open = !_open),
        trailing: AnimatedRotation(
          turns: _open ? 0.5 : 0,
          duration: Motion.of(context, Motion.quick),
          child: const GlyphIcon(Glyph.more, size: 17, color: Ice.dim),
        ),
      ),
      if (_open)
        Padding(
          padding: const EdgeInsets.only(bottom: 14),
          child: Text(widget.text, style: Font.small.onSurface(context)),
        ),
      const Divider(),
    ],
  );
}
