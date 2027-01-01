import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:stormgate/core/core_api.dart';
import 'package:stormgate/core/core_config.dart';
import 'package:stormgate/core/profiles.dart';
import 'package:stormgate/platform/engine.dart';
import 'package:stormgate/state/controller.dart';

import 'support.dart';

class _SelectorServer {
  _SelectorServer(this.server);
  final HttpServer server;
  final blocked = Completer<void>(), release = Completer<void>();
  final List<String> writes = [];
  String? active;
  bool holdNext = false;

  static Future<_SelectorServer> open() async {
    final result = _SelectorServer(await HttpServer.bind(InternetAddress.loopbackIPv4, 0));
    result.server.listen((request) => unawaited(result.handle(request)));
    return result;
  }

  Future<void> handle(HttpRequest request) async {
    final response = request.response, path = request.uri.pathSegments;
    try {
      if (request.method == 'PUT' && path.length == 2 && path.first == 'proxies') {
        final tag = (jsonDecode(await utf8.decodeStream(request)) as Map)['name'] as String;
        writes.add(tag);
        if (holdNext) {
          holdNext = false;
          blocked.complete();
          await release.future;
        }
        // Even a timed-out/disconnected caller cannot undo a mutation the server already accepted.
        active = tag;
        response.statusCode = 204;
      } else if (path.last == 'delay') {
        response.write('{"delay":35}');
      } else if (path.first == 'version') {
        response.write('{}');
      }
      await response.close();
    } on Exception {
      // The old client may have discarded the channel after the server-side mutation.
    }
  }

  Future<void> close() async {
    if (!release.isCompleted) release.complete();
    await server.close(force: true);
  }
}

Future<void> until(bool Function() condition, {Duration limit = const Duration(seconds: 6)}) async {
  final watch = Stopwatch()..start();
  while (!condition() && watch.elapsed < limit) {
    await Future<void>.delayed(const Duration(milliseconds: 20));
  }
  expect(condition(), isTrue);
}

AppController controllerFixture({
  required FakeEngine engine,
  required FakeServer server,
  required MemoryVault vault,
  required Future<int> Function() port,
  CoreControl Function(ControlPort)? core,
}) {
  server.on('/fixture-token-1', [reply('subscription_full')]);
  vault.values['session'] = jsonEncode(fixture('exchange_ok')['body']);
  return AppController(
    engine: engine,
    vault: vault,
    http: server.send,
    apiBase: 'https://sub.stormgate.test',
    settingsStore: (_) => MemorySettings(),
    clock: () => DateTime.utc(2026, 12, 31, 12, 0, 9),
    settle: Duration.zero,
    port: port,
    core: core ?? CoreApi.new,
  );
}

class _PrepareFailure extends FakeEngine {
  @override
  Future<bool> prepare(TunnelMode mode) async => throw PlatformException(code: 'fixture');
}

class _DelegatedFailure extends FakeEngine {
  @override
  Future<void> start(StartRequest request) async {
    started.add(request);
    throw PlatformException(code: 'fixture');
  }
}

class _HeldSelector extends FakeCore {
  Completer<bool>? next;
  @override
  Future<bool> select(String group, String tag) async {
    chosen.add(tag);
    final waiting = next;
    next = null;
    return await (waiting?.future ?? Future.value(true));
  }
}

void main() {
  test('selector timeout cannot certify a newer choice while the old accepted write can still apply', () async {
    final old = await _SelectorServer.open(), next = await _SelectorServer.open();
    addTearDown(old.close);
    addTearDown(next.close);
    final engine = FakeEngine();
    var portCalls = 0;
    final c = controllerFixture(engine: engine, server: FakeServer(), vault: MemoryVault(),
      port: () async => (portCalls++ == 0 ? old : next).server.port);
    addTearDown(c.dispose);
    await c.boot();
    await Bench.calm();
    await c.connect();
    await until(() => c.routeVerified);
    final a = c.selected!, b = c.profiles!.of(LocationGroup.finland).first;
    expect(old.active, a.tag);

    old.holdNext = true;
    await c.select(b);
    await old.blocked.future.timeout(const Duration(seconds: 3));
    await c.select(a);
    // The real CoreApi's default PUT timeout is three seconds. The old server
    // handler has received the mutation but deliberately has not applied it.
    await Future<void>.delayed(const Duration(milliseconds: 3350));
    await Bench.calm();
    old.release.complete();
    await until(() => old.active == b.tag);
    expect(c.routeVerified, isFalse);
    expect(c.routePhase, RoutePhase.unavailable);
    expect(old.writes, [a.tag, b.tag], reason: 'no more writes on an uncertain native generation');
    expect(engine.started, hasLength(1), reason: 'a failed local mutation is not permission to silently reconnect');

    await c.recheckRoute();
    await until(() => c.routeVerified);
    expect(next.active, a.tag);
    expect(engine.started, hasLength(2));
    expect(engine.stops, 1);
  });

  test('platform error before the native start restores a retryable OFF instead of a three-minute spinner', () async {
    final engine = _PrepareFailure();
    final c = controllerFixture(engine: engine, server: FakeServer(), vault: MemoryVault(),
      port: () async => 41001, core: (_) => FakeCore());
    addTearDown(c.dispose);
    await c.boot();
    await Bench.calm();
    await c.connect();
    expect(c.link, LinkState.off);
    expect(c.notice.value?.code, NoticeCode.coreFailed);
    expect(engine.started, isEmpty);
  });


  test('a late uncertain selector from a stopped generation cannot taint its replacement', () async {
    final old = _HeldSelector(), b = Bench()..cores.add(old), c = b.controller;
    addTearDown(c.dispose);
    await b.boot();
    await c.connect();
    await Bench.calm();
    expect(c.routeVerified, isTrue);
    final mutation = old.next = Completer<bool>();
    await c.select(c.profiles!.of(LocationGroup.finland).first);
    await Bench.calm();
    expect(c.routePhase, RoutePhase.checking);
    await c.disconnect();
    b.cores.add(FakeCore());
    await c.connect();
    await Bench.calm();
    expect(c.routeVerified, isTrue);
    mutation.completeError(const SelectorUncertain());
    await Bench.calm();
    expect(c.routeVerified, isTrue);
    expect(b.engine.started, hasLength(2));
  });

  test('untyped error after delegating native start must seek confirmed cleanup', () async {
    final engine = _DelegatedFailure();
    final c = controllerFixture(engine: engine, server: FakeServer(), vault: MemoryVault(),
      port: () async => 41001, core: (_) => FakeCore());
    addTearDown(c.dispose);
    await c.boot();
    await Bench.calm();
    final held = engine.holdStop = Completer<void>();
    final start = c.connect();
    await Bench.calm();
    expect(c.link, LinkState.stopping);
    expect(engine.stops, 1);
    held.completeError(PlatformException(code: 'fixture-stop'));
    await start;
    expect(c.link, LinkState.stopping);
    expect(c.canRetryStop, isTrue);
    expect(c.routeVerified, isFalse);
    engine.holdStop = null;
    expect(await c.disconnect(), isTrue);
    expect(c.link, LinkState.off);
  });
}
