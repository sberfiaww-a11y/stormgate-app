import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:stormgate/core/profiles.dart';
import 'package:stormgate/core/core_config.dart';
import 'package:stormgate/platform/engine.dart';
import 'package:stormgate/state/controller.dart';

import 'support.dart';

/// Every operation is synthetic. No ports, platform tunnels, internet, credentials or sleeps.
class _ScriptedCore extends FakeCore {
  Completer<bool>? readyGate;
  bool readyOk = true;
  Completer<bool>? selectGate;
  final probes = <(String, Completer<int?>)>[];
  @override
  Future<bool> ready() async {
    closed = false;
    return await (readyGate?.future ?? Future.value(readyOk));
  }

  @override
  Future<bool> select(String group, String tag) async {
    chosen.add(tag);
    final hold = selectGate;
    selectGate = null;
    return await (hold?.future ?? Future.value(knowsProfile));
  }

  @override
  Future<int?> delay(String tag) {
    final done = Completer<int?>();
    probes.add((tag, done));
    return done.future;
  }
}

Future<Bench> _fixture(_ScriptedCore core) async {
  final bench = Bench()..cores.add(core);
  bench.controller.systemLabels = (_) => {
    'on': 'Connected',
    'checking': 'Checking route',
    'silent': 'Not responding',
    'unavailable': 'Not verified',
  };
  await bench.boot();
  addTearDown(bench.controller.dispose);
  return bench;
}

