import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:stormgate/core/http.dart';
import 'package:stormgate/core/core_config.dart';
import 'package:stormgate/core/subscription.dart';
import 'package:stormgate/core/profiles.dart';
import 'package:stormgate/core/session.dart';
import 'package:stormgate/platform/engine.dart';
import 'package:stormgate/state/controller.dart';

import 'support.dart';

const subscriptionPath = '/fixture-token-1';

HttpReply changedProfile([String host = 'replacement-route.test']) {
  final response = reply('subscription_full');
  final data = jsonDecode(response.body) as Map<String, dynamic>;
  final endpoints = (data['outbounds'] as List).cast<Map<String, dynamic>>();
  final changed = endpoints.firstWhere((outbound) => outbound['server'] is String);
  changed['server'] = host;
  return HttpReply(response.status, jsonEncode(data), response.headers);
}

void main() {
  test('acknowledged Android selector is saved with exact native session, then can recover', () async {
    final b = Bench(), c = b.controller;
    addTearDown(c.dispose);
    await b.boot();
    await c.connect();
    await Bench.calm();
    final original = b.engine.remembered.single;
    expect(original.$1, same(b.engine.started.single.control));
    expect(original.$2, c.since);
    expect(original.$3, c.profiles!.mainTag);
    final country = c.profiles!.of(LocationGroup.finland).first;
    await c.select(country);
    await Bench.calm();
    expect(b.engine.remembered.last, (original.$1, original.$2, original.$3, country.tag, country.title));
    expect(c.routeVerified, isTrue);
    expect(b.engine.started.length, 1);
    b.engine.rememberOk = false;
    await c.select(c.profiles!.of(LocationGroup.sweden).first);
    await Bench.calm();
    expect(c.notice.value?.code, NoticeCode.routeNotSaved);
    expect(c.routeVerified, isTrue, reason: 'failure saving recovery does not fabricate loss of the live connection');
  });

  test('Android underlying network invalidates successful proof and discards stale late probe', () async {
    final b = Bench(), c = b.controller;
    addTearDown(c.dispose);
    await b.boot();
    await c.connect();
    await Bench.calm();
    expect(c.routeVerified, isTrue);
    final hold = b.core.hold = Completer<void>();
    b.engine.emit(EngineEvent(LinkState.on, since: c.since, networkRevision: 1, routeInvalidated: true));
    await Bench.calm();
    expect(c.routePhase, RoutePhase.checking);
    expect(b.engine.described['networkRevision'], '1');
    expect(b.engine.described['routeCheckedAt'], '');
    b.engine.emit(EngineEvent(LinkState.on, since: c.since, networkRevision: 2, routeInvalidated: true));
    await Bench.calm();
    b.core.fallbackDelay = null;
    hold.complete();
    await Bench.calm();
    expect(c.routePhase, RoutePhase.silent);
    expect(b.engine.started.length, 1);
    b.core.fallbackDelay = 55;
    b.engine.emit(EngineEvent(LinkState.on, since: c.since, networkRevision: 3, routeInvalidated: true));
    await Bench.calm();
    expect(c.routeVerified, isTrue);
    expect(b.engine.described['networkRevision'], '3');
    expect(b.core.chosen.length, 1, reason: 'network reprobe must not disturb acknowledged selector');
  });

  test('periodic proof handles live core that loses and regains route silently, without selector churn', () async {
    final b = Bench(routeRecheckInterval: const Duration(milliseconds: 30)), c = b.controller;
    addTearDown(c.dispose);
    await b.boot();
    await c.connect();
    await Bench.calm();
    expect(c.routeVerified, isTrue);
    final lost = Completer<void>(), recovered = Completer<void>();
    var sawLoss = false;
    c.addListener(() {
      if (c.routeSilent && !lost.isCompleted) {
        sawLoss = true;
        lost.complete();
      }
      if (sawLoss && c.routeVerified && !recovered.isCompleted) recovered.complete();
    });
    b.core.fallbackDelay = null;
    await lost.future.timeout(const Duration(seconds: 3));
    b.core.fallbackDelay = 32;
    await recovered.future.timeout(const Duration(seconds: 3));
    expect(b.core.chosen.length, 1);
    expect(b.engine.started.length, 1);
  });

  test('expired proof cannot remain verified even when timer has not yet fired', () async {
    final b = Bench(), c = b.controller;
    addTearDown(c.dispose);
    await b.boot();
    await c.connect();
    await Bench.calm();
    expect(c.routeVerified, isTrue);
    b.now = b.now.add(AppController.routeEvidenceTtl);
    expect(c.routePhase, RoutePhase.unavailable);
  });

  test('same route names with changed endpoint restart using refreshed config; identical poll does not', () async {
    final b = Bench(), c = b.controller;
    addTearDown(c.dispose);
    await b.boot();
    await c.connect();
    await Bench.calm();
    final tag = c.selected!.tag;
    expect(c.routeVerified, isTrue);
    await c.refresh();
    await Bench.calm();
    expect(b.engine.started.length, 1);
    b.server.on(subscriptionPath, [changedProfile()]);
    expect(await c.refresh(), isTrue);
    await Bench.calm();
    expect(c.selected!.tag, tag);
    expect(b.engine.stops, 1);
    expect(b.engine.started.length, 2);
    expect(jsonEncode(b.engine.started.last.config), contains('replacement-route.test'));
    expect(c.routeVerified, isTrue);
  });

  test('config change during native start is applied after ON', () async {
    final b = Bench(), c = b.controller;
    addTearDown(c.dispose);
    await b.boot();
    final hold = b.engine.hold = Completer<void>();
    final start = c.connect();
    await Bench.calm();
    expect(b.engine.started.length, 1);
    b.server.on(subscriptionPath, [changedProfile()]);
    expect(await c.refresh(), isTrue);
    hold.complete();
    await start;
    await Bench.calm();
    expect(b.engine.started.length, 2);
    expect(jsonEncode(b.engine.started.last.config), contains('replacement-route.test'));
    expect(c.routeVerified, isTrue);
  });

  test('user Stop during changed config restart cancels automatic second connection', () async {
    final b = Bench(), c = b.controller;
    addTearDown(c.dispose);
    await b.boot();
    await c.connect();
    await Bench.calm();
    final hold = b.engine.holdStop = Completer<void>();
    b.server.on(subscriptionPath, [changedProfile()]);
    await c.refresh();
    await Bench.calm();
    expect(c.link, LinkState.stopping);
    final stopped = c.disconnect();
    hold.complete();
    await stopped;
    await Bench.calm();
    expect(c.link, LinkState.off);
    expect(b.engine.started.length, 1);
  });

  test('manual update check distinguishes valid current from malformed or untrusted manifest', () async {
    final b = Bench(manifest: 'https://files.stormgate.test/latest.json'), c = b.controller;
    addTearDown(c.dispose);
    await b.boot();
    b.server.on('/latest.json', [const HttpReply(200, '{"version":"1.1.0","android":{"url":"https://files.stormgate.test/current.apk"}}')]);
    await c.checkUpdate();
    expect(c.notice.value?.code, NoticeCode.upToDate);
    for (final response in [
      const HttpReply(200, '<html>server error</html>'),
      const HttpReply(200, '{"version":"9.0.0","android":{"url":"https://elsewhere.test/a.apk"}}'),
      const HttpReply(302, '', {'location':'http://files.stormgate.test/latest.json'}),
    ]) {
      b.server.on('/latest.json', [response]);
      await c.checkUpdate();
      expect(c.notice.value?.code, NoticeCode.updateFailed);
      expect(c.update, isNull);
    }
    b.server.on('/latest.json', [const HttpReply(200, '{"version":"9.0.0","android":{"url":"https://files.stormgate.test/new.apk"}}')]);
    await c.checkUpdate();
    expect(c.update?.version, '9.0.0');
  });

  test('a second config change during ON-before-start-return schedules newest config, never old proof', () async {
    final b = Bench(), c = b.controller;
    addTearDown(c.dispose);
    await b.boot();
    await c.connect();
    await Bench.calm();
    final beforeOn = b.engine.hold = Completer<void>();
    final afterOn = b.engine.holdAfterOn = Completer<void>();
    b.server.on(subscriptionPath, [changedProfile()]);
    await c.refresh();
    await Bench.calm();
    expect(b.engine.started.length, 2);
    b.server.on(subscriptionPath, [changedProfile('latest-route.test')]);
    await c.refresh();
    beforeOn.complete();
    await Bench.calm();
    expect(b.engine.started.length, 2);
    expect(c.routeVerified, isFalse);
    b.engine.hold = null;
    b.engine.holdAfterOn = null;
    afterOn.complete();
    await Bench.calm();
    expect(b.engine.started.length, 3);
    expect(jsonEncode(b.engine.started.last.config), contains('latest-route.test'));
    expect(c.routeVerified, isTrue);
  });

  test('config reverts to running plan while queued restart awaits native start return: probe without third start', () async {
    final b = Bench(), c = b.controller;
    addTearDown(c.dispose);
    await b.boot();
    await c.connect();
    await Bench.calm();
    final beforeOn = b.engine.hold = Completer<void>();
    final afterOn = b.engine.holdAfterOn = Completer<void>();
    final firstChange = changedProfile();
    b.server.on(subscriptionPath, [firstChange]);
    await c.refresh();
    await Bench.calm();
    expect(b.engine.started.length, 2);
    b.server.on(subscriptionPath, [changedProfile('latest-route.test')]);
    await c.refresh();
    beforeOn.complete();
    await Bench.calm();
    expect(c.link, LinkState.on);
    expect(c.routePhase, RoutePhase.checking);
    expect(b.engine.started.length, 2);
    // A second new catalogue was queued, but now the server returns to the exact
    // configuration that the second native start actually loaded.
    b.server.on(subscriptionPath, [firstChange]);
    await c.refresh();
    expect(c.routeVerified, isFalse);
    b.engine.hold = null;
    b.engine.holdAfterOn = null;
    afterOn.complete();
    await Bench.calm();
    expect(b.engine.started.length, 2);
    expect(b.engine.stops, 1);
    expect(c.routeVerified, isTrue);
    expect(b.engine.described['route'], 'verified');
    expect(b.boundPorts.last, b.engine.started.last.control.port);
  });

  test('Android sticky plan revision differing from fresh cached catalogue cannot verify old core', () async {
    final b = Bench(), c = b.controller;
    addTearDown(c.dispose);
    final fresh = changedProfile('latest-route.test');
    final old = parseSubscription(reply('subscription_full').body).profiles!;
    final owner = Session.decode(b.vault.values['session'])!.withCacheId('a' * 48);
    b.vault.values['session'] = owner.encode();
    b.vault.values['profiles'] = packOwnedBody(owner.cacheId, fresh.body);
    b.server.on(subscriptionPath, [fresh]);
    b.engine.running = RunningTunnel(
      event: EngineEvent(LinkState.on, since: b.now, configurationRevision: configurationRevision(old)),
      control: const ControlPort(41010, 'synthetic'),
    );
    await b.boot();
    await Bench.calm();
    expect(b.engine.stops, 1);
    expect(b.engine.started.length, 1);
    expect(jsonEncode(b.engine.started.single.config), contains('latest-route.test'));
    expect(c.routeVerified, isTrue);
    expect(b.boundPorts, isNot(contains(41010)), reason: 'never certify the stale native core');
  });

  test('legacy Android plan without cached catalogue attaches unverified; explicit Retry renews it', () async {
    final b = Bench(), c = b.controller;
    addTearDown(c.dispose);
    b.engine.running = RunningTunnel(event: EngineEvent(LinkState.on, since: b.now),
      control: const ControlPort(41010, 'synthetic'));
    await b.boot();
    expect(c.link, LinkState.on);
    expect(c.routePhase, RoutePhase.unavailable);
    expect(b.engine.started, isEmpty);
    await c.recheckRoute();
    await Bench.calm();
    expect(b.engine.stops, 1);
    expect(b.engine.started.length, 1);
    expect(c.routeVerified, isTrue);
  });

  test('configuration revision ignores JSON map ordering, never endpoints', () {
    final data = jsonDecode(reply('subscription_full').body) as Map;
    Object? reverseMaps(Object? value) {
      if (value is Map) return {for (final key in value.keys.toList().reversed) key: reverseMaps(value[key])};
      if (value is List) return [for (final item in value) reverseMaps(item)];
      return value;
    }
    final baseline = parseSubscription(jsonEncode(data)).profiles!;
    final reordered = parseSubscription(jsonEncode(reverseMaps(data))).profiles!;
    expect(configurationRevision(baseline), configurationRevision(reordered));
    expect(configurationRevision(baseline), isNot(configurationRevision(parseSubscription(changedProfile().body).profiles!)));
  });

  test('logout during old account save clears queued write and suppresses stale catalogue/reconnect', () async {
    final b = Bench(), c = b.controller;
    addTearDown(c.dispose);
    await b.boot();
    await c.connect();
    await Bench.calm();
    final before = b.vault.writes.length;
    final held = b.vault.holdWrites['session'] = Completer<void>();
    b.server.on(subscriptionPath, [changedProfile()]);
    final stale = c.refresh();
    await Bench.calm();
    expect(b.vault.writes.skip(before), ['session']);
    final out = c.signOut();
    await Bench.calm();
    expect(c.signedIn, isFalse);
    expect(c.profiles, isNull);
    expect(b.engine.stops, 1);
    expect(b.vault.clears, 0, reason: 'clear must follow the already-in-flight write');
    held.complete();
    expect(await stale, isFalse);
    await out;
    expect(b.vault.values, isEmpty);
    expect(c.profiles, isNull);
    expect(b.engine.started.length, 1);
    expect(b.engine.forgotten, isTrue);
  });

  test('switch account while old profiles write is suspended: final vault and memory belong only to new account', () async {
    final b = Bench(), c = b.controller;
    addTearDown(c.dispose);
    await b.boot();
    await c.connect();
    await Bench.calm();
    final before = b.vault.writes.length;
    final held = b.vault.holdWrites['profiles'] = Completer<void>();
    b.server.on(subscriptionPath, [changedProfile()]);
    final stale = c.refresh();
    await Bench.calm();
    expect(b.vault.writes.skip(before), ['session', 'profiles']);
    final entered = (fixture('exchange_ok')['body']! as Map).cast<String,Object?>();
    b.server
      ..on('/api/app/exchange', [HttpReply(200,jsonEncode({...entered, 'subscription_url': 'https://sub.stormgate.test/fixture-token-2'}))])
      ..on('/fixture-token-2',[reply('subscription_partial')]);
    final replacement = c.login('C7K9M2');
    await Bench.calm();
    expect(c.signedIn, isFalse, reason: 'native and vault cleanup before replacement install');
    held.complete();
    expect(await stale, isFalse);
    expect(await replacement, isNull);
    expect(c.session!.subscriptionUrl.path, '/fixture-token-2');
    expect(c.profiles!.profiles.length, 5);
    expect(b.vault.values['session'], contains('fixture-token-2'));
    final packed = unpackOwnedBody(c.session!.cacheId, b.vault.values['profiles'])!;
    expect(packed, isNot(contains('replacement-route.test')));
    expect(parseSubscription(packed).profiles!.profiles.length, 5);
    expect(b.engine.started.length, 1, reason: 'old catalogue cannot restart the tunnel for a new account');
    expect(b.engine.forgotten, isTrue);
  });

  test('explicit logout cancels an exchange response that arrives afterwards', () async {
    final b = Bench(signedIn: false), c = b.controller;
    addTearDown(c.dispose);
    await b.boot();
    final held = Completer<HttpReply>();
    b.server.on('/api/app/exchange', [held]);
    final login = c.login('C7K9M2');
    await Bench.calm();
    await c.signOut();
    held.complete(reply('exchange_ok'));
    expect(await login, isNotNull);
    expect(c.signedIn, isFalse);
    expect(b.vault.values, isEmpty);
    expect(c.profiles, isNull);
    expect(b.engine.started, isEmpty);
  });

  test('signed-out Android cold start stops orphan native plan and forgets it before Ready', () async {
    final b = Bench(signedIn: false), c = b.controller;
    addTearDown(c.dispose);
    b.engine.running = RunningTunnel(event: EngineEvent(LinkState.on, since: b.now),
      control: const ControlPort(41010, 'synthetic'));
    final held = b.engine.holdStop = Completer<void>();
    final boot = c.boot();
    await Bench.calm();
    expect(c.booted, isFalse);
    expect(c.bootStage, BootStage.restore);
    expect(b.engine.stops, 1);
    expect(b.engine.forgotten, isFalse);
    expect(b.engine.started, isEmpty);
    held.complete();
    await boot;
    expect(c.booted, isTrue);
    expect(c.signedIn, isFalse);
    expect(c.link, LinkState.off);
    expect(b.engine.running, isNull);
    expect(b.engine.forgotten, isTrue);
    expect(b.engine.started, isEmpty);
  });

  test('failed vault clear leaves durable cleanup marker and blocks restore or replacement', () async {
    final b = Bench(), c = b.controller;
    await b.boot();
    final oldOwner = c.session!.cacheId;
    final oldProfiles = b.vault.values['profiles']!;
    await c.connect();
    await Bench.calm();
    b.vault.failClear = true;
    expect(await c.signOut(), isFalse);
    expect(c.signedIn, isFalse);
    expect(c.notice.value?.code, NoticeCode.signOutFailed);
    expect(b.settings.value.logoutPending, isTrue);
    expect(b.vault.values['session'], isNotNull);
    final next = Bench(signedIn: false), n = next.controller;
    addTearDown(n.dispose);
    next.settings.value = b.settings.value;
    next.vault.values.addAll(b.vault.values);
    next.vault.failClear = true;
    c.dispose();
    await next.boot();
    expect(n.bootStage, BootStage.failed);
    expect(n.signedIn, isFalse);
    expect(n.profiles, isNull);
    expect(next.engine.started, isEmpty);
    next.vault.failClear = false;
    await next.boot();
    expect(n.booted, isTrue);
    expect(next.settings.value.logoutPending, isFalse);
    expect(next.vault.values, isEmpty);
    next.server.on(subscriptionPath, [const NetworkFailure()]);
    expect(await n.login('C7K9M2'), isNull);
    expect(n.session!.cacheId, isNot(oldOwner), reason: 'even the same subscription link has a different login owner');
    expect(n.profiles, isNull);
    // Simulate surviving or otherwise misplaced ciphertext from another login.
    next.vault.values['profiles'] = oldProfiles;
    final reopened = Bench(signedIn: false), r = reopened.controller;
    addTearDown(r.dispose);
    reopened.vault.values.addAll(next.vault.values);
    reopened.server.on(subscriptionPath, [const NetworkFailure()]);
    await reopened.boot();
    expect(r.signedIn, isTrue);
    expect(r.profiles, isNull);
    expect(reopened.engine.started, isEmpty);
  });

  test('confirmed subscription denial stops and forgets live tunnel but keeps account for renewal', () async {
    for (final fixture in ['subscription_paused', 'subscription_expired', 'subscription_device_limit']) {
      final b = Bench(), c = b.controller;
      await b.boot();
      await c.connect();
      await Bench.calm();
      expect(c.routeVerified, isTrue);
      b.server.on(subscriptionPath, [reply(fixture)]);
      expect(await c.refresh(), isTrue);
      await Bench.calm();
      expect(c.signedIn, isTrue);
      expect(c.hasAccess, isFalse);
      expect(c.routeVerified, isFalse);
      expect(c.link, LinkState.off);
      expect(b.engine.stops, 1);
      expect(b.engine.forgotten, isTrue);
      expect(c.profiles, isNull);
      c.dispose();
    }
  });

  test('transient refresh failure does not disconnect a verified route', () async {
    final b = Bench(), c = b.controller;
    addTearDown(c.dispose);
    await b.boot();
    await c.connect();
    await Bench.calm();
    b.server.on(subscriptionPath, [const NetworkFailure()]);
    expect(await c.refresh(), isFalse);
    expect(c.routeVerified, isTrue);
    expect(b.engine.stops, 0);
    expect(b.engine.forgotten, isFalse);
  });

  test('subscribed route changes with stable tags invalidate stale catalogue measurements', () async {
    final b = Bench(), c = b.controller;
    addTearDown(c.dispose);
    await b.boot();
    final selected = c.selected!;
    await c.measure();
    expect(c.pingOf(selected).state, PingState.reached);
    await c.refresh();
    expect(c.pingOf(selected).state, PingState.reached, reason: 'identical poll is not a catalogue change');
    b.server.on(subscriptionPath, [changedProfile()]);
    await c.refresh();
    expect(c.selected!.tag, selected.tag);
    expect(c.pingOf(c.selected!).state, PingState.unknown);
  });

  test('cold Android native connecting without control remains connecting and uses later native ON', () async {
    final b = Bench(), c = b.controller;
    addTearDown(c.dispose);
    b.engine.running = const RunningTunnel(event: EngineEvent(LinkState.connecting), control: null);
    await b.boot();
    expect(c.link, LinkState.connecting);
    expect(c.routeVerified, isFalse);
    final event = EngineEvent(LinkState.on, since: b.now, configurationRevision: configurationRevision(c.profiles!));
    b.engine.running = RunningTunnel(event: event, control: const ControlPort(41020, 'synthetic'));
    b.engine.emit(event);
    await Bench.calm();
    expect((c.link, c.routeVerified), (LinkState.on, true));
    expect(b.engine.started, isEmpty);
    expect(b.boundPorts, [41020]);
  });

  test('native OFF observed during boot wins over an older delayed attach snapshot', () async {
    final b = Bench(), c = b.controller;
    addTearDown(c.dispose);
    b.engine.running = const RunningTunnel(event: EngineEvent(LinkState.connecting), control: null);
    final held = b.engine.holdAttach = Completer<void>();
    final boot = c.boot();
    await Bench.calm();
    expect(c.bootStage, BootStage.restore);
    expect(b.engine.attachments, 1);
    b.engine.emit(const EngineEvent(LinkState.off));
    await Bench.calm();
    held.complete(); // The now-obsolete CONNECTING response arrives after OFF.
    await boot;
    await Bench.calm();
    expect(c.link, LinkState.off);
    expect(c.routePhase, RoutePhase.none);
    expect(b.engine.started, isEmpty);
  });

  test('native cold-restoring tunnel can report normal OFF without leaving a connecting spinner', () async {
    final b = Bench(), c = b.controller;
    addTearDown(c.dispose);
    b.engine.running = const RunningTunnel(event: EngineEvent(LinkState.connecting), control: null);
    await b.boot();
    expect(c.link, LinkState.connecting);
    b.engine.running = null;
    b.engine.emit(const EngineEvent(LinkState.off));
    await Bench.calm();
    expect(c.link, LinkState.off);
    expect(c.routePhase, RoutePhase.none);
    expect(c.routeVerified, isFalse);
    expect(b.engine.started, isEmpty);
  });

  test('durable vault clear follows confirmed native stop and forget, not merely memory invalidation', () async {
    final b = Bench(), c = b.controller;
    addTearDown(c.dispose);
    await b.boot();
    await c.connect();
    await Bench.calm();
    final held = b.engine.holdStop = Completer<void>();
    final out = c.signOut();
    await Bench.calm();
    expect(c.signedIn, isFalse);
    expect(b.engine.stops, 1);
    expect(b.engine.forgotten, isFalse);
    expect(b.vault.clears, 0);
    expect(b.vault.values['session'], isNotNull);
    held.complete();
    await out;
    expect(b.engine.forgotten, isTrue);
    expect(b.vault.clears, 1);
    expect(b.vault.values, isEmpty);
  });

}
