import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:stormgate/app.dart';
import 'package:stormgate/core/core_config.dart';
import 'package:stormgate/core/http.dart';
import 'package:stormgate/core/settings.dart';
import 'package:stormgate/platform/engine.dart';
import 'package:stormgate/state/controller.dart';
import 'package:stormgate/ui/home_screen.dart';
import 'package:stormgate/ui/login_screen.dart';
import 'package:stormgate/ui/startup_screen.dart';

import 'support.dart';

Future<void> tick(WidgetTester t) async {
  await t.runAsync(Bench.calm);
  await t.pump();
}

void main() {
  test('cold start completes after actual local work, not a stalled subscription refresh', () async {
    final b = Bench(), c = b.controller;
    addTearDown(c.dispose);
    final subscription = Completer<HttpReply>();
    b.server.on('/fixture-token-1', [subscription]);
    final device = b.engine.holdDevice = Completer<void>(), attach = b.engine.holdAttach = Completer<void>();
    final boot = c.boot();
    expect(identical(boot, c.boot()), isTrue);
    await Bench.calm();
    expect(c.bootStage, BootStage.device);
    expect(c.booted, isFalse);
    expect(b.engine.devices, 1);
    expect(b.server.asked, isEmpty);
    final account = b.vault.holdRead = Completer<void>();
    device.complete();
    await Bench.calm();
    expect(c.bootStage, BootStage.account);
    expect(c.booted, isFalse);
    account.complete();
    await Bench.calm();
    expect(c.bootStage, BootStage.restore);
    expect(c.signedIn, isTrue);
    expect(b.engine.attachments, 1);
    expect(c.booted, isFalse);
    attach.complete();
    await boot;
    expect((c.bootStage, c.booted), (BootStage.ready, true));
    expect(c.refreshing, isTrue);
    expect(c.link, LinkState.off);
    subscription.complete(reply('subscription_full'));
    await Bench.calm();
    expect(c.refreshing, isFalse);
  });

  testWidgets('a timed-out vault read does not strand retries or accept its late response', (t) async {
    final b = Bench(), c = b.controller;
    addTearDown(c.dispose);
    final old = b.vault.holdNextRead = Completer<String?>();
    final first = c.boot();
    await t.pump();
    expect(c.bootStage, BootStage.account);
    await t.pump(const Duration(seconds: 16));
    await first;
    expect(c.bootStage, BootStage.failed);
    final retry = c.boot();
    await t.pump();
    await retry;
    expect(c.booted, isTrue);
    expect(c.signedIn, isTrue);
    old.complete(null);
    await t.pump();
    expect(c.signedIn, isTrue);
  });

  test('a retry after a late native failure reuses the bridge and installs only one command listener', () async {
    final b = Bench(system: CoreSystem.windows), c = b.controller;
    addTearDown(c.dispose);
    b.engine.failInitialLink = true;
    await c.boot();
    expect(c.bootStage, BootStage.failed);
    expect(c.booted, isFalse);
    b.engine.command(EngineCommand.toggle);
    await Bench.calm();
    expect(b.engine.started, isEmpty, reason: 'tray cannot start before boot is complete');
    b.engine.failInitialLink = false;
    await c.boot();
    await Bench.calm();
    expect(c.booted, isTrue);
    b.engine.command(EngineCommand.toggle);
    await Bench.calm();
    expect(b.engine.started, hasLength(1));
    expect(c.routeVerified, isTrue);
    expect(b.engine.stops, 0, reason: 'retry did not duplicate the command subscription');
  });

  test('Windows hide/show retains the session and pauses only screen traffic updates; Quit waits for Stop', () async {
    final b = Bench(system: CoreSystem.windows), c = b.controller;
    addTearDown(c.dispose);
    await b.boot();
    await c.connect();
    await Bench.calm();
    expect(c.routeVerified, isTrue);
    expect(b.core.speed.hasListener, isTrue);
    b.engine.command(EngineCommand.hidden);
    await Bench.calm();
    expect((c.link, c.routeVerified), (LinkState.on, true));
    expect(b.core.speed.hasListener, isFalse);
    expect(b.engine.stops, 0);
    expect(b.engine.exits, 0);
    b.engine.command(EngineCommand.shown);
    await Bench.calm();
    expect(b.core.speed.hasListener, isTrue);
    expect(b.engine.started, hasLength(1));
    final stopped = b.engine.holdStop = Completer<void>();
    b.engine.command(EngineCommand.quit);
    b.engine.command(EngineCommand.quit);
    b.engine.command(EngineCommand.toggle);
    await Bench.calm();
    expect(c.link, LinkState.stopping);
    expect(b.engine.stops, 1);
    expect(b.engine.exits, 0);
    expect(b.engine.described['ready'], 'false');
    expect(b.engine.described['state'], 'stopping');
    stopped.complete();
    await Bench.calm();
    expect((c.link, b.engine.exits), (LinkState.off, 1));
    expect(b.engine.started, hasLength(1));
  });

  test('explicit Quit suppresses delayed automatic connection while restoring subscription', () async {
    final b = Bench(system: CoreSystem.windows), c = b.controller;
    addTearDown(c.dispose);
    b.settings.value = const AppSettings(autoConnect: true);
    final response = Completer<HttpReply>();
    b.server.on('/fixture-token-1', [response]);
    await c.boot();
    await Bench.calm();
    expect(c.refreshing, isTrue);
    await c.quit();
    response.complete(reply('subscription_full'));
    await Bench.calm();
    expect(b.engine.exits, 1);
    expect(b.engine.started, isEmpty);
  });

  testWidgets('held initialization shows real stages; reduced motion cold cached start skips login passage', (t) async {
    final b = Bench(), c = b.controller;
    t.view
      ..physicalSize = const Size(390, 844)
      ..devicePixelRatio = 1;
    t.platformDispatcher.accessibilityFeaturesTestValue = const FakeAccessibilityFeatures(disableAnimations: true);
    addTearDown(t.view.reset);
    addTearDown(t.platformDispatcher.clearAllTestValues);
    final device = b.engine.holdDevice = Completer<void>(), attach = b.engine.holdAttach = Completer<void>();
    final subscription = Completer<HttpReply>();
    b.server.on('/fixture-token-1', [subscription]);
    await t.pumpWidget(StormGateApp(controller: c));
    await t.runAsync(() async {
      unawaited(c.boot());
      await Bench.calm();
    });
    await t.pump();
    expect(find.byType(StartupScreen), findsOneWidget);
    expect(find.text(StartupScreen.label(BootStage.device, 'ru')), findsOneWidget);
    expect(find.byType(HomeScreen), findsNothing);
    device.complete();
    await tick(t);
    expect(find.text(StartupScreen.label(BootStage.restore, 'ru')), findsOneWidget);
    attach.complete();
    await tick(t);
    expect(find.byType(StartupScreen), findsNothing);
    expect(find.byType(HomeScreen), findsOneWidget);
    expect(find.byType(LoginScreen), findsNothing);
    expect(c.refreshing, isTrue);
    subscription.complete(reply('subscription_full'));
    await tick(t);
    expect(t.takeException(), isNull);
    await t.pumpWidget(const SizedBox());
    c.dispose();
  });

  testWidgets('failed startup on 320px/200% exposes a usable Retry and returns directly to incoming login code', (t) async {
    final b = Bench(signedIn: false), c = b.controller;
    t.view
      ..physicalSize = const Size(320, 568)
      ..devicePixelRatio = 1;
    t.platformDispatcher.textScaleFactorTestValue = 2;
    t.platformDispatcher.platformBrightnessTestValue = Brightness.light;
    t.platformDispatcher.accessibilityFeaturesTestValue = const FakeAccessibilityFeatures(disableAnimations: true);
    addTearDown(t.view.reset);
    addTearDown(t.platformDispatcher.clearAllTestValues);
    b.engine.failInitialLink = true;
    b.engine.firstLink = 'stormgate://auth?code=A7K9M2';
    await t.pumpWidget(StormGateApp(controller: c));
    await t.runAsync(c.boot);
    await tick(t);
    expect(c.bootStage, BootStage.failed);
    expect(find.byType(StartupScreen), findsOneWidget);
    final retry = find.text('Повторить');
    expect(retry, findsOneWidget);
    expect(t.takeException(), isNull);
    b.engine.failInitialLink = false;
    await t.ensureVisible(retry);
    await t.tap(retry);
    await tick(t);
    expect(c.booted, isTrue);
    expect(find.byType(LoginScreen), findsOneWidget);
    expect(find.byType(StartupScreen), findsNothing);
    expect(t.takeException(), isNull);
    await t.pumpWidget(const SizedBox());
    c.dispose();
  });
}
