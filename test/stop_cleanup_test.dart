import 'dart:async';
import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:stormgate/core/http.dart';
import 'package:stormgate/platform/engine.dart';

import 'support.dart';

Future<Bench> activeBench() async {
  final b = Bench();
  addTearDown(b.controller.dispose);
  await b.boot();
  await b.controller.connect();
  await Bench.calm();
  return b;
}

Future<void> failedExpiryStop(Bench b) async {
  final c = b.controller;
  final wait = b.engine.holdStop = Completer<void>();
  b.now = c.account!.expiresAt;
  final check = c.recheckRoute();
  await Bench.calm();
  wait.completeError(PlatformException(code: 'coreFailed'));
  await check;
  b.engine.holdStop = null;
  expect((c.canRetryStop, b.engine.forgotten), (true, false));
}

void main() {
  test('retry of an expired account stop also forgets its native recovery plan', () async {
    final b = await activeBench(), c = b.controller;
    await failedExpiryStop(b);
    expect(await c.disconnect(), isTrue);
    await Bench.calm();
    expect((c.link, b.engine.forgotten), (LinkState.off, true));
    expect(b.engine.started.length, 1);
  });

  test('late OFF after an expired account stop still clears its native recovery plan', () async {
    final b = await activeBench(), c = b.controller;
    await failedExpiryStop(b);
    b.engine.emit(const EngineEvent(LinkState.off));
    await Bench.calm();
    expect((c.link, b.engine.forgotten), (LinkState.off, true));
  });

  test('old plan deletion finishes before account replacement; it never deletes the new plan', () async {
    final b = await activeBench(), c = b.controller;
    await failedExpiryStop(b);
    final deleting = b.engine.holdForget = Completer<void>();
    b.engine.emit(const EngineEvent(LinkState.off));
    await Bench.calm();
    expect(b.engine.forgets, 1);
    // The replacement has a genuinely later expiry, even though the test keeps
    // the subscription URL the same: it is the account epoch that owns cleanup.
    final loginBody = jsonDecode(reply('exchange_ok').body) as Map<String, dynamic>;
    (loginBody['account'] as Map)['expires_at'] = b.now.add(const Duration(days: 30)).millisecondsSinceEpoch ~/ 1000;
    b.server.on('/api/app/exchange', [HttpReply(200, jsonEncode(loginBody))]);
    b.server.on('/fixture-token-1', [HttpReply(200, reply('subscription_full').body)]);
    final replacement = c.login('A7K9M2');
    await Bench.calm();
    expect(b.engine.started.length, 1);
    expect(b.engine.forgets, 1, reason: 'the replacement joins the outstanding deletion');
    deleting.complete();
    expect(await replacement, isNull);
    b.engine.holdForget = null;
    await c.connect();
    await Bench.calm();
    expect((c.link, c.hasAccess, b.engine.started.length, b.engine.forgets), (LinkState.on, true, 2, 1));
  });

  test('native unconfirmed shutdown event offers a stop-only retry without a false OFF', () async {
    final b = await activeBench(), c = b.controller;
    b.engine.emit(const EngineEvent(LinkState.stopping, failure: EngineFailure.coreFailed));
    await Bench.calm();
    expect((c.link, c.canRetryStop, c.routeVerified), (LinkState.stopping, true, false));
    await c.toggle();
    await Bench.calm();
    expect((c.link, b.engine.stops, b.engine.started.length), (LinkState.off, 1, 1));
  });

  testWidgets('after timeout a delayed native OFF is not permission to start while that request still runs', (tester) async {
    final b = (await tester.runAsync(activeBench))!, c = b.controller;
    final original = b.engine.holdStop = Completer<void>();
    final stopping = c.disconnect();
    await tester.pump(const Duration(seconds: 16));
    expect(await stopping, isFalse);
    b.engine.emit(const EngineEvent(LinkState.off));
    await tester.pump();
    expect((c.link, c.awaitingStopAck, c.canRetryStop), (LinkState.off, true, true));
    await c.connect();
    expect(b.engine.started, hasLength(1));
    original.complete();
    await tester.pump();
    expect((c.link, c.awaitingStopAck, c.canRetryStop), (LinkState.off, false, false));
  });

  test('OFF event cannot launch a replacement while previous native stop acknowledgement is pending', () async {
    final b = await activeBench(), c = b.controller;
    final hold = b.engine.holdStop = Completer<void>();
    final stopping = c.disconnect();
    b.engine.emit(const EngineEvent(LinkState.off));
    await Bench.calm();
    await c.connect();
    await Bench.calm();
    final launches = b.engine.started.length;
    hold.complete();
    await stopping;
    await Bench.calm();
    expect(launches, 1);
  });
}
