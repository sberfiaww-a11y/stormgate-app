import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:stormgate/core/core_config.dart';
import 'package:stormgate/core/outbounds.dart';
import 'package:stormgate/core/profiles.dart';
import 'package:stormgate/core/subscription.dart';

import 'support.dart';

void main() {
  final profiles = parseSubscription(reply('subscription_full').body).profiles!;
  const control = ControlPort(41000, 'ключ-этого-запуска');

  Map<String, dynamic> build({
    TunnelMode mode = TunnelMode.tun,
    CoreSystem system = CoreSystem.android,
    bool lanDirect = true,
    String selected = '🇫🇮 Финляндия · Основной ∞',
  }) =>
      jsonDecode(jsonEncode(buildCoreConfig(
        profiles: profiles,
        selected: selected,
        mode: mode,
        system: system,
        lanDirect: lanDirect,
        control: control,
        proxyPort: mode == TunnelMode.proxy ? 41001 : null,
      ))) as Map<String, dynamic>;

  test('весь трафик и все имена идут через туннель', () {
    final config = build();
    final inbound = (config['inbounds'] as List).single as Map;
    expect(inbound['type'], 'tun');
    expect(inbound['auto_route'], isTrue);
    expect(inbound['strict_route'], isTrue);
    expect(inbound['dns_mode'], 'hijack');
    expect(inbound['address'], hasLength(2), reason: 'IPv6 тоже заведён в туннель');
    final dns = config['dns'] as Map, route = config['route'] as Map;
    expect(dns['final'], 'dns-remote');
    expect((dns['servers'] as List).first, containsPair('detour', profiles.mainTag));
    expect(route['final'], profiles.mainTag);
    expect(route['rules'], contains(containsPair('action', 'hijack-dns')));
    expect(route['auto_detect_interface'], isTrue);
  });

  test('домашняя сеть напрямую только по выбору клиента', () {
    final open = build(), closed = build(lanDirect: false);
    expect(((open['inbounds'] as List).single as Map)['route_exclude_address'], localNetworks);
    expect((open['route'] as Map)['rules'], contains(containsPair('ip_is_private', true)));
    expect(((closed['inbounds'] as List).single as Map).containsKey('route_exclude_address'), isFalse);
    expect(jsonEncode((closed['route'] as Map)['rules']), isNot(contains('direct')));
    // Адреса туннеля не должны попасть в исключения, иначе запросы имён ушли бы мимо него.
    expect(tunnelAddresses.first, startsWith('198.18.'));
    expect(localNetworks.any((network) => network.startsWith('198.')), isFalse);
  });

  test('маршруты сервера передаются ядру без изменений, меняется только выбор', () {
    final config = build();
    final outbounds = (config['outbounds'] as List).cast<Map<String, dynamic>>();
    final original = profiles.outbounds;
    expect(outbounds.length, original.length + 1);
    expect(outbounds.last, {'type': 'direct', 'tag': 'direct'});
    for (var i = 0; i < original.length; i++) {
      if (original[i]['tag'] != profiles.mainTag) expect(outbounds[i], jsonDecode(jsonEncode(original[i])));
    }
    final main = outbounds.firstWhere((outbound) => outbound['tag'] == profiles.mainTag);
    expect(main['default'], '🇫🇮 Финляндия · Основной ∞');
    expect(main['interrupt_exist_connections'], isTrue);
    expect(outbounds.firstWhere((o) => o['tag'] == '🇷🇺 Россия · Финляндия ∞')['detour'], '🇷🇺 Россия · Швеция ∞');
    expect(build(selected: 'удалённый профиль')['outbounds'], contains(containsPair('default', '🇪🇺 ⚡ Автовыбор ∞')));
  });

  test('прокси Windows слушает только локальный адрес и не трогает маршруты', () {
    final config = build(mode: TunnelMode.proxy, system: CoreSystem.windows);
    expect((config['inbounds'] as List).single, {'type': 'mixed', 'tag': 'mixed-in', 'listen': '127.0.0.1', 'listen_port': 41001});
  });

  test('стек и имя адаптера зависят от системы', () {
    final windows = (build(system: CoreSystem.windows)['inbounds'] as List).single as Map;
    expect((windows['stack'], windows['interface_name']), ('gvisor', 'StormGate'));
    final android = (build()['inbounds'] as List).single as Map;
    expect(android['stack'], 'mixed');
    expect(android.containsKey('interface_name'), isFalse);
  });

  test('управление ядром закрыто ключом и доступно только на этом устройстве', () {
    final api = ((build()['experimental'] as Map)['clash_api'] as Map);
    expect(api, {'external_controller': '127.0.0.1:41000', 'secret': 'ключ-этого-запуска'});
  });

  test('помощник Windows знает ровно те поля и виды узлов, которые пишет приложение', () {
    final source = File('windows/core_host/config_check.cpp').readAsStringSync();
    Set<String> listed(String name) {
      final body = RegExp('$name\\[\\] = \\{(.*?)\\};', dotAll: true).firstMatch(source)![1]!;
      return {for (final match in RegExp('"([a-z_0-9]+)"').allMatches(body)) match[1]!};
    }

    final names = {...outboundFieldNames()}, types = <String>{};
    void visit(Object? node) {
      if (node is List) node.forEach(visit);
      if (node is! Map) return;
      for (final MapEntry(:key, :value) in node.entries) {
        names.add('$key');
        if (key == 'type') types.add('$value');
        visit(value);
      }
    }

    for (final mode in TunnelMode.values) {
      visit(build(mode: mode, system: CoreSystem.windows));
    }
    expect(listed('kNames'), names);
    expect(listed('kTypes'), types);
  });

  test('образцы для проверки ядром не расходятся с построителем', () {
    // tool/emit_configs.dart пишет те же конфигурации в файлы, а сборка отдаёт их команде sing-box check.
    for (final mode in TunnelMode.values) {
      for (final lan in [true, false]) {
        expect(() => jsonEncode(build(mode: mode, system: CoreSystem.windows, lanDirect: lan)), returnsNormally);
      }
    }
    expect(profiles.of(LocationGroup.auto), hasLength(1));
  });
}