void main() {
  test('an externally started native session can recover its late local handle without starting a VPN', () async {
    final b = Bench(), c = b.controller;
    await b.boot();
    addTearDown(c.dispose);
    final event = EngineEvent(LinkState.on, since: DateTime.utc(2026, 12, 31, 13));
    b.engine.emit(const EngineEvent(LinkState.connecting));
    b.engine.emit(event);
    await Bench.calm();
    expect((c.link, c.routePhase), (LinkState.on, RoutePhase.unavailable));
    expect(c.settings.lastConnected, isEmpty);
    final chosen = c.profiles!.of(LocationGroup.finland).first;
    await c.select(chosen);
    await Bench.calm();
    expect(c.routePhase, RoutePhase.unavailable, reason: 'a selection without a handle must not leave a permanent spinner');
    b.engine.running = RunningTunnel(
      event: EngineEvent(LinkState.on, since: event.since, configurationRevision: configurationRevision(c.profiles!)),
      control: const ControlPort(41001, 'fixture'),
    );
    c.setVisible(false);
    c.setVisible(true);
    await Bench.calm();
    expect((c.link, c.routePhase, c.since), (LinkState.on, RoutePhase.verified, event.since));
    expect(b.boundPorts, [41001]);
    expect(c.settings.lastConnected, chosen.tag);
    expect(b.engine.started, isEmpty);
    expect(b.engine.stops, 0);
  });

  test('recovering Android reattaches to its current native session, ignoring obsolete probe evidence', () async {
    final old = _ScriptedCore(), b = await _fixture(old), c = b.controller;
    await c.connect();
    await Bench.calm();
    final stale = old.probes.single.$2;
    final now = DateTime.utc(2026, 12, 31, 14);
    final next = _ScriptedCore();
    b.cores.add(next);
    b.engine.running = RunningTunnel(
      event: EngineEvent(LinkState.on, since: now, configurationRevision: configurationRevision(c.profiles!)),
      control: const ControlPort(41002, 'fixture-next'),
    );
    b.engine.emit(const EngineEvent(LinkState.connecting));
    b.engine.emit(EngineEvent(LinkState.on, since: now));
    await Bench.calm();
    expect(c.since, now);
    expect(b.boundPorts.last, 41002, reason: 'use the new native handle, never the cached pre-restart port');
    expect((c.routePhase, next.probes.length), (RoutePhase.checking, 1));
    stale.complete(10);
    await Bench.calm();
    expect(c.routeVerified, isFalse);
    next.probes.single.$2.complete(78);
    await Bench.calm();
    expect((c.routeVerified, c.pingOf(c.selected!).milliseconds), (true, 78));
    expect(b.engine.started, hasLength(1));
  });

  test('a contradictory catalogue sample triggers fresh selector+probe evidence, not a fake success', () async {
    final b = Bench(), c = b.controller;
    await b.boot();
    addTearDown(c.dispose);
    await c.connect();
    await Bench.calm();
    final tag = c.selected!.tag;
    expect(c.routeVerified, isTrue);
    b.core.delays[tag] = null;
    await c.measure();
    await Bench.calm();
    expect(c.routePhase, RoutePhase.silent);
    b.core.delays[tag] = 64;
    await c.measure();
    await Bench.calm();
    expect(c.routeVerified, isTrue);
    expect(b.core.chosen, [tag, tag, tag]);
    expect(b.engine.started, hasLength(1));
  });

  test('catalogue success and native ON never verify a route before ready, select and delay', () async {
    final core = _ScriptedCore()..readyGate = Completer<bool>();
    final b = await _fixture(core), c = b.controller;
    await c.measure();
    expect(c.pingOf(c.selected!).state, PingState.reached);
    await c.connect();
    await Bench.calm();
    expect((c.link, c.routePhase, c.routeVerified), (LinkState.on, RoutePhase.checking, false));
    expect(core.chosen, isEmpty);
    expect(c.diagnosticReport().text, contains('route: checking'));
    expect(b.engine.described['on'], 'Checking route');
    expect(b.engine.described['state'], 'on', reason: 'the OS stop action must still work');
    expect(c.settings.lastConnected, isEmpty);

    final switchAck = core.selectGate = Completer<bool>();
    core.readyGate!.complete(true);
    await Bench.calm();
    expect(core.chosen, [c.selected!.tag]);
    expect(core.probes, isEmpty);
    expect(c.routeVerified, isFalse);
    switchAck.complete(true);
    await Bench.calm();
    expect(core.probes.single.$1, c.selected!.tag);
    expect(c.diagnosticReport().text, isNot(contains('Соединение установлено')));
    core.probes.single.$2.complete(39);
    await Bench.calm();
    expect((c.routePhase, c.routeVerified, c.routeSilent), (RoutePhase.verified, true, false));
    expect(c.diagnosticReport().text, contains('route: reached'));
    expect(c.settings.lastConnected, c.selected!.tag);
    expect(b.engine.described['route'], 'verified');
    expect(b.engine.described['on'], 'Connected');
  });

  test('unready core is distinct from unreachable route; manual retry needs no restart', () async {
    final core = _ScriptedCore()..readyOk = false;
    final b = await _fixture(core), c = b.controller;
    await c.connect();
    await Bench.calm();
    expect((c.link, c.routePhase, c.routeSilent), (LinkState.on, RoutePhase.unavailable, false));
    expect(core.probes, isEmpty);
    expect(core.chosen, isEmpty);
    expect(c.diagnosticReport().text, contains('route: unverified'));
    expect(b.engine.described['on'], 'Not verified');
    core.readyOk = true;
    final retry = c.recheckRoute();
    await Bench.calm();
    expect(c.routePhase, RoutePhase.checking);
    core.probes.single.$2.complete(27);
    await retry;
    expect(c.routeVerified, isTrue);
    expect(b.engine.started, hasLength(1));
  });

  test('an unacknowledged selector has no route evidence even if its tag can answer', () async {
    final core = _ScriptedCore()..knowsProfile = false;
    final b = await _fixture(core), c = b.controller;
    await c.connect();
    await Bench.calm();
    expect(c.routePhase, RoutePhase.unavailable);
    expect(core.probes, isEmpty);
    expect(c.settings.lastConnected, isEmpty);
    expect(b.engine.started, hasLength(1));
  });

  test('silence is reported after all three failed probes; the same route can recover', () async {
    final core = _ScriptedCore();
    final b = await _fixture(core), c = b.controller;
    await c.connect();
    for (final result in <int?>[null, 0, -1]) {
      await Bench.calm();
      expect(c.routePhase, RoutePhase.checking);
      core.probes.last.$2.complete(result);
    }
    await Bench.calm();
    expect(c.routePhase, RoutePhase.silent);
    expect(b.engine.described['on'], 'Not responding');
    expect(c.diagnosticReport().text, contains('route: unreachable'));
    expect(c.settings.lastConnected, isEmpty);
    final retry = c.recheckRoute();
    await Bench.calm();
    core.probes.last.$2.complete(81);
    await retry;
    expect(c.routePhase, RoutePhase.verified);
    expect(c.pingOf(c.selected!).milliseconds, 81);
    expect(c.settings.lastConnected, c.selected!.tag);
  });

  test('route switches serialize selector writes and reject stale success even across A → B → A', () async {
    final core = _ScriptedCore();
    final b = await _fixture(core), c = b.controller;
    await c.connect();
    await Bench.calm();
    final a = c.selected!, f = c.profiles!.of(LocationGroup.finland).first;
    final original = core.probes.single.$2;
    final selection = core.selectGate = Completer<bool>();
    await c.select(f);
    await Bench.calm();
    expect(core.chosen, [a.tag, f.tag]);
    expect(c.routePhase, RoutePhase.checking);
    await c.select(a);
    await Bench.calm();
    expect(core.chosen, [a.tag, f.tag], reason: 'old selector write still in flight');
    original.complete(17);
    await Bench.calm();
    expect(c.routeVerified, isFalse);
    selection.complete(true);
    await Bench.calm();
    expect(core.chosen, [a.tag, f.tag, a.tag]);
    expect(core.probes.map((call) => call.$1), [a.tag, a.tag]);
    expect(c.settings.lastConnected, isEmpty);
    core.probes.last.$2.complete(92);
    await Bench.calm();
    expect(c.settings.lastConnected, a.tag);
    expect(c.pingOf(a).milliseconds, 92);
    expect(b.engine.stops, 0);
  });

  test('a late success cannot reopen a stopped session or verify a native reconnect', () async {
    final core = _ScriptedCore();
    final b = await _fixture(core), c = b.controller;
    await c.connect();
    await Bench.calm();
    final previous = core.probes.single.$2;
    b.engine.emit(const EngineEvent(LinkState.connecting));
    await Bench.calm();
    expect(c.routePhase, RoutePhase.none);
    b.engine.emit(EngineEvent(LinkState.on, since: DateTime.utc(2026, 12, 31, 13)));
    await Bench.calm();
    expect(c.routePhase, RoutePhase.checking);
    previous.complete(9);
    await Bench.calm();
    expect(c.routeVerified, isFalse);
    final current = core.probes.last.$2;
    await c.disconnect();
    await Bench.calm();
    current.complete(42);
    await Bench.calm();
    expect((c.link, c.routePhase), (LinkState.off, RoutePhase.none));
    expect(c.settings.lastConnected, isEmpty);
    expect(c.diagnosticReport().text, contains('route: not_checked'));
  });
}
