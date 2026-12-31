import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:stormgate/core/account.dart';
import 'package:stormgate/core/http.dart';
import 'package:stormgate/core/profiles.dart';
import 'package:stormgate/core/session.dart';
import 'package:stormgate/core/subscription.dart';
import 'package:stormgate/core/vless.dart';

import 'support.dart';

/// Полный набор и его порядок закреплены регламентом сервиса.
const List<String> fullSet = [
  '🇪🇺 ⚡ Автовыбор ∞',
  '🇷🇺 Россия · Автовыбор ∞',
  '🇸🇪 Швеция · Основной ∞',
  '🇸🇪 Швеция · Резерв ∞',
  '🇫🇮 Финляндия · Основной ∞',
  '🇫🇮 Финляндия · Резерв ∞',
  '🇷🇺 Россия · Финляндия ∞',
  '🇷🇺 Россия · Швеция ∞',
];

SubscriptionReply parsed(String name) {
  final answer = reply(name);
  return parseSubscription(answer.body, account: Account.fromHeader(answer.headers['x-stormgate-account']));
}

void main() {
  test('восемь профилей приходят в порядке сервера и раскладываются по четырём группам', () {
    final profiles = parsed('subscription_full').profiles!;
    expect(profiles.profiles.map((profile) => profile.tag), fullSet);
    expect(profiles.mainTag, mainGroup);
    expect(LocationGroup.values.map((group) => group.title), ['⚡️ Авто', 'Россия ⚡️', 'Швеция ⚡️', 'Финляндия ⚡️']);
    expect({for (final group in LocationGroup.values) group.name: profiles.of(group).map((profile) => profile.title).toList()}, {
      'auto': ['Автовыбор ∞'],
      'russia': ['Россия · Автовыбор ∞', 'Россия · Финляндия ∞', 'Россия · Швеция ∞'],
      'sweden': ['Швеция · Основной ∞', 'Швеция · Резерв ∞'],
      'finland': ['Финляндия · Основной ∞', 'Финляндия · Резерв ∞'],
    });
    expect(profiles.profiles.where((profile) => profile.automatic).length, 2);
    expect(profiles.choose(null).tag, fullSet.first);
    expect(profiles.choose('нет такого').tag, fullSet.first);
    expect(profiles.choose(fullSet[4]).tag, fullSet[4]);
  });

  test('задержка измеряется до первого узла на пути', () {
    final profiles = parsed('subscription_full').profiles!;
    List<Endpoint> reach(int place) => profiles.find(fullSet[place])!.endpoints;
    expect(reach(2), const [Endpoint('se.test', 443)]);
    expect(reach(3), const [Endpoint('se.test', 9443)]);
    expect(reach(6), const [Endpoint('relay.test', 2053)], reason: 'маршрут идёт через промежуточный вход');
    expect(reach(0).toSet(), {
      const Endpoint('se.test', 443),
      const Endpoint('se.test', 9443),
      const Endpoint('fi.test', 443),
      const Endpoint('fi.test', 9443),
    });
  });

  test('неполный набор остаётся рабочим', () {
    final profiles = parsed('subscription_partial').profiles!;
    expect(profiles.profiles.length, 5);
    expect(profiles.of(LocationGroup.russia).single.tag, fullSet[7]);
    expect(profiles.of(LocationGroup.finland).single.tag, fullSet[4]);
  });

  test('ответ о закрытом доступе не превращается в профили', () {
    for (final (name, state, words) in [
      ('subscription_expired', AccessState.expired, 'истекла'),
      ('subscription_paused', AccessState.paused, 'приостановлена'),
      ('subscription_device_limit', AccessState.deviceLimit, 'исчерпан'),
    ]) {
      final answer = parsed(name);
      expect(answer.profiles, isNull, reason: name);
      expect(answer.account!.state, state);
      expect(answer.notice.first, contains(words));
    }
  });

  test('список ссылок даёт те же группы, кроме маршрутов, которых ядро не умеет', () {
    final profiles = parsed('subscription_links').profiles!;
    expect(profiles.profiles.map((profile) => profile.tag), [fullSet[0], ...fullSet.sublist(2, 6), fullSet[7]]);
    final json = parsed('subscription_full').profiles!;
    Map<String, Object?> outbound(ProfileSet set, String tag) => set.outbounds.firstWhere((item) => item['tag'] == tag);
    for (final tag in fullSet.sublist(2, 6)) {
      expect(jsonDecode(jsonEncode(outbound(profiles, tag))), jsonDecode(jsonEncode(outbound(json, tag))), reason: tag);
    }
    expect(outbound(profiles, autoProfile)['outbounds'], fullSet.sublist(2, 6));
  });

  test('повреждённые ссылки пропускаются', () {
    for (final broken in [
      '',
      'vless://',
      'https://se.test:443#x',
      'vless://id@se.test#без порта',
      'vless://id@se.test:443?type=xhttp#x',
      'vless://id@se.test:443?type=tcp',
      'vless://id@se.test:443?type=tcp#%E0%A4%A',
    ]) {
      expect(vlessOutbound(broken), isNull, reason: broken);
    }
  });

  test('непонятный ответ отличается от сбоя сети', () {
    for (final body in ['', '{', '[]', '{"outbounds":5}', '{"outbounds":[1]}', '{"outbounds":[]}', '<html></html>', 'bm90IGxpbmtz']) {
      expect(() => parseSubscription(body), throwsA(isA<RefreshFailure>().having((f) => f.error, 'error', RefreshError.unreadable)),
          reason: body);
    }
    // Две одинаковые метки ядро не примет: лучше сохранить прежний набор.
    const twin = '{"outbounds":[{"type":"selector","tag":"m","outbounds":["a"]},{"type":"vless","tag":"a","server":"h","server_port":1},'
        '{"type":"vless","tag":"a","server":"h","server_port":1}]}';
    expect(() => parseSubscription(twin), throwsA(isA<RefreshFailure>()));
  });

  test('запрос несёт заголовки устройства, а коды ответа различаются', () async {
    final server = FakeServer()..on('/fixture-token-1', [reply('subscription_full')]);
    final api = SubscriptionApi(server.send);
    final headers = (await FakeEngine().device()).headers('ru');
    final answer = await api.fetch(Uri.parse(link), headers);
    expect(answer.account!.tariff, '3 месяца');
    final ask = server.asked.single;
    expect(ask.uri.queryParameters, {'format': 'singbox'});
    expect(ask.headers, {
      'User-Agent': startsWith('StormGateApp/'),
      'Accept': 'application/json',
      'Accept-Language': 'ru',
      'x-hwid': '0123456789abcdef',
      'x-device-os': 'Android',
      'x-ver-os': '15',
      'x-device-model': 'Pixel 8', // буквы вне ASCII заголовок не передаёт
    });
    for (final (status, error) in [(404, RefreshError.revoked), (503, RefreshError.busy), (429, RefreshError.busy), (500, RefreshError.busy)]) {
      server.on('/fixture-token-1', [HttpReply(status, '')]);
      await expectLater(api.fetch(Uri.parse(link), headers), throwsA(isA<RefreshFailure>().having((f) => f.error, 'error', error)));
    }
    server.on('/fixture-token-1', [const NetworkFailure()]);
    await expectLater(
        api.fetch(Uri.parse(link), headers), throwsA(isA<RefreshFailure>().having((f) => f.error, 'error', RefreshError.network)));
  });

  test('профили помещаются в одну запись защищённого хранилища Windows', () {
    final body = reply('subscription_full').body;
    final packed = packBody(body);
    expect(packed.length, lessThan(2560));
    expect(unpackBody(packed), body);
    expect(unpackBody(null), isNull);
    expect(unpackBody('не base64'), isNull);
    expect(unpackBody(base64.encode([1, 2, 3])), isNull);
  });

  test('сведения о подписке читаются из ответа входа и заголовка', () {
    final session = Session.parse(fixture('exchange_ok')['body'])!;
    expect(session.subscriptionUrl, Uri.parse(link));
    expect(session.renewUrl, 'https://t.me/fixture_gate_bot?start=app_renew');
    expect(session.account.name, 'Дом');
    expect(Session.decode(session.encode())!.encode(), session.encode());
    final account = session.account, day = DateTime.fromMillisecondsSinceEpoch(4000000000 * 1000);
    expect(account.usable(day.subtract(const Duration(seconds: 1))), isTrue);
    expect(account.usable(day), isFalse);
    expect(account.daysLeft(day.subtract(const Duration(hours: 25))), 2);
    expect(account.daysLeft(day.add(const Duration(days: 9))), 0);
    for (final broken in [null, 'текст', <String, Object?>{}, {'subscription_url': 'http://a.test/x', 'account': account.toJson()}]) {
      expect(Session.parse(broken), isNull);
    }
    expect(Account.fromHeader('@@@'), isNull);
    expect(Account.fromHeader(base64.encode(utf8.encode('{"state":"new"}'))), isNull);
  });
}
