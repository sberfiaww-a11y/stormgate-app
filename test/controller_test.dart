import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:stormgate/core/auth_api.dart';
import 'package:stormgate/core/core_api.dart';
import 'package:stormgate/core/core_config.dart';
import 'package:stormgate/core/http.dart';
import 'package:stormgate/core/profiles.dart';
import 'package:stormgate/core/settings.dart';
import 'package:stormgate/platform/engine.dart';
import 'package:stormgate/state/controller.dart';

import 'support.dart';

void main() {
  test('вход по коду сохраняет ссылку и сразу загружает профили', () async {
    final bench = Bench(signedIn: false);
    await bench.boot();
    final controller = bench.controller;
    expect((controller.booted, controller.signedIn), (true, false));
    expect(await controller.login('A7K9M2'), isNull);
    expect(controller.signedIn, isTrue);
    expect(controller.profiles!.profiles, hasLength(8));
    expect(controller.selected!.title, 'Автовыбор ∞');
    expect(bench.vault.values.keys, {'session', 'profiles'});
    expect(jsonEncode(bench.server.asked.first.body), contains('"code":"A7K9M2"'));
    final journal = controller.journal.export(const {});
    expect(journal, contains('Вход выполнен'));
    for (final secret in ['A7K9M2', 'fixture-token-1', '0123456789abcdef', 'stormgate.test']) {
      expect(journal, isNot(contains(secret)));
      if (secret != 'fixture-token-1' && secret != 'stormgate.test') expect(bench.vault.values.values.join(), isNot(contains(secret)));
    }
    controller.dispose();
  });

  test('отказ при входе не оставляет следов', () async {
    final bench = Bench(signedIn: false);
    bench.server.on('/api/app/exchange', [const HttpReply(401, '{"reason":"invalid_code"}')]);
    await bench.boot();
    expect((await bench.controller.login('A7K9M2'))!.error, LoginError.invalidCode);
    expect(bench.controller.signedIn, isFalse);
    expect(bench.vault.values, isEmpty);
    bench.controller.dispose();
  });

  test('ссылка из бота предлагает код, а при выполненном входе спрашивает', () async {
    final fresh = Bench(signedIn: false);
    fresh.engine.firstLink = 'stormgate://auth?code=A7K9M2';
    await fresh.boot();
    expect(fresh.controller.offeredCode, 'A7K9M2');
    fresh.controller.dispose();

    final bench = Bench();
    await bench.boot();
    bench.engine.openLink('stormgate://auth?code=C7K9M2');
    await Bench.calm();
    expect((bench.controller.offeredCode, bench.controller.replacementCode), (null, 'C7K9M2'));
    bench.controller.dropReplacement(bench.controller.replacementIntent);
    expect((bench.controller.replacementCode, bench.controller.signedIn), (null, true));
    bench.engine.openLink('stormgate://auth?code=НЕКОД');
    await Bench.calm();
    expect(bench.controller.replacementCode, isNull);
    bench.engine.openLink('stormgate://auth?code=C7K9M2');
    await Bench.calm();
    expect(await bench.controller.replaceAccount(bench.controller.replacementIntent), isNull);
    expect(bench.controller.signedIn, isTrue);
    expect(bench.engine.forgotten, isTrue);
    bench.controller.dispose();
  });

  test('негодный новый код не выводит из прежнего аккаунта', () async {
    final bench = Bench();
    await bench.boot();
    final controller = bench.controller;
    bench.server.on('/api/app/exchange', [const HttpReply(401, '{"reason":"invalid_code"}')]);
    bench.engine.openLink('stormgate://auth?code=C7K9M2');
    await Bench.calm();
    expect((await controller.replaceAccount(controller.replacementIntent))!.error, LoginError.invalidCode);
    expect((controller.signedIn, controller.profiles?.profiles.length, controller.replacementCode), (true, 8, null));
    expect(bench.engine.forgotten, isFalse);
    expect(bench.vault.values.keys, {'session', 'profiles'});
    expect(controller.notice.value!.code, NoticeCode.replaceFailed);
    controller.dispose();
  });

  test('подключение дожидается обновления, которое уже идёт', () async {
    final bench = Bench(signedIn: false);
    await bench.boot();
    final controller = bench.controller, answer = Completer<HttpReply>();
    bench.server.on('/fixture-token-1', [answer]);
    final entering = controller.login('A7K9M2');
    await Bench.calm();
    final connecting = controller.connect();
    await Bench.calm();
    expect((controller.link, controller.notice.value), (LinkState.connecting, null));
    answer.complete(reply('subscription_full'));
    await entering;
    await connecting;
    await Bench.calm();
    expect((controller.link, bench.engine.started.length), (LinkState.on, 1));
    expect(bench.server.asked.where((ask) => ask.uri.path == '/fixture-token-1'), hasLength(1));
    controller.dispose();
  });

  test('ответ для прежнего входа не остаётся единственным для нового', () async {
    final bench = Bench();
    await bench.boot();
    final controller = bench.controller, late = Completer<HttpReply>();
    bench.server.on('/fixture-token-1', [late]);
    final before = controller.refresh(quiet: true);
    final entered = (fixture('exchange_ok')['body']! as Map).cast<String, Object?>();
    bench.server
      ..on('/api/app/exchange', [HttpReply(200, jsonEncode({...entered, 'subscription_url': 'https://sub.stormgate.test/fixture-token-2'}))])
      ..on('/fixture-token-2', [reply('subscription_partial')]);
    final entering = controller.login('C7K9M2');
    await Bench.calm();
    late.complete(reply('subscription_full'));
    expect(await before, isFalse);
    expect(await entering, isNull);
    expect((controller.session!.subscriptionUrl.path, controller.profiles!.profiles.length), ('/fixture-token-2', 5));
    controller.dispose();
  });

  test('соединение проходит все состояния, скорость и таймер берутся из ядра и службы', () async {
    final bench = Bench();
    await bench.boot();
    final controller = bench.controller, states = <LinkState>[];
    controller.addListener(() {
      if (states.isEmpty || states.last != controller.link) states.add(controller.link);
    });
    await controller.toggle();
    await Bench.calm();
    expect(states, [LinkState.connecting, LinkState.on]);
    expect(controller.since, DateTime.utc(2026, 12, 31, 12));
    final request = bench.engine.started.single;
    expect((request.mode, request.title, request.proxyPort), (TunnelMode.tun, 'Автовыбор ∞', null));
    expect(request.control.secret, hasLength(48));
    bench.core.speed.add(const Traffic(1024, 4096));
    await Bench.calm();
    expect(controller.traffic.value.down, 4096);
    expect(controller.pingOf(controller.selected!).milliseconds, 48);
    expect(controller.routeSilent, isFalse);
    await controller.toggle();
    await Bench.calm();
    expect(states, [LinkState.connecting, LinkState.on, LinkState.stopping, LinkState.off]);
    expect((controller.since, controller.traffic.value.down, bench.core.closed), (null, 0, true));
    controller.dispose();
  });

  test('ключ управления новый для каждого соединения', () async {
    final bench = Bench();
    await bench.boot();
    for (var i = 0; i < 2; i++) {
      await bench.controller.toggle();
      await Bench.calm();
      await bench.controller.toggle();
      await Bench.calm();
    }
    final secrets = bench.engine.started.map((request) => request.control.secret).toSet();
    expect(secrets, hasLength(2));
    bench.controller.dispose();
  });

  test('отказ в правах администратора переводит на системный прокси', () async {
    final bench = Bench(system: CoreSystem.windows);
    bench.engine.failures.add(EngineFailure.declined);
    await bench.boot();
    await bench.controller.connect();
    await Bench.calm();
    expect(bench.engine.started.map((request) => request.mode), [TunnelMode.tun, TunnelMode.proxy]);
    expect(bench.engine.started.last.proxyPort, isNotNull);
    expect((bench.controller.link, bench.controller.activeMode), (LinkState.on, TunnelMode.proxy));
    expect(bench.controller.notice.value!.code, NoticeCode.proxyFallback);
    expect(bench.controller.settings.mode, TunnelMode.tun, reason: 'выбор клиента сохраняется для следующего раза');
    bench.controller.dispose();
  });

  test('причины отказа различаются и возвращают кнопку в исходное состояние', () async {
    for (final (failure, code) in [
      (EngineFailure.permission, NoticeCode.permission),
      (EngineFailure.coreMissing, NoticeCode.coreMissing),
      (EngineFailure.coreFailed, NoticeCode.coreFailed),
    ]) {
      final bench = Bench();
      bench.engine.failures.add(failure);
      await bench.boot();
      await bench.controller.connect();
      expect((bench.controller.link, bench.controller.notice.value!.code), (LinkState.off, code));
      bench.controller.dispose();
    }
    final refused = Bench()..engine.allowed = false;
    await refused.boot();
    await refused.controller.connect();
    expect(refused.controller.notice.value!.code, NoticeCode.permission);
    expect(refused.engine.started, isEmpty);
    refused.controller.dispose();
  });

  test('обрыв со стороны системы виден, а запоздалое событие остановки не мешает новому соединению', () async {
    final bench = Bench();
    await bench.boot();
    await bench.controller.connect();
    await Bench.calm();
    bench.engine.emit(const EngineEvent(LinkState.off, failure: EngineFailure.revoked));
    await Bench.calm();
    expect((bench.controller.link, bench.controller.notice.value!.code), (LinkState.off, NoticeCode.revoked));
    final connecting = bench.controller.connect();
    bench.engine.emit(const EngineEvent(LinkState.off));
    await connecting;
    await Bench.calm();
    expect(bench.controller.link, LinkState.on);
    bench.controller.dispose();
  });

  test('соединение, которое служба держит с прошлого запуска, подхватывается', () async {
    final bench = Bench();
    final since = DateTime.utc(2026, 12, 31, 9);
    bench.engine.running = RunningTunnel(event: EngineEvent(LinkState.on, since: since), control: const ControlPort(41000, 'k'));
    await bench.boot();
    expect((bench.controller.link, bench.controller.since), (LinkState.on, since));
    expect(bench.engine.started, isEmpty);
    bench.controller.dispose();
  });

  test('смена локации идёт без разрыва, а незнакомый ядру профиль требует перезапуска', () async {
    final bench = Bench();
    await bench.boot();
    final controller = bench.controller, finland = controller.profiles!.of(LocationGroup.finland).first;
    await controller.connect();
    await Bench.calm();
    await controller.select(finland);
    await Bench.calm();
    expect(bench.core.chosen.last, finland.tag);
    expect((bench.engine.started.length, bench.engine.stops), (1, 0));
    expect((bench.settings.value.selected, bench.engine.described['title']), (finland.tag, finland.title));
    bench.core.knowsProfile = false;
    await controller.select(controller.profiles!.of(LocationGroup.sweden).first);
    await Bench.calm();
    expect((bench.engine.started.length, controller.link), (2, LinkState.on));
    controller.dispose();
  });

  test('молчащий маршрут не выдаётся за работающее соединение', () async {
    final bench = Bench();
    await bench.boot();
    bench.core.fallbackDelay = null;
    await bench.controller.connect();
    await Bench.calm();
    expect((bench.controller.link, bench.controller.routeSilent), (LinkState.on, true));
    bench.core.fallbackDelay = 60;
    await bench.controller.select(bench.controller.profiles!.of(LocationGroup.finland).first);
    await Bench.calm();
    expect(bench.controller.routeSilent, isFalse);
    bench.controller.dispose();
  });

  test('статус группы появляется только после замера', () async {
    final bench = Bench();
    await bench.boot();
    final controller = bench.controller;
    expect({for (final group in LocationGroup.values) controller.stateOf(group)}, {GroupState.unknown});
    bench.engine.reachable.addAll({const Endpoint('se.test', 443): null, const Endpoint('se.test', 9443): null, const Endpoint('fi.test', 443): 31});
    await controller.measure();
    expect([for (final group in LocationGroup.values) controller.stateOf(group)],
        [GroupState.online, GroupState.online, GroupState.offline, GroupState.online]);
    expect(controller.pingOf(controller.profiles!.of(LocationGroup.finland).first).milliseconds, 31);
    expect(controller.pingOf(controller.profiles!.of(LocationGroup.auto).first).milliseconds, 31, reason: 'автовыбор берёт лучший');
    controller.dispose();
  });

  test('замер, начатый до обновления или отключения, не оставляет ложных статусов', () async {
    final bench = Bench();
    await bench.boot();
    final controller = bench.controller;
    Set<GroupState> states() => {for (final group in LocationGroup.values) controller.stateOf(group)};

    bench.engine.holdReach = Completer<void>();
    var measuring = controller.measure();
    await controller.refresh(quiet: true);
    expect(states(), {GroupState.checking});
    bench.engine.holdReach!.complete();
    await measuring;
    expect(states(), {GroupState.online});
    expect(controller.measuring, isFalse);

    await controller.connect();
    await Bench.calm();
    bench.core.hold = Completer<void>();
    measuring = controller.measure();
    await Bench.calm();
    await controller.disconnect();
    bench.core.hold!.complete();
    await measuring;
    expect(states(), {GroupState.online}, reason: 'закрытое ядро не отвечает, но узлы от этого не стали недоступны');
    controller.dispose();
  });

  test('сбой сервера оставляет прежние профили', () async {
    final bench = Bench();
    await bench.boot();
    for (final (answer, code) in <(Object, NoticeCode)>[
      (const HttpReply(503, ''), NoticeCode.refreshBusy),
      (const NetworkFailure(), NoticeCode.refreshNetwork),
      (const HttpReply(200, '<html>'), NoticeCode.refreshUnreadable),
    ]) {
      bench.server.on('/fixture-token-1', [answer]);
      expect(await bench.controller.refresh(), isFalse);
      expect(bench.controller.notice.value!.code, code);
      expect(bench.controller.profiles!.profiles, hasLength(8));
    }
    bench.controller.dispose();
  });

  test('отозванная ссылка выводит из аккаунта только после повторного ответа', () async {
    final bench = Bench();
    await bench.boot();
    bench.server.on('/fixture-token-1', [const HttpReply(404, ''), reply('subscription_full')]);
    expect(await bench.controller.refresh(quiet: true), isTrue);
    expect(bench.controller.signedIn, isTrue);
    bench.server.on('/fixture-token-1', [const HttpReply(404, '')]);
    expect(await bench.controller.refresh(quiet: true), isFalse);
    expect((bench.controller.signedIn, bench.controller.notice.value!.code), (false, NoticeCode.signedOut));
    expect(bench.vault.values, isEmpty);
    expect(bench.engine.forgotten, isTrue);
    bench.controller.dispose();
  });

  test('без доступа соединение не начинается, причина названа', () async {
    for (final (name, code) in [
      ('subscription_expired', NoticeCode.accessExpired),
      ('subscription_paused', NoticeCode.accessPaused),
      ('subscription_device_limit', NoticeCode.accessDevices),
    ]) {
      final bench = Bench();
      bench.server.on('/fixture-token-1', [reply(name)]);
      await bench.boot();
      await bench.controller.connect();
      await Bench.calm();
      expect((bench.controller.link, bench.controller.notice.value!.code), (LinkState.off, code), reason: name);
      expect(bench.engine.started, isEmpty);
      bench.controller.dispose();
    }
  });

  test('автоподключение начинается с сохранённых профилей, не дожидаясь сервера', () async {
    final first = Bench();
    await first.boot();
    final bench = Bench()..settings.value = const AppSettings(autoConnect: true);
    bench.vault.values.addAll(first.vault.values);
    bench.server.on('/fixture-token-1', [const NetworkFailure()]);
    await bench.boot();
    expect((bench.controller.link, bench.engine.started.length), (LinkState.on, 1));
    first.controller.dispose();
    bench.controller.dispose();
  });

  test('выход стирает всё, что относится к аккаунту', () async {
    final bench = Bench();
    await bench.boot();
    await bench.controller.connect();
    await Bench.calm();
    await bench.controller.signOut();
    expect((bench.controller.signedIn, bench.controller.link, bench.controller.profiles), (false, LinkState.off, null));
    expect((bench.vault.values.length, bench.engine.forgotten, bench.settings.value.selected), (0, true, ''));
    bench.controller.dispose();
  });

  test('журнал для поддержки описывает сборку, а не человека', () async {
    final bench = Bench();
    await bench.boot();
    await bench.controller.connect();
    await Bench.calm();
    await bench.controller.exportJournal();
    expect(bench.engine.exported, allOf(contains('Android 15'), contains('Соединение установлено'), contains('mode: tun')));
    for (final secret in ['fixture-token-1', 'stormgate.test', '0123456789abcdef', 'se.test', 'Дом', 'Pixel']) {
      expect(bench.engine.exported, isNot(contains(secret)));
    }
    bench.controller.dispose();
  });
}
