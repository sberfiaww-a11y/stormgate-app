import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:stormgate/platform/engine.dart';
import 'package:stormgate/state/controller.dart';

import 'support.dart';

void main() {
  test('an expiring local account stops its owned tunnel when the pending route result returns', () async {
    final b = Bench(), c = b.controller;
    addTearDown(c.dispose);
    await b.boot();
    await c.connect();
    await Bench.calm();
    expect((c.link, c.routeVerified), (LinkState.on, true));
    final result = b.core.hold = Completer<void>();
    final pending = c.recheckRoute();
    await Bench.calm();
    expect(c.routePhase, RoutePhase.checking);
    b.now = c.account!.expiresAt; // test clock only
    result.complete();
    await pending;
    await Bench.calm();
    expect(c.hasAccess, isFalse);
    expect((b.engine.stops, c.link, b.engine.forgotten), (1, LinkState.off, true));
    expect(b.engine.started, hasLength(1));
  });

  test('a superseded route result cannot stop or mark a new session', () async {
    final b = Bench(), c = b.controller;
    addTearDown(c.dispose);
    await b.boot();
    await c.connect();
    await Bench.calm();
    final result = b.core.hold = Completer<void>();
    final pending = c.recheckRoute();
    await Bench.calm();
    await c.disconnect();
    b.cores.add(FakeCore());
    await c.connect();
    await Bench.calm();
    expect((b.engine.stops, c.link, c.routeVerified), (1, LinkState.on, true));
    result.complete();
    await pending;
    await Bench.calm();
    expect((b.engine.stops, c.link, c.routeVerified), (1, LinkState.on, true));
  });
}
