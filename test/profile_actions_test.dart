import 'dart:async';
import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:stormgate/app.dart';
import 'package:stormgate/core/settings.dart';
import 'package:stormgate/core/http.dart';
import 'package:stormgate/l10n/strings.dart';
import 'package:stormgate/platform/engine.dart';
import 'package:stormgate/state/controller.dart';
import 'package:stormgate/ui/profile_screen.dart';
import 'package:stormgate/ui/startup_screen.dart';

import 'support.dart';

const ru = Strings.russian;
Future<void> _tick(WidgetTester t) async {
  await t.runAsync(Bench.calm);
  await t.pump();
  await t.pump(const Duration(milliseconds: 400));
}

void _viewport(WidgetTester t, {double scale = 1}) {
  t.view
    ..physicalSize = const Size(390, 844)
    ..devicePixelRatio = 1;
  t.platformDispatcher
    ..platformBrightnessTestValue = Brightness.light
    ..textScaleFactorTestValue = scale
    ..accessibilityFeaturesTestValue = const FakeAccessibilityFeatures(disableAnimations: true);
  addTearDown(t.view.reset);
  addTearDown(t.platformDispatcher.clearAllTestValues);
}

Future<void> _profile(WidgetTester t, Bench b) async {
  await t.runAsync(b.boot);
  await t.pumpWidget(StormGateApp(controller: b.controller));
  await _tick(t);
  await t.tap(find.bySemanticsLabel(ru.profile));
  await _tick(t);
  expect(find.byType(ProfileScreen), findsOneWidget);
}

Future<void> _tapText(WidgetTester t, String value) async {
  final target = find.text(value);
  if (target.evaluate().isEmpty) {
    final list = find.descendant(of: find.byType(ListView), matching: find.byType(Scrollable)).first;
    await t.scrollUntilVisible(target, 260, scrollable: list);
  }
  expect(target, findsOneWidget);
  await Scrollable.ensureVisible(t.element(target), alignment: 0.48, duration: Duration.zero);
  await t.pump();
  expect(target.hitTestable(), findsOneWidget, reason: 'the actual labelled action must be visible after scrolling');
  await t.tap(target);
  await _tick(t);
}

