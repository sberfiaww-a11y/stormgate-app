/// Конфигурация ядра sing-box 1.14. Файл не зависит от Flutter: `tool/emit_configs.dart` собирает по нему образцы,
/// и сборка проверяет их командой `sing-box check` той же версии, что входит в приложение.
library;

import 'dart:convert';
import 'package:crypto/crypto.dart';

import 'profiles.dart';

/// Local comparison only: no raw endpoints, credentials or catalogue data leave the engine IPC.
/// The runtime selector choice and temporary control port are deliberately not part of this revision.
String configurationRevision(ProfileSet profiles) {
  Object? canonical(Object? value) {
    if (value is Map) {
      final keys = value.keys.cast<String>().toList()..sort();
      return {for (final key in keys) key: canonical(value[key])};
    }
    if (value is List) return [for (final item in value) canonical(item)];
    return value;
  }
  return sha256.convert(utf8.encode(jsonEncode(canonical({
    'main': profiles.mainTag, 'outbounds': profiles.outbounds,
  })))).toString();
}

enum TunnelMode {
  /// Весь трафик устройства через виртуальный адаптер.
  tun,

  /// Системный прокси Windows: права администратора не нужны, покрывает программы, которые его учитывают.
  proxy,
}

enum CoreSystem { android, windows }

/// Адреса туннеля взяты вне домашних сетей, поэтому не пересекаются с роутером и принтером.
const List<String> tunnelAddresses = ['198.18.0.1/30', 'fdfe:dcba:9876::1/126'];

/// Домашние и служебные сети. С включённой настройкой они не попадают в туннель.
const List<String> localNetworks = [
  '10.0.0.0/8', '172.16.0.0/12', '192.168.0.0/16', '169.254.0.0/16', '224.0.0.0/4', '255.255.255.255/32', //
  'fe80::/10', 'ff00::/8',
];

class ControlPort {
  const ControlPort(this.port, this.secret);

  /// Управление ядром слушает только локальный адрес и требует ключ, новый для каждого соединения.
  final int port;
  final String secret;
}

Map<String, Object?> buildCoreConfig({
  required ProfileSet profiles,
  required String selected,
  required TunnelMode mode,
  required CoreSystem system,
  required bool lanDirect,
  required ControlPort control,
  int? proxyPort,
}) {
  final main = profiles.mainTag;
  final chosen = profiles.choose(selected).tag;
  return {
    'log': {'level': 'warn', 'timestamp': true},
    'dns': {
      'servers': [
        // Запросы имён идут внутри туннеля. Адрес сервера задан числом, поэтому узнавать его снаружи не нужно.
        {'type': 'https', 'tag': 'dns-remote', 'server': '1.1.1.1', 'detour': main},
        // Имена самих узлов: до соединения спросить их можно только у обычной сети.
        {'type': 'local', 'tag': 'dns-local'},
      ],
      'final': 'dns-remote',
      'strategy': 'ipv4_only',
    },
    'inbounds': [
      if (mode == TunnelMode.tun)
        {
          'type': 'tun',
          'tag': 'tun-in',
          if (system == CoreSystem.windows) 'interface_name': 'StormGate',
          // IPv6 тоже заведён в туннель: иначе такие соединения шли бы мимо него.
          'address': tunnelAddresses,
          'auto_route': true,
          'strict_route': true,
          // На Windows системный стек оставляет правило брандмауэра, а gVisor не оставляет ничего.
          'stack': system == CoreSystem.windows ? 'gvisor' : 'mixed',
          'dns_mode': 'hijack',
          if (lanDirect) 'route_exclude_address': localNetworks,
        }
      else
        {'type': 'mixed', 'tag': 'mixed-in', 'listen': '127.0.0.1', 'listen_port': proxyPort!},
    ],
    'outbounds': [
      for (final outbound in profiles.outbounds)
        if (outbound['tag'] == main)
          {...outbound, 'default': chosen, 'interrupt_exist_connections': true}
        else
          outbound,
      {'type': 'direct', 'tag': 'direct'},
    ],
    'route': {
      'rules': [
        {'action': 'sniff'},
        {'protocol': 'dns', 'action': 'hijack-dns'},
        // То же правило действует в профилях сервиса для других клиентов.
        {'protocol': 'bittorrent', 'action': 'reject'},
        if (lanDirect) {'ip_is_private': true, 'action': 'route', 'outbound': 'direct'},
      ],
      'final': main,
      'auto_detect_interface': true,
      'default_domain_resolver': {'server': 'dns-local'},
    },
    'experimental': {
      'clash_api': {'external_controller': '127.0.0.1:${control.port}', 'secret': control.secret},
    },
  };
}
