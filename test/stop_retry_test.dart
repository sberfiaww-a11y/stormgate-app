import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:stormgate/l10n/strings.dart';
import 'package:stormgate/platform/engine.dart';
import 'package:stormgate/state/controller.dart';
import 'package:stormgate/ui/gate.dart';
import 'package:stormgate/ui/power_button.dart';

import 'render_ux_preview.dart' show Preview;
import 'support.dart';

Future<Bench> online() async {
  final bench = Bench();
  addTearDown(bench.controller.dispose);
  await bench.boot();
  await bench.controller.connect();
  await Bench.calm();
  expect(bench.controller.link, LinkState.on);
  return bench;
}

void main() {
  test('manual stop error never invents OFF or verified ON; a second stop works', () async {
    final b = await online(), c = b.controller;
    final failed = b.engine.holdStop = Completer<void>();
    final stopping = c.toggle();
    await c.toggle();
    expect(b.engine.stops, 1, reason: 'ignore double tap while request is pending');
    failed.completeError(PlatformException(code: 'coreFailed'));
    await stopping;
    await Bench.calm();
    expect((c.link, c.canRetryStop, c.routeVerified), (LinkState.stopping, true, false));
    expect(c.notice.value?.code, NoticeCode.stopUnconfirmed);
    expect(b.engine.described['retryStop'], 'true');
    b.engine.emit(const EngineEvent(LinkState.on)); // delayed, not a stop acknowledgement
    await Bench.calm();
    expect(c.canRetryStop, isTrue);
    b.engine.holdStop = null;
    await c.toggle();
    await Bench.calm();
    expect((c.link, c.canRetryStop), (LinkState.off, false));
    expect((b.engine.stops, b.engine.started.length), (2, 1));
  });

  test('late OFF clears the retry; queued stop-only tray action cannot reconnect', () async {
    final b = await online(), c = b.controller;
    final failed = b.engine.holdStop = Completer<void>();
    final stopping = c.disconnect();
    failed.completeError(PlatformException(code: 'coreFailed'));
    expect(await stopping, isFalse);
    expect(c.canRetryStop, isTrue);
    b.engine.emit(const EngineEvent(LinkState.off));
    await Bench.calm();
    b.engine.command(EngineCommand.disconnect);
    await Bench.calm();
    expect((c.link, c.canRetryStop, b.engine.started.length), (LinkState.off, false, 1));
  });

  test('OFF before a durable opt-out failure stays OFF, but does not mask the error', () async {
    final b = await online(), c = b.controller;
    final failed = b.engine.holdStop = Completer<void>();
    final stopping = c.disconnect();
    b.engine.emit(const EngineEvent(LinkState.off));
    await Bench.calm();
    failed.completeError(PlatformException(code: 'coreFailed'));
    expect(await stopping, isFalse);
    expect((c.link, c.canRetryStop, c.notice.value?.code), (LinkState.off, false, NoticeCode.notSaved));
    expect(b.engine.started, hasLength(1));
  });

  testWidgets('a displayed retry action remains stop-only when the native OFF arrives before tap', (tester) async {
    final p = await Preview.open(tester, 'stop-retry-action');
    await p.reach('stop-unconfirmed');
    final retry = tester.widget<PowerButton>(find.byType(PowerButton)).onTap;
    expect(retry, isNotNull);
    p.bench.engine.emit(const EngineEvent(LinkState.off));
    await p.settle();
    retry!();
    await p.settle();
    expect((p.bench.controller.link, p.bench.engine.started.length), (LinkState.off, 1));
    await p.close();
  });

  for (final overGate in [false, true]) {
    testWidgets('stop pointer action cannot become connect on release (gate=$overGate)', (tester) async {
      final p = await Preview.open(tester, 'stop-pointer');
      await p.reach('stop-unconfirmed');
      final power = tester.widget<PowerButton>(find.byType(PowerButton));
      final point = overGate
          ? tester.getTopLeft(find.byType(GateScene)) + power.frame.touch.center
          : tester.getCenter(find.text(Strings.russian.retry).first);
      final pointer = await tester.startGesture(point);
      await tester.pump(const Duration(milliseconds: 150));
      p.bench.engine.emit(const EngineEvent(LinkState.off));
      await p.settle();
      expect(p.bench.controller.link, LinkState.off);
      expect(find.text(Strings.russian.connect), findsOneWidget);
      await pointer.up();
      await p.settle();
      expect((p.bench.controller.link, p.bench.engine.started.length), (LinkState.off, 1));
      await tester.tapAt(point); // a new, deliberate Connect gesture is still allowed
      await p.settle();
      expect((p.bench.controller.link, p.bench.engine.started.length), (LinkState.on, 2));
      await p.close();
    });
  }

  testWidgets('missing native reply unlocks retry after the bounded wait, not a new connection', (tester) async {
    final b = (await tester.runAsync(online))!, c = b.controller;
    final held = b.engine.holdStop = Completer<void>();
    final stopping = c.disconnect();
    await tester.pump(const Duration(seconds: 16));
    expect(await stopping, isFalse);
    expect((c.link, c.canRetryStop, b.engine.started.length), (LinkState.stopping, true, 1));
    held.complete(); // native eventually acknowledges the original stop
    await tester.pump();
    expect((c.link, c.canRetryStop), (LinkState.off, false));
  });

  test('failed native stop does not authorize clearing the account or a replacement', () async {
    final b = await online(), c = b.controller;
    final failed = b.engine.holdStop = Completer<void>();
    final clearing = c.signOut();
    await Bench.calm();
    failed.completeError(PlatformException(code: 'coreFailed'));
    expect(await clearing, isFalse);
    expect(b.settings.value.logoutPending, isTrue);
    expect(b.vault.values.containsKey('session'), isTrue);
    expect(b.engine.forgotten, isFalse);
    expect(b.engine.started, hasLength(1));
  });
}