void main() {
  test('appearance storage is backward compatible and rejects unknown values', () {
    expect(AppSettings.decode('{}').appearance, AppearanceMode.system);
    expect(AppSettings.decode('{"appearance":"unknown"}').appearance, AppearanceMode.system);
    for (final mode in AppearanceMode.values) {
      final saved = const AppSettings().copyWith(appearance: mode);
      expect(AppSettings.decode(saved.encode()).appearance, mode);
    }
  });
  testWidgets('profile opens only the signed-in account device management URL', (t) async {
    _viewport(t);
    final b = Bench();
    await _profile(t, b);
    final expected = b.controller.session!.devicesUrl;
    expect(expected, 'https://t.me/fixture_gate_bot?start=app_devices');
    await _tapText(t, ru.manageDevices);
    expect(b.engine.opened, [expected]);
    expect(b.engine.started, isEmpty);
    await t.pumpWidget(const SizedBox());
    b.controller.dispose();
  });
  testWidgets('unlimited account has no renewal action on the profile', (t) async {
    _viewport(t);
    final b = Bench();
    final session = jsonDecode(b.vault.values['session']!) as Map<String, dynamic>;
    (session['account'] as Map)['unlimited'] = true;
    b.vault.values['session'] = jsonEncode(session);
    b.server.on('/fixture-token-1', [const NetworkFailure()]);
    await _profile(t, b);
    expect(b.controller.session!.renewUrl, isEmpty);
    expect(find.text(ru.renew), findsNothing);
    expect(b.engine.opened, isEmpty);
    await t.pumpWidget(const SizedBox());
    b.controller.dispose();
  });
  for (final state in ['disabled', 'device_limit']) {
    testWidgets('$state unlimited account hides the synthetic end date', (t) async {
      _viewport(t);
      final b = Bench();
      final session = jsonDecode(b.vault.values['session']!) as Map<String, dynamic>;
      (session['account'] as Map)
        ..['unlimited'] = true
        ..['state'] = state
        ..['expires_at'] = DateTime.utc(2099, 12, 31).millisecondsSinceEpoch ~/ 1000;
      b.vault.values['session'] = jsonEncode(session);
      b.server.on('/fixture-token-1', [const NetworkFailure()]);
      await _profile(t, b);
      expect(find.descendant(of: find.byType(AccountCard), matching: find.text(ru.unlimited)), findsOneWidget);
      expect(find.descendant(of: find.byType(AccountCard), matching: find.textContaining('2099')), findsNothing);
      expect(find.text(ru.renew), findsNothing);
      await t.pumpWidget(const SizedBox());
      b.controller.dispose();
    });
  }
  testWidgets('copy sends only the immutable shown redacted report to the local clipboard', (t) async {
    _viewport(t);
    final b = Bench(), c = b.controller;
    await _profile(t, b);
    c.journal.add('fixture-secret https://private.example/hidden-token 192.0.2.1');
    await _tapText(t, ru.diagnosticTitle);
    final frozen = t.widget<DiagnosticsScreen>(find.byType(DiagnosticsScreen)).report.text;
    for (final marker in ['fixture-secret', 'hidden-token', '192.0.2.1', 'fixture-token-1']) {
      expect(frozen, isNot(contains(marker)));
    }
    c.journal.add('Соединение установлено');
    final copies = <String>[];
    final messenger = t.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.setData') copies.add((call.arguments as Map)['text'] as String);
      return null;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(SystemChannels.platform, null));
    expect(copies, isEmpty);
    await _tapText(t, ru.copyReport);
    expect(copies, [frozen]);
    expect(find.text(ru.reportCopied), findsOneWidget);
    expect(b.engine.exported, isEmpty);
    expect(b.engine.opened, isEmpty);
    await t.pumpWidget(const SizedBox());
    c.dispose();
  });
  testWidgets('app theme choices persist and follow system only on System, without restarting a tunnel', (t) async {
    _viewport(t, scale: 2);
    final b = Bench(), c = b.controller;
    await _profile(t, b);
    await t.runAsync(c.connect);
    await _tick(t);
    expect(c.routeVerified, isTrue);
    Brightness applied() => MediaQuery.platformBrightnessOf(t.element(find.byType(ProfileScreen)));
    expect(applied(), Brightness.light);
    await _tapText(t, ru.appearanceNight);
    expect(b.settings.value.appearance, AppearanceMode.night);
    expect(applied(), Brightness.dark);
    t.platformDispatcher.platformBrightnessTestValue = Brightness.dark;
    await _tick(t);
    await _tapText(t, ru.appearanceDay);
    expect(applied(), Brightness.light);
    await _tapText(t, ru.appearanceSystem);
    expect(applied(), Brightness.dark);
    expect(b.settings.value.appearance, AppearanceMode.system);
    expect((b.engine.started.length, b.engine.stops, c.link, c.routeVerified), (1, 0, LinkState.on, true));
    expect(t.takeException(), isNull);
    await t.pumpWidget(const SizedBox());
    c.dispose();
  });
  testWidgets('a saved app theme applies to the cold-start screen while local account read continues', (t) async {
    _viewport(t);
    final b = Bench(), c = b.controller;
    b.settings.value = const AppSettings(appearance: AppearanceMode.night);
    final read = b.vault.holdRead = Completer<void>();
    await t.pumpWidget(StormGateApp(controller: c));
    await t.runAsync(() async {
      unawaited(c.boot());
      await Bench.calm();
    });
    await _tick(t);
    expect(c.bootStage, BootStage.account);
    expect(MediaQuery.platformBrightnessOf(t.element(find.byType(StartupScreen))), Brightness.dark);
    read.complete();
    await _tick(t);
    expect(c.booted, isTrue);
    await t.pumpWidget(const SizedBox());
    c.dispose();
  });
}
